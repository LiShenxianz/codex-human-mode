# Windows PowerShell 5.1 / PowerShell 7+. Save this script as UTF-8 with BOM.
[CmdletBinding()]
param(
  [switch]$Uninstall,
  [switch]$Check
)
$ErrorActionPreference = 'Stop'
if ($Uninstall -and $Check) { throw '一次只能执行一个操作。' }
$CodexHome = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $env:USERPROFILE '.codex' }
$CodexHome = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($CodexHome)
$Root = Join-Path $CodexHome 'backups\codex-human-mode'
$Initial = Join-Path $Root 'INITIAL'
$Active = Join-Path $Root 'ACTIVE'
$Agents = Join-Path $CodexHome 'AGENTS.md'
$Config = Join-Path $CodexHome 'config.toml'
$SourcePath = Join-Path $PSScriptRoot 'AGENTS.md'
$StartMark = '<!-- codex-human-mode:start -->'
$EndMark = '<!-- codex-human-mode:end -->'
$Utf8 = [Text.UTF8Encoding]::new($false, $true)
$BlockPattern = '^' + [regex]::Escape($StartMark) + '\r?\n[\s\S]*?^' + [regex]::Escape($EndMark) + '(?=\r?$)'
$BlockRegex = [regex]::new($BlockPattern, [Text.RegularExpressions.RegexOptions]::Multiline)

function Assert-SafePath([string]$Path, [switch]$Directory) {
  # GetAttributes also checks reparse points. Never follow a link for a write.
  try { $attr = [IO.File]::GetAttributes($Path) }
  catch [IO.FileNotFoundException] { return }
  catch [IO.DirectoryNotFoundException] { return }
  if ($attr -band [IO.FileAttributes]::ReparsePoint) {
    throw "$Path 是符号链接或重解析点，请手动处理。"
  }
  if ([bool]($attr -band [IO.FileAttributes]::Directory) -ne [bool]$Directory) {
    throw "文件或目录类型不正确：$Path"
  }
}

function Read-Document([string]$Path) {
  Assert-SafePath $Path
  $text = ''
  if (Test-Path -LiteralPath $Path -PathType Leaf) {
    # Decode bytes explicitly: keep the BOM separate, and distinguish empty text from null.
    $text = $Utf8.GetString([IO.File]::ReadAllBytes($Path))
  }
  $prefix = ''
  if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) {
    $prefix = [string][char]0xFEFF
    $text = $text.Substring(1)
  }
  $eol = if ($text -cmatch '^[^\n]*\r\n') { "`r`n" } else { "`n" }
  return @{ Text = $text; Prefix = $prefix; Eol = $eol }
}

function Test-Block([string]$Text) {
  $starts = [regex]::Matches($Text, [regex]::Escape($StartMark)).Count
  $ends = [regex]::Matches($Text, [regex]::Escape($EndMark)).Count
  if (!$starts -and !$ends) { return $false }
  if ($starts -ne 1 -or $ends -ne 1 -or !$BlockRegex.IsMatch($Text)) {
    throw 'AGENTS.md 标记不完整、重复、乱序或没有独占整行，请手动检查。'
  }
  return $true
}

function Edit-Rules($Document, [string]$Source) {
  $existing = $Document.Text
  $eol = $Document.Eol
  $present = Test-Block $existing
  $pattern = $BlockPattern
  if ($Uninstall) {
    $pattern += '(?:\r?\n|\r?\z)'
    $block = ''
  } else {
    $body = [regex]::Replace($Source, '\r?\n', $eol)
    if (!$body.EndsWith("`n")) { $body += $eol }
    $block = $StartMark + $eol + $body + $EndMark
    if (!$present) { return $Document.Prefix + $block + $eol + $existing }
  }
  $evaluator = [Text.RegularExpressions.MatchEvaluator]{ param($m) $block }
  $regex = [regex]::new($pattern, [Text.RegularExpressions.RegexOptions]::Multiline)
  return $Document.Prefix + $regex.Replace($existing, $evaluator, 1)
}

