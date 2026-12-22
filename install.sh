#!/usr/bin/env bash
# macOS Bash 3.2 / Linux. Only modify the global rules block and top-level verbosity.
set -euo pipefail
umask 077
SCRIPT_DIR="$(CDPATH= cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
home="${CODEX_HOME:-$HOME/.codex}"
[[ "$home" = /* ]] || home="$PWD/$home"
root="$home/backups/codex-human-mode"
active="$root/ACTIVE"
agents="$home/AGENTS.md"
config="$home/config.toml"
source_file="$SCRIPT_DIR/AGENTS.md"
start='<!-- codex-human-mode:start -->'
end='<!-- codex-human-mode:end -->'
bom=$'\xef\xbb\xbf'
fail() { printf '❌ %s\n' "$*" >&2; exit 1; }

case "${1:-}" in
  '') action=install ;;
  --uninstall) action=remove ;;
  --check) action=check ;;
  -h|--help) echo '用法：./install.sh [--check | --uninstall]'; exit 0 ;;
  *) fail "未知参数：$1" ;;
esac
[[ $# -le 1 ]] || fail '一次只能执行一个操作。'

safe_file() {
  [[ ! -L "$1" ]] || fail "$1 是符号链接，请手动处理，未跟随链接写入。"
  [[ ! -e "$1" || ( -f "$1" && -r "$1" ) ]] || fail "无法安全读取普通文件：$1"
}
# awk strips record separators. Remember the last one so unrelated text is byte-preserved.
text_filter() {
  local file="$1" op="$2" last=''
  if [[ -f "$file" ]]; then
    last="$(tail -c 1 "$file" | wc -l)"
  else
    file=/dev/null
  fi
  OP="$op" FINAL_LF="$last" BOM="$bom" START_MARK="$start" END_MARK="$end" \
    SRC="$source_file" LC_ALL=C awk '
    function bad(msg) { print "❌ " msg > "/dev/stderr"; failed=1; exit 1 }
    function flush_line(i) { printf "%s%s", line[i], sep[i] }
    function body(    s,r,n) {
      printf "%s%s", sm,eol
      while ((r=getline s < src)>0) {
        if (++n==1 && index(s,bom)==1) s=substr(s,4)
        sub(/\r$/,"",s)
        printf "%s%s",s,eol
      }
      close(src)
      if (r<0 || !n) bad("读取源 AGENTS.md 失败。")
      printf "%s",em
    }
    BEGIN {
      op=ENVIRON["OP"]; bom=ENVIRON["BOM"]; src=ENVIRON["SRC"]
      sm=ENVIRON["START_MARK"]; em=ENVIRON["END_MARK"]; eol="\n"
    }
    {
      s=$0
      if (NR==1 && index(s,bom)==1) { prefix=bom; s=substr(s,4) }
      cr=sub(/\r$/,"",s)
      sep[NR]=cr ? "\r\n" : "\n"
      if (NR==1) eol=sep[NR]
      line[NR]=s
      if (op=="source") {
        if (index(s,sm) || index(s,em)) bad("源 AGENTS.md 不能包含管理标记。")
        # Unicode whitespace in UTF-8, including ideographic and non-breaking spaces.
        gsub(/\302[\205\240]|\341\232\200|\342\200[\200-\212\250\251\257]|\342\201\237|\343\200\200/,"",s)
        if (s ~ /[^[:space:]]/) nonempty=1
        next
      }
      if (index(s,sm)) { if (s!=sm || first) invalid=1; first=NR }
      if (index(s,em)) { if (s!=em || last) invalid=1; last=NR }
    }
    END {
      if (failed) exit 1
      if (op=="source") {
        if (!nonempty) bad("源 AGENTS.md 为空，请重新下载完整仓库。")
        exit
      }
      if (invalid || ((first || last) && !(first && last && first<last)))
        bad("AGENTS.md 标记不完整、重复、乱序或没有独占整行，请手动检查。")
      if (op=="inspect") { print first ? 1 : 0; exit }
      if (NR && !(ENVIRON["FINAL_LF"]+0)) sep[NR]=""
      printf "%s",prefix
      if (!first && op=="install") { body(); printf "%s",eol }
      for (i=1;i<=NR;i++) {
        if (i==first) {
          if (op=="install") { body(); printf "%s",sep[last] }
          i=last
        } else flush_line(i)
      }
    }' < "$file"
}

# Scan only the top level. Skip quoted text and comments when tracking arrays.
# Refuse unsupported syntax before changing either file. Never pass user data as awk assignments.
toml() {
  local file="$1" op="$2" last=''
  if [[ -f "$file" ]]; then
    last="$(tail -c 1 "$file" | wc -l)"
  else
    file=/dev/null
  fi
  OP="$op" FINAL_LF="$last" BOM="$bom" ORIGINAL="${3-}" LC_ALL=C awk '
    function bad(msg) { print "❌ config.toml " msg "，请手动修改。" > "/dev/stderr"; failed=1; exit 1 }
    function trim(s) { sub(/^[ \t]+/,"",s); sub(/[ \t]+$/,"",s); return s }
    function scan(s,    j,c,q) {
      eq=0
      for (j=1;j<=length(s);j++) {
        c=substr(s,j,1)
        if (q!="") {
          if (q==dq && c=="\\") j++
          else if (c==q) q=""
        } else if (c=="#") return substr(s,1,j-1)
        else if (c==dq || c==sq) {
          if (substr(s,j,3)==c c c) bad("顶层含多行字符串")
          q=c
        } else if (c=="=" && !eq) eq=j
        else if (c=="[") depth++
        else if (c=="]" && --depth<0) bad("方括号不匹配")
      }
      if (q!="") bad("引号不匹配")
      return s
    }
    BEGIN {
      op=ENVIRON["OP"]; bom=ENVIRON["BOM"]; orig=ENVIRON["ORIGINAL"]
      sq=sprintf("%c",39); dq="\""; eol="\n"; key="model_verbosity"
    }
    {
      s=$0
      if (NR==1 && index(s,bom)==1) { prefix=bom; s=substr(s,4) }
      cr=sub(/\r$/,"",s); sep[NR]=cr ? "\r\n" : "\n"
      if (NR==1) eol=sep[NR]
      line[NR]=s
      if (s ~ /^[ \t]*($|#)/) next
      if (!depth && s ~ /^[ \t]*\[/) section=1
      if (section) {
        if (op=="check" && s ~ /^[ \t]*model_verbosity[ \t]*=/) subverb=1
        next
      }
      nested=depth; code=scan(s)
      if (nested) next
      if (!eq) bad("顶层键值格式无法识别")
      k=trim(substr(code,1,eq-1))
      if (index(k,"\\") || k=="") bad("顶层键名无法安全识别")
      if (k ~ /^"[^"]*"$/ || (substr(k,1,1)==sq && substr(k,length(k))==sq && !index(substr(k,2,length(k)-2),sq)))
        k=substr(k,2,length(k)-2)
      if (++seen[k]>1) bad("存在重复顶层键 " k)
      if (k!=key) next
      at=NR; val=trim(substr(code,eq+1)); q=substr(val,1,1)
      if ((q!=dq && q!=sq) || length(val)<2 || substr(val,length(val))!=q || index(substr(val,2,length(val)-2),q))
        bad("顶层 model_verbosity 的写法无法安全处理")
      pos=eq+index(substr(s,eq+1),val)
      replacement=substr(s,1,pos-1) q "medium" q substr(s,pos+length(val))
      medium=(val==dq "medium" dq || val==sq "medium" sq)
    }
    END {
      if (failed) exit 1
      if (depth) bad("顶层数组没有闭合")
      if (op=="inspect") { if (at) printf "%s",line[at]; exit }
      if (op=="check") {
        if (!medium) bad("顶层 model_verbosity 不是 medium")
        if (subverb) print "⚠️ 子分段也有 model_verbosity，使用对应 profile 时请核对。" > "/dev/stderr"
        exit
      }
      if (NR && !(ENVIRON["FINAL_LF"]+0)) sep[NR]=""
      printf "%s",prefix
      target=(op=="install" ? (at ? replacement : "model_verbosity = \"medium\"") : orig)
      if (!at && target!="") printf "%s%s",target,eol
      for (i=1;i<=NR;i++) {
        if (i!=at) printf "%s%s",line[i],sep[i]
        else if (target!="") printf "%s%s",target,sep[i]
      }
    }' < "$file"
}

check_local() {
  local marks
  toml "$config" check
  marks="$(text_filter "$agents" inspect)"
  [[ "$marks" == 1 ]] || fail '未找到完整的 AGENTS.md 模块。'
  echo '✅ 顶层配置和 AGENTS.md 标记检查通过。'
  if [[ -s "$home/AGENTS.override.md" ]]; then
    echo '⚠️ 同目录的 AGENTS.override.md 可能覆盖全局规则，请核对。'
  fi
}

check_cli() {
  local output status
  if ! command -v codex >/dev/null 2>&1; then
    echo '⚠️ 找不到 codex CLI，仅通过本地文件检查。'
    return 0
  fi
  if output="$(CODEX_HOME="$home" codex debug prompt-input ping 2>&1)"; then
    if ! printf '%s\n' "$output" | grep -F "$start" >/dev/null ||
       ! printf '%s\n' "$output" | grep -F "$end" >/dev/null; then
      fail 'CLI 输出中没有完整模块，请检查 AGENTS.override.md 和配置目录。'
    fi
    echo '✅ Codex CLI 的提示内容中已找到模块。'
  else
    status=$?
    if printf '%s\n' "$output" | grep -Ei 'not (logged|signed) in|please (log|sign) in|login required|authentication required|未登录' >/dev/null; then
      echo '⚠️ Codex CLI 尚未登录，仅通过本地文件检查。'
      return 0
    fi
    fail "codex debug prompt-input 执行失败（退出码 ${status}）。请检查 CLI 版本、配置和目录权限。"
  fi
}

# The manifest binds all three recovery inputs, including the distinction between
# an absent file and an existing empty file. Both installers use the same format.
digest() {
  local sum
  if command -v sha256sum >/dev/null 2>&1; then
    sum="$(sha256sum < "$1")" || return 1
  else
    sum="$(shasum -a 256 < "$1")" || return 1
  fi
  printf '%s' "${sum%% *}"
}

manifest() {
  local dir="$1" name path hash result=v1
  for name in AGENTS.md config.toml orig_top_verbosity.txt; do
    path="$dir/$name"
    [[ ! -L "$path" && ! -L "$path.absent" ]] || return 1
    if [[ -f "$path" && ! -e "$path.absent" ]]; then
      hash="$(digest "$path")" || return 1
    elif [[ "$name" != orig_top_verbosity.txt && ! -e "$path" && -f "$path.absent" && ! -s "$path.absent" ]]; then
      hash=absent
    else
      return 1
    fi
    result="$result $hash"
  done
  printf '%s' "$result"
}

validate_active() {
  local expected flag="$active/installed.flag"
  local problem='本轮安装记录 ACTIVE 缺失或损坏，无法确定原配置。请对照备份手动处理。'
  [[ -d "$active" && ! -L "$active" && -f "$flag" && ! -L "$flag" ]] || fail "$problem"
  expected="$(manifest "$active")" || fail "$problem"
  printf '%s' "$expected" | cmp -s - "$flag" || fail "$problem"
}

snapshot() {
  local path
  for path in "$agents" "$config"; do
    if [[ -f "$path" ]]; then
      cp -p "$path" "$backup/${path##*/}"
    else
      : > "$backup/${path##*/}.absent"
    fi
  done
  printf '%s' "$before" > "$backup/orig_top_verbosity.txt"
}
restore_one() {
  local name="$1"
  if [[ -f "$work/old.$name" ]]; then
    if cmp -s "$work/old.$name" "$home/$name"; then return 0; fi
    mv -f "$work/old.$name" "$home/$name"
  else
    rm -f "$home/$name"
  fi
}

