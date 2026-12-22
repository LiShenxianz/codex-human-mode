<#
.SYNOPSIS
  Codex (GPT-6.3 Astra) Human-Mode Installer for Windows (PowerShell)
  无损块级注入与精准卸载：安装、升级和卸载均保留你原有及后续新增的 AGENTS.md 与 config.toml 配置
.EXAMPLE
  .\install.ps1              # 无损安装并保留首次原始快照
  .\install.ps1 -Uninstall   # 精准卸载注入块并还原顶层 model_verbosity
  .\install.ps1 -Check       # 仅执行本地离线自检
#>
param(
  [switch]$Uninstall,
  [switch]$Check
)

$ErrorActionPreference = "Stop"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$CodexHome = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $env:USERPROFILE ".codex" }
$BackupRoot = Join-Path $CodexHome "backups\codex-human-mode"
$InitialDir = Join-Path $BackupRoot "INITIAL"
$AgentsSrc = Join-Path $ScriptDir "AGENTS.md"
$AgentsDst = Join-Path $CodexHome "AGENTS.md"
$ConfigDst = Join-Path $CodexHome "config.toml"
$StartMark = "<!-- codex-human-mode:start -->"
$EndMark = "<!-- codex-human-mode:end -->"
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Get-TopVerbosity([string]$Path) {
  if (-not (Test-Path $Path)) { return "" }
  foreach ($line in Get-Content -Path $Path -Encoding UTF8) {
    if ($line -match '^\s*\[') { break }
    if ($line -match '^\s*model_verbosity\s*=') {
      return $line.Trim()
    }
  }
  return ""
}

function Invoke-SelfCheck {
  Write-Host "▶ 正在执行本地离线自检（不消耗 Token）..." -ForegroundColor Cyan
  $topVerb = Get-TopVerbosity -Path $ConfigDst

  if ($topVerb -and $topVerb -match '"medium"') {
    Write-Host "  ✅ config.toml 顶层配置正确: $topVerb" -ForegroundColor Green
  } else {
    Write-Host '  ❌ 未在 config.toml 顶层找到 model_verbosity = "medium"' -ForegroundColor Red
    return $false
  }

  if (Test-Path $ConfigDst) {
    $inSub = $false
    $curSec = ""
    $subMatches = New-Object System.Collections.Generic.List[string]
    foreach ($line in Get-Content -Path $ConfigDst -Encoding UTF8) {
      if ($line -match '^\s*\[') {
        $inSub = $true
        $curSec = $line.Trim()
        continue
      }
      if ($inSub -and $line -match '^\s*model_verbosity\s*=') {
        $subMatches.Add("$curSec -> $($line.Trim())")
      }
    }
    if ($subMatches.Count -gt 0) {
      Write-Host "  ⚠️ 提醒：检测到 config.toml 子分段中也设置了 model_verbosity，使用对应 profile 时会覆盖顶层设置：" -ForegroundColor Yellow
      foreach ($m in $subMatches) { Write-Host "     $m" -ForegroundColor Yellow }
    }
  }

  $agentsRaw = if (Test-Path $AgentsDst) { Get-Content -Raw -Path $AgentsDst -Encoding UTF8 } else { "" }
  if ($null -eq $agentsRaw) { $agentsRaw = "" }
  if ((Test-Path $AgentsDst) -and $agentsRaw.Contains($StartMark) -and $agentsRaw.Contains($EndMark)) {
    Write-Host "  ✅ AGENTS.md 已无损注入自然中文模块: $AgentsDst" -ForegroundColor Green
  } else {
    Write-Host "  ❌ 未检测到完整的自然中文模块标记: $AgentsDst" -ForegroundColor Red
    return $false
  }

  $overridePath = Join-Path $CodexHome "AGENTS.override.md"
  if (Test-Path $overridePath) {
    Write-Host "  ⚠️ 提醒：检测到 $overridePath，它会优先生效并覆盖同目录 AGENTS.md，请确认是否需要保留。" -ForegroundColor Yellow
  }

  if (Get-Command codex -ErrorAction SilentlyContinue) {
    $prevCodexHome = $env:CODEX_HOME
    $prevEAP = $ErrorActionPreference
    try {
      $env:CODEX_HOME = $CodexHome
      $ErrorActionPreference = "Continue"
      $out = (& codex debug prompt-input "ping" 2>$null | Out-String)
    } catch {
      $out = ""
    } finally {
      $ErrorActionPreference = $prevEAP
      if ($null -eq $prevCodexHome) {
        Remove-Item Env:CODEX_HOME -ErrorAction SilentlyContinue
      } else {
        $env:CODEX_HOME = $prevCodexHome
      }
    }
    if ($out -and $out.Contains($StartMark)) {
      Write-Host "  ✅ Codex CLI 解析通过，已确认自然中文模块注入模型" -ForegroundColor Green
    } else {
      Write-Host "  ⚠️ Codex CLI 自检未检测到注入，请重启客户端开新对话核对" -ForegroundColor Yellow
    }
  } else {
    Write-Host "  ℹ️ 未检测到 codex CLI，已跳过 CLI 注入校验（Codex Desktop 重启后生效）" -ForegroundColor Gray
  }
  return $true
}