# Match quoted tokens before comments, brackets and equals signs. A multiline
# string at the top level cannot be safely edited by a line-based installer.
$TokenPattern = @'
"""|'''|"(?:\\.|[^"\\])*"|'[^']*'|#.*|["'=\[\]]
'@
$Tokens = [regex]::new($TokenPattern)
function Get-Top($Document) {
  $result = @{ Line = ''; Index = -1; Length = 0; Medium = $false; Sub = $false }
  $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  $depth = 0
  $section = $false
  foreach ($row in [regex]::Matches($Document.Text, '[^\n]+(?:\n|\z)|\n')) {
    $line = $row.Value.TrimEnd("`r", "`n")
    if ($line -cmatch '^[ \t]*($|#)') { continue }
    if (!$depth -and $line -cmatch '^[ \t]*\[') { $section = $true }
    if ($section) {
      if ($line -cmatch '^[ \t]*model_verbosity[ \t]*=') { $result.Sub = $true }
      continue
    }
    $nested = $depth -gt 0
    $equals = -1
    $stop = $line.Length
    foreach ($token in $Tokens.Matches($line)) {
      $value = $token.Value
      if ($value.StartsWith('#')) { $stop = $token.Index; break }
      if ($value -ceq '"""' -or $value -ceq "'''") {
        throw 'config.toml 顶层含多行字符串，请手动修改。'
      }
      if ($value -ceq '"' -or $value -ceq "'") { throw 'config.toml 引号不匹配，请手动修改。' }
      if ($value -ceq '=' -and $equals -lt 0) { $equals = $token.Index }
      if ($value -ceq '[') { $depth++ }
      if ($value -ceq ']') { $depth-- }
      if ($depth -lt 0) { throw 'config.toml 方括号不匹配，请手动修改。' }
    }
    if ($nested) { continue }
    if ($equals -lt 1) { throw 'config.toml 顶层键值格式无法识别，请手动修改。' }
    $key = $line.Substring(0, $equals).Trim()
    if ($key.Contains('\') -or !$key) { throw '顶层键名无法安全识别，请手动修改。' }
    if ($key -cmatch '^"([^"]*)"$|^''([^'']*)''$') { $key = $key.Substring(1, $key.Length - 2) }
    if (!$seen.Add($key)) { throw "config.toml 存在重复顶层键 $key，请手动修改。" }
    if ($key -cne 'model_verbosity') { continue }
    $rhs = $line.Substring($equals + 1, $stop - $equals - 1)
    if ($rhs -cmatch '^[ \t]*("[^"]*"|''[^'']*'')[ \t]*$') {
      $literal = $Matches[1]
    } else { throw '顶层 model_verbosity 的写法无法安全处理，请手动修改。' }
    $pos = $equals + 1 + $rhs.IndexOf($literal, [StringComparison]::Ordinal)
    $result.Line = $line
    $result.Index = $row.Index
    $result.Length = $row.Length
    $result.Eol = $row.Value.Substring($line.Length)
    $result.Medium = $literal -ceq '"medium"' -or $literal -ceq "'medium'"
    $result.Updated = $line.Substring(0, $pos + 1) + 'medium' + $line.Substring($pos + $literal.Length - 1)
  }
  if ($depth) { throw 'config.toml 顶层数组没有闭合，请手动修改。' }
  return $result
}

function Edit-Config($Document, $Top, [string]$Original) {
  $target = if ($Uninstall) { $Original } elseif ($Top.Index -lt 0) { 'model_verbosity = "medium"' } else { $Top.Updated }
  $text = $Document.Text
  if ($Top.Index -lt 0) {
    if ($target.Length) { $text = $target + $Document.Eol + $text }
  } else {
    if ($target.Length) { $target += $Top.Eol }
    $text = $text.Remove($Top.Index, $Top.Length).Insert($Top.Index, $target)
  }
  return $Document.Prefix + $text
}