work='' next_a='' next_c='' backup='' stage='' locked=0 changed_a=0 changed_c=0 new_active=0
cleanup() {
  local status=$? failed=0
  trap - EXIT
  trap '' HUP INT TERM
  set +e
  if [[ $status -ne 0 ]]; then
    if [[ -n "$backup" && -d "$backup/previous-state" && ! -e "$active" ]]; then
      mv "$backup/previous-state" "$active" || failed=1
    fi
    if [[ $changed_c == 1 ]]; then restore_one config.toml || failed=1; fi
    if [[ $changed_a == 1 ]]; then restore_one AGENTS.md || failed=1; fi
    if [[ $new_active == 1 && $failed == 0 && ! -d "$stage" ]]; then
      rm -rf "$active" || failed=1
    fi
    if [[ $failed == 1 ]]; then
      echo "❌ 回滚未完成，请从 $backup 恢复。临时文件保留在 $work" >&2
    elif [[ $changed_a == 1 || $changed_c == 1 ]]; then
      echo "已回滚这次修改。备份在 $backup" >&2
    fi
  fi
  if [[ -n "$next_a" ]]; then rm -f "$next_a"; fi
  if [[ -n "$next_c" ]]; then rm -f "$next_c"; fi
  if [[ -n "$work" && $failed == 0 ]]; then rm -rf "$work"; fi
  if [[ -n "$stage" ]]; then rm -rf "$stage"; fi
  if [[ $locked == 1 ]]; then
    rm -f "$root/.lock/LATEST"
    rmdir "$root/.lock"
  fi
  exit "$status"
}