function Inject-AgentsBlock([string]$SrcPath, [string]$DstPath) {
  $srcRaw = Get-Content -Raw -Path $SrcPath -Encoding UTF8
  if ($null -eq $srcRaw) { $srcRaw = "" }
  $body = $srcRaw.TrimEnd("`r", "`n")
  $block = "$StartMark`n$body`n$EndMark"

  if (-not (Test-Path $DstPath)) {
    [System.IO.File]::WriteAllText($DstPath, "$block`n", $Utf8NoBom)
    return
  }

  $existing = Get-Content -Raw -Path $DstPath -Encoding UTF8
  if ($null -eq $existing -or [string]::IsNullOrWhiteSpace($existing)) {
    [System.IO.File]::WriteAllText($DstPath, "$block`n", $Utf8NoBom)
    return
  }
  $hasStart = $existing.Contains($StartMark)
  $hasEnd = $existing.Contains($EndMark)

  if (($hasStart -and -not $hasEnd) -or (-not $hasStart -and $hasEnd)) {
    Write-Error "检测到 $DstPath 中的标记块不完整，已中止写入以保护你原有规则。"
    exit 1
  }

  $pattern = [regex]::Escape($StartMark) + '[\s\S]*?' + [regex]::Escape($EndMark)
  if ($hasStart -and $hasEnd) {
    $updated = [regex]::Replace($existing, $pattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $block }, 1)
    [System.IO.File]::WriteAllText($DstPath, $updated, $Utf8NoBom)
  } else {
    $combined = "$block`n`n$existing"
    [System.IO.File]::WriteAllText($DstPath, $combined, $Utf8NoBom)
  }
}

function Remove-AgentsBlock([string]$DstPath) {
  if (-not (Test-Path $DstPath)) { return }

  $existing = Get-Content -Raw -Path $DstPath -Encoding UTF8
  if ($null -eq $existing) { $existing = "" }
  $hasStart = $existing.Contains($StartMark)
  $hasEnd = $existing.Contains($EndMark)

  if (-not $hasStart -and -not $hasEnd) {
    Write-Host "  ℹ️ AGENTS.md 中未检测到自然中文模块标记，未改动" -ForegroundColor Gray
    return
  }
  if (-not $hasStart -or -not $hasEnd) {
    Write-Error "AGENTS.md 中的标记块不完整，为避免误删原有规则已跳过修改；请手动查看 $DstPath"
    exit 1
  }

  $pattern = '(?m)^' + [regex]::Escape($StartMark) + '[\s\S]*?^' + [regex]::Escape($EndMark) + '\r?\n?\r?\n?'
  $updated = [regex]::Replace($existing, $pattern, '', 1)
  if ([string]::IsNullOrWhiteSpace($updated) -and (Test-Path (Join-Path $InitialDir "AGENTS.md.absent"))) {
    Remove-Item -Force -ErrorAction SilentlyContinue $DstPath
    Write-Host "  ✅ 已移除自然中文模块并清理空 AGENTS.md（安装前原本不存在）" -ForegroundColor Green
  } else {
    [System.IO.File]::WriteAllText($DstPath, $updated, $Utf8NoBom)
    Write-Host "  ✅ 已精准移除自然中文模块（你原本和后续新增的 AGENTS.md 规则均完整保留）" -ForegroundColor Green
  }
}

function Update-TopLevelVerbosity([string]$Path, [string]$TargetLine) {
  if (-not (Test-Path $Path)) {
    if ($TargetLine) {
      [System.IO.File]::WriteAllText($Path, "$TargetLine`n", $Utf8NoBom)
    }
    return
  }

  $lines = Get-Content -Path $Path -Encoding UTF8
  $out = New-Object System.Collections.Generic.List[string]
  $inTop = $true
  $handled = $false

  foreach ($line in $lines) {
    if ($inTop -and $line -match '^\s*\[') {
      if (-not $handled -and $TargetLine) {
        $out.Add($TargetLine)
        $out.Add('')
        $handled = $true
      }
      $inTop = $false
    }
    if ($inTop -and $line -match '^\s*model_verbosity\s*=') {
      if (-not $handled -and $TargetLine) {
        $out.Add($TargetLine)
      }
      $handled = $true
      continue
    }
    $out.Add($line)
  }

  if ($inTop -and -not $handled -and $TargetLine) {
    $out.Add($TargetLine)
  }

  $content = ($out -join "`n")
  if ($content.Length -gt 0 -and -not $content.EndsWith("`n")) { $content += "`n" }
  [System.IO.File]::WriteAllText($Path, $content, $Utf8NoBom)
}