function Invoke-SelfCheck {
  $top = Get-Top (Read-Document $Config)
  if (!$top.Medium) { throw 'config.toml 顶层 model_verbosity 不是 medium。' }
  if (!(Test-Block (Read-Document $Agents).Text)) { throw '未找到完整的 AGENTS.md 模块。' }
  Write-Host '✅ 顶层配置和 AGENTS.md 标记检查通过。'
  if ($top.Sub) { Write-Warning '子分段也有 model_verbosity，使用对应 profile 时请核对。' }
  if (Test-Path -LiteralPath (Join-Path $CodexHome 'AGENTS.override.md')) {
    Write-Warning '同目录的 AGENTS.override.md 可能覆盖全局规则，请核对。'
  }
  if (!(Get-Command codex -ErrorAction SilentlyContinue)) {
    Write-Warning '找不到 codex CLI，仅通过本地文件检查。'
    return
  }
  $prevHome = $env:CODEX_HOME
  $prevEAP = $ErrorActionPreference
  try {
    $env:CODEX_HOME = $CodexHome
    $ErrorActionPreference = 'Continue'
    $out = & codex debug prompt-input ping 2>&1 | Out-String
    $exitCode = $LASTEXITCODE
  } finally {
    $ErrorActionPreference = $prevEAP
    if ($null -eq $prevHome) { Remove-Item -LiteralPath Env:CODEX_HOME -ErrorAction SilentlyContinue }
    else { $env:CODEX_HOME = $prevHome }
  }
  if ($exitCode -ne 0) {
    if ($out -match 'not (logged|signed) in|please (log|sign) in|login required|authentication required|未登录') {
      Write-Warning 'Codex CLI 尚未登录，仅通过本地文件检查。'
      return
    }
    throw "codex debug prompt-input 执行失败（退出码 $exitCode）。请检查 CLI 版本、配置和目录权限。"
  }
  if (!$out -or !$out.Contains($StartMark) -or !$out.Contains($EndMark)) {
    throw 'CLI 输出中没有完整模块，请检查 AGENTS.override.md 和配置目录。'
  }
  Write-Host '✅ Codex CLI 的提示内容中已找到模块。'
}

function Get-Manifest([string]$Directory) {
  $result = 'v1'
  $sha = [Security.Cryptography.SHA256]::Create()
  try {
    foreach ($name in 'AGENTS.md','config.toml','orig_top_verbosity.txt') {
      $path = Join-Path $Directory $name
      Assert-SafePath $path
      Assert-SafePath "$path.absent"
      $exists = Test-Path -LiteralPath $path -PathType Leaf
      $absent = Test-Path -LiteralPath "$path.absent" -PathType Leaf
      if ($exists -and !$absent) {
        $hash = $sha.ComputeHash([IO.File]::ReadAllBytes($path))
        $result += ' ' + [BitConverter]::ToString($hash).Replace('-', '').ToLowerInvariant()
      } elseif (!$exists -and $absent -and $name -ne 'orig_top_verbosity.txt' -and
                (Get-Item -Force -LiteralPath "$path.absent").Length -eq 0) {
        $result += ' absent'
      } else { throw '本轮安装记录 ACTIVE 不完整，请对照备份手动处理。' }
    }
  } finally { $sha.Dispose() }
  return $result
}

function Get-Plan {
  $rules = Read-Document $Agents
  $present = Test-Block $rules.Text
  $original = ''
  $sourceText = ''
  Assert-SafePath $Config
  Assert-SafePath $Active -Directory
  if ($present) {
    $flag = Join-Path $Active 'installed.flag'
    Assert-SafePath $flag
    if (!(Test-Path -LiteralPath $flag -PathType Leaf) -or
        [IO.File]::ReadAllText($flag, $Utf8) -cne (Get-Manifest $Active)) {
      throw '本轮安装记录 ACTIVE 缺失或损坏，无法确定原配置。请对照备份手动处理。'
    }
    $original = [IO.File]::ReadAllText((Join-Path $Active 'orig_top_verbosity.txt'), $Utf8)
  } elseif (Test-Path -LiteralPath $Active) {
    throw '有本轮安装记录，但 AGENTS.md 中没有对应模块，请先核对备份。'
  } elseif ($Uninstall) {
    Write-Host '未安装或已经卸载，无需卸载。'
    return $null
  }
  if (!$Uninstall) {
    if ($SourcePath -eq $Agents) { throw '源文件和目标文件相同，无法安装。' }
    $sourceText = (Read-Document $SourcePath).Text
    if ([string]::IsNullOrWhiteSpace($sourceText) -or $sourceText.Contains($StartMark) -or $sourceText.Contains($EndMark)) {
      throw '源 AGENTS.md 丢失、为空或含管理标记，请重新下载完整仓库。'
    }
  }
  $cfg = Read-Document $Config
  $top = Get-Top $cfg
  return @{
    Present = $present
    Before = $top.Line
    Original = $original
    Rules = Edit-Rules $rules $sourceText
    Config = Edit-Config $cfg $top $original
  }
}