preflight() {
  safe_file "$agents"
  safe_file "$config"
  marks="$(text_filter "$agents" inspect)"
  if [[ "$marks" == 1 ]]; then
    validate_active
  elif [[ -e "$active" || -L "$active" ]]; then
    fail '有本轮安装记录，但 AGENTS.md 中没有对应模块，请先核对备份。'
  elif [[ "$action" == remove ]]; then
    echo '未安装或已经卸载，无需卸载。'
    exit 0
  fi
  if [[ "$action" == install ]]; then
    [[ -f "$source_file" && -r "$source_file" && ! -L "$source_file" ]] || fail "找不到可用的源文件：$source_file"
    [[ ! "$source_file" -ef "$agents" ]] || fail '源文件和目标文件相同，无法安装。'
    text_filter "$source_file" source
  fi
  before="$(toml "$config" inspect)"
}

if [[ "$action" == check ]]; then
  safe_file "$agents"
  safe_file "$config"
  check_local
  check_cli
  exit 0
fi

for dir in "$home/backups" "$root" "$root/INITIAL"; do
  [[ ! -L "$dir" && ( ! -e "$dir" || -d "$dir" ) ]] || fail "备份目录不可用或是符号链接：$dir"
done
preflight
mkdir -p "$root"
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP
mkdir "$root/.lock" 2>/dev/null || fail "无法取得安装锁，请检查其他安装任务或目录权限：$root/.lock"
locked=1
preflight
safe_file "$root/LATEST"
work="$(mktemp -d "$home/.human-mode.XXXXXXXX")"
backup="$(mktemp -d "$root/$(date +%Y%m%d-%H%M%S)-XXXXXXXX")"
snapshot
echo "已备份到 $backup"
printf '%s\n' "$backup" > "$root/.lock/LATEST"
mv -f "$root/.lock/LATEST" "$root/LATEST"
original=''
if [[ "$action" == remove ]]; then
  original="$(cat "$active/orig_top_verbosity.txt")"