if ($Check) {
  if (Invoke-SelfCheck) { exit 0 } else { exit 1 }
}

if ($Uninstall) {
  Remove-AgentsBlock -DstPath $AgentsDst

  if ((Test-Path (Join-Path $InitialDir "config.toml.absent")) -and (Test-Path $ConfigDst)) {
    Update-TopLevelVerbosity -Path $ConfigDst -TargetLine ""
    $rem = Get-Content -Raw -Path $ConfigDst -Encoding UTF8
    if ([string]::IsNullOrWhiteSpace($rem)) {
      Remove-Item -Force -ErrorAction SilentlyContinue $ConfigDst
      Write-Host "  ✅ 已清理新创建的 config.toml（安装前原本不存在）" -ForegroundColor Green
    } else {
      Write-Host "  ✅ 已移除顶层 model_verbosity（保留你安装后新增的 config.toml 配置）" -ForegroundColor Green
    }
  } elseif (Test-Path $ConfigDst) {
    $origVerb = ""
    $origFile = Join-Path $InitialDir "orig_top_verbosity.txt"
    if (Test-Path $origFile) {
      $origRaw = Get-Content -Raw -Path $origFile -Encoding UTF8
      $origVerb = if ($null -eq $origRaw) { "" } else { $origRaw.Trim() }
    }
    Update-TopLevelVerbosity -Path $ConfigDst -TargetLine $origVerb
    if ($origVerb) {
      Write-Host "  ✅ 已将 config.toml 顶层还原为: $origVerb（其余配置未动）" -ForegroundColor Green
    } else {
      Write-Host "  ✅ 已移除 config.toml 顶层 model_verbosity（恢复默认，其余配置未动）" -ForegroundColor Green
    }
  }

  if (Test-Path $InitialDir) {
    Write-Host "  ℹ️ 首次安装前的完整原始备份仍保存在: $InitialDir" -ForegroundColor Gray
  }
  Write-Host "🎉 卸载完成！请彻底重启 Codex 客户端使变更生效。" -ForegroundColor Green
  exit 0
}

if (-not (Test-Path $AgentsSrc)) {
  Write-Error "找不到源文件: $AgentsSrc"
  exit 1
}

New-Item -ItemType Directory -Force -Path $CodexHome, $BackupRoot | Out-Null
$ts = Get-Date -Format "yyyyMMdd-HHmmss"
$bdir = Join-Path $BackupRoot $ts
New-Item -ItemType Directory -Force -Path $bdir | Out-Null

if (Test-Path $AgentsDst) {
  Copy-Item -Force $AgentsDst (Join-Path $bdir "AGENTS.md")
} else {
  New-Item -ItemType File -Force (Join-Path $bdir "AGENTS.md.absent") | Out-Null
}

if (Test-Path $ConfigDst) {
  Copy-Item -Force $ConfigDst (Join-Path $bdir "config.toml")
} else {
  New-Item -ItemType File -Force (Join-Path $bdir "config.toml.absent") | Out-Null
}

if (-not (Test-Path $InitialDir)) {
  New-Item -ItemType Directory -Force -Path $InitialDir | Out-Null
  Copy-Item -Force (Join-Path $bdir "*") $InitialDir
  $origVerb = Get-TopVerbosity -Path $ConfigDst
  [System.IO.File]::WriteAllText((Join-Path $InitialDir "orig_top_verbosity.txt"), $origVerb, $Utf8NoBom)
}

[System.IO.File]::WriteAllText((Join-Path $BackupRoot "LATEST"), $bdir, $Utf8NoBom)
Write-Host "▶ 已备份当前配置到: $bdir" -ForegroundColor Cyan

Inject-AgentsBlock -SrcPath $AgentsSrc -DstPath $AgentsDst
Update-TopLevelVerbosity -Path $ConfigDst -TargetLine 'model_verbosity = "medium"'
Write-Host '▶ 已无损注入自然中文模块（保留你原有的 AGENTS.md 规则），并在 config.toml 顶层设置 model_verbosity = "medium"' -ForegroundColor Cyan

Invoke-SelfCheck | Out-Null

Write-Host ""
Write-Host "🎉 部署完成！请彻底重启 Codex 客户端（或重开终端），新建空白对话开始体验。" -ForegroundColor Green
Write-Host "   如需随时卸载，运行: .\install.ps1 -Uninstall" -ForegroundColor Gray