function New-Snapshot([string]$Directory, [string]$Before) {
  [void][IO.Directory]::CreateDirectory($Directory)
  foreach ($name in 'AGENTS.md','config.toml') {
    $path = Join-Path $CodexHome $name
    $dest = Join-Path $Directory $name
    if (Test-Path -LiteralPath $path -PathType Leaf) {
      Copy-Item -LiteralPath $path -Destination $dest
    } else { [IO.File]::WriteAllText("$dest.absent", '', $Utf8) }
  }
  [IO.File]::WriteAllText((Join-Path $Directory 'orig_top_verbosity.txt'), $Before, $Utf8)
}

function Publish-Snapshot([string]$Destination, [switch]$Current) {
  $stage = Join-Path $lock 'snapshot'
  [void][IO.Directory]::CreateDirectory($stage)
  foreach ($item in Get-ChildItem -Force -LiteralPath $backup) {
    Copy-Item -LiteralPath $item.FullName -Destination (Join-Path $stage $item.Name)
  }
  if ($Current) {
    [IO.File]::WriteAllText((Join-Path $stage 'installed.flag'), (Get-Manifest $stage), $Utf8)
  }
  [IO.Directory]::Move($stage, $Destination)
}

# A replacement and its rollback copy stay on the same filesystem.
function Set-AtomicFile([string]$Candidate, [string]$Target, [string]$Old) {
  Assert-SafePath $Target
  if (Test-Path -LiteralPath $Target) { [IO.File]::Replace($Candidate, $Target, $Old) }
  else { [IO.File]::Move($Candidate, $Target) }
}

function Set-Target([string]$Name, [string]$Candidate) {
  $target = Join-Path $CodexHome $Name
  $old = Join-Path $work "old.$Name"
  Assert-SafePath $target
  $saved = Join-Path $backup $Name
  if (Test-Path -LiteralPath "$saved.absent") {
    if (Test-Path -LiteralPath $target) { throw "$Name 刚被其他程序创建，请重试。" }
  } elseif (![string]::Equals($Utf8.GetString([IO.File]::ReadAllBytes($saved)),
                             $Utf8.GetString([IO.File]::ReadAllBytes($target)), [StringComparison]::Ordinal)) {
    throw "$Name 刚被其他程序修改，请重试。"
  }
  if ($Uninstall -and (Get-Item -LiteralPath $Candidate -Force).Length -eq 0 -and
      (Test-Path -LiteralPath (Join-Path $Active "$Name.absent"))) {
    if (Test-Path -LiteralPath $target) { [IO.File]::Move($target, $old) }
  } else { Set-AtomicFile $Candidate $target $old }
}

function Undo-Target([string]$Name) {
  $old = Join-Path $work "old.$Name"
  $target = Join-Path $CodexHome $Name
  if (Test-Path -LiteralPath $old) {
    Set-AtomicFile $old $target (Join-Path $work "discard.$Name")
  } elseif (Test-Path -LiteralPath $target) {
    Remove-Item -Force -LiteralPath $target
  }
}

if ($Check) {
  Invoke-SelfCheck
  exit 0
}
foreach ($dir in @((Join-Path $CodexHome 'backups'), $Root, $Initial)) {
  Assert-SafePath $dir -Directory
}
$plan = Get-Plan
if ($null -eq $plan) { exit 0 }