fi
next_a="$(mktemp "$home/.AGENTS.md.XXXXXXXX")"
next_c="$(mktemp "$home/.config.toml.XXXXXXXX")"
text_filter "$agents" "$action" > "$next_a"
toml "$config" "$action" "$original" > "$next_c"
new_marks="$(text_filter "$next_a" inspect)"
if [[ "$action" == install ]]; then
  [[ "$new_marks" == 1 ]] || fail '候选模块校验失败。'
  toml "$next_c" check
else
  [[ "$new_marks" == 0 ]] || fail '卸载后仍有残留标记。'
  restored="$(toml "$next_c" inspect)"
  [[ "$restored" == "$original" ]] || fail '无法准确还原原始配置行。'
fi

# Prepare rollback copies on the destination filesystem before either rename.
for name in AGENTS.md config.toml; do
  if [[ -f "$home/$name" ]]; then cp -p "$backup/$name" "$work/old.$name"; fi
done
if [[ "$marks" == 0 ]]; then
  if [[ ! -d "$root/INITIAL" ]]; then
    stage="$(mktemp -d "$root/.initial.XXXXXXXX")"
    cp -p "$backup/"* "$stage/"
    mv "$stage" "$root/INITIAL"
    stage=''
  fi
  stage="$(mktemp -d "$root/.active.XXXXXXXX")"
  cp -p "$backup/"* "$stage/"
  manifest "$stage" > "$stage/installed.flag"
  new_active=1
  mv "$stage" "$active"
  stage=''
fi

apply_one() {
  local name="$1" target="$home/$1" candidate="$2"
  safe_file "$target"
  if [[ -f "$backup/$name.absent" ]]; then
    [[ ! -e "$target" ]] || fail "$name 刚被其他程序创建，请重试。"
  else
    cmp -s "$backup/$name" "$target" || fail "$name 刚被其他程序修改，请重试。"
  fi
  if [[ "$name" == AGENTS.md ]]; then changed_a=1; else changed_c=1; fi
  if [[ "$action" == remove && ! -s "$candidate" && -f "$active/$name.absent" ]]; then
    rm -f "$target"
  else
    mv -f "$candidate" "$target"
  fi
}

apply_one AGENTS.md "$next_a"
apply_one config.toml "$next_c"
if [[ "$action" == install ]]; then
  check_local
  check_cli
  echo '🎉 部署完成！请重启 Codex 并新建对话。卸载用 ./install.sh --uninstall'
else
  marks="$(text_filter "$agents" inspect)"
  restored="$(toml "$config" inspect)"
  [[ "$marks" == 0 && "$restored" == "$original" ]] || fail '卸载后校验失败。'
  mv "$active" "$backup/previous-state"
  echo '🎉 卸载完成！请重启 Codex 并新建对话。'
fi