$id = [guid]::NewGuid().ToString('N')
$work = Join-Path $CodexHome ".human-mode.$id"
$nextA = Join-Path $CodexHome ".AGENTS.md.$id"
$nextC = Join-Path $CodexHome ".config.toml.$id"
$backup = Join-Path $Root ((Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + $id)
$lock = Join-Path $Root '.lock'
$pendingLock = Join-Path $Root ".lock.$id"
$locked = $created = $changedA = $changedC = $committed = $rollbackFailed = $false
try {
  [void][IO.Directory]::CreateDirectory($pendingLock)
  try { [IO.Directory]::Move($pendingLock, $lock) }
  catch { throw "无法取得安装锁，请检查其他安装任务或目录权限：$lock" }
  $locked = $true
  $plan = Get-Plan
  if ($null -eq $plan) { exit 0 }
  [void][IO.Directory]::CreateDirectory($work)
  New-Snapshot $backup $plan.Before
  Write-Host "已备份到 $backup"
  $latest = Join-Path $lock 'LATEST'
  [IO.File]::WriteAllText($latest, $backup, $Utf8)
  Set-AtomicFile $latest (Join-Path $Root 'LATEST') (Join-Path $lock 'old.LATEST')
  [IO.File]::WriteAllText($nextA, $plan.Rules, $Utf8)
  [IO.File]::WriteAllText($nextC, $plan.Config, $Utf8)
  $hasBlock = Test-Block (Read-Document $nextA).Text
  $nextTop = Get-Top (Read-Document $nextC)
  if ($Uninstall) {
    if ($hasBlock -or $nextTop.Line -cne $plan.Original) { throw '无法准确还原配置。' }
  } elseif (!$hasBlock -or !$nextTop.Medium) { throw '候选文件校验失败。' }
  if (!$plan.Present) {
    if (!(Test-Path -LiteralPath $Initial)) { Publish-Snapshot $Initial }
    Publish-Snapshot $Active -Current
    $created = $true
  }
  Set-Target 'AGENTS.md' $nextA
  $changedA = $true
  Set-Target 'config.toml' $nextC
  $changedC = $true
  if ($Uninstall) {
    if ((Test-Block (Read-Document $Agents).Text) -or (Get-Top (Read-Document $Config)).Line -cne $plan.Original) {
      throw '卸载后校验失败。'
    }
    [IO.Directory]::Move($Active, (Join-Path $backup 'previous-state'))
  } else { Invoke-SelfCheck }
  $committed = $true
} finally {
  if (!$committed) {
    if ($changedC) {
      try { Undo-Target 'config.toml' } catch { $rollbackFailed = $true }
    }
    if ($changedA) {
      try { Undo-Target 'AGENTS.md' } catch { $rollbackFailed = $true }
    }
    if ($created -and !$rollbackFailed) {
      try { Remove-Item -LiteralPath $Active -Recurse -Force } catch { $rollbackFailed = $true }
    }
    if ($rollbackFailed) { Write-Warning "回滚未完成，请从 $backup 恢复。临时文件保留在 $work" }
    elseif ($changedA -or $changedC) { Write-Warning "已回滚这次修改。备份在 $backup" }
  }
  foreach ($temp in $nextA, $nextC) {
    if (Test-Path -LiteralPath $temp) { Remove-Item -Force -LiteralPath $temp }
  }
  if (!$rollbackFailed -and (Test-Path -LiteralPath $work)) {
    Remove-Item -LiteralPath $work -Recurse -Force
  }
  if ($locked) { Remove-Item -LiteralPath $lock -Recurse -Force }
  elseif (Test-Path -LiteralPath $pendingLock) { Remove-Item -LiteralPath $pendingLock -Recurse -Force }
}
if ($Uninstall) { Write-Host '🎉 卸载完成！请重启 Codex 并新建对话。' }
else { Write-Host '🎉 部署完成！请重启 Codex 并新建对话。卸载用 .\install.ps1 -Uninstall' }
