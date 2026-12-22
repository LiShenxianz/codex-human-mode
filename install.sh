#!/usr/bin/env bash
set -euo pipefail

# Codex (GPT-6.3 Astra) Human-Mode Installer (macOS / Linux)
# Non-destructive block injection & precision uninstall:
#   - Preserves your existing AGENTS.md rules on install, upgrade, AND uninstall
#   - Preserves subsequent config.toml edits on uninstall by only reverting top-level model_verbosity
# Supports:
#   ./install.sh              -> Backup (preserves INITIAL snapshot), inject/update block, set top-level model_verbosity = "medium", self-check
#   ./install.sh --uninstall  -> Remove only the injected AGENTS.md block and revert top-level model_verbosity cleanly
#   ./install.sh --check      -> Run offline self-check without modifying files

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CODEX_HOME_DIR="${CODEX_HOME:-$HOME/.codex}"
BACKUP_ROOT="$CODEX_HOME_DIR/backups/codex-human-mode"
AGENTS_SRC="$SCRIPT_DIR/AGENTS.md"
AGENTS_DST="$CODEX_HOME_DIR/AGENTS.md"
CONFIG_DST="$CODEX_HOME_DIR/config.toml"
START_MARK="<!-- codex-human-mode:start -->"
END_MARK="<!-- codex-human-mode:end -->"

usage() {
  cat <<'EOF'
用法:
  ./install.sh              无损注入 Codex“说人话”模块并开启 model_verbosity = "medium"（保留你原有 AGENTS.md 与 config.toml）
  ./install.sh --uninstall  精准卸载注入模块并还原顶层 model_verbosity（保留你安装后新增的其他规则与配置）
  ./install.sh --check      仅执行本地离线自检（不修改文件）
EOF
}

extract_top_verbosity() {
  local cfg="$1"
  if [[ ! -f "$cfg" ]]; then
    return 0
  fi
  awk '/^[[:space:]]*\[/{exit} /^[[:space:]]*model_verbosity[[:space:]]*=/{print $0; exit}' "$cfg" 2>/dev/null || true
}

check_setup() {
  echo "▶ 正在执行本地离线自检（不消耗 Token）..."
  local top_verb
  top_verb="$(extract_top_verbosity "$CONFIG_DST")"
  if [[ "$top_verb" == *'"medium"'* ]]; then
    echo "  ✅ config.toml 顶层配置正确: $top_verb"
  else
    echo "  ❌ 未在 config.toml 顶层找到 model_verbosity = \"medium\""
    return 1
  fi

  local sub_verb
  sub_verb="$(awk 'BEGIN{in_sub=0} /^[[:space:]]*\[/{in_sub=1; sec=$0; next} in_sub && /^[[:space:]]*model_verbosity[[:space:]]*=/{print sec " -> " $0}' "$CONFIG_DST" 2>/dev/null || true)"
  if [[ -n "$sub_verb" ]]; then
    echo "  ⚠️ 提醒：检测到 config.toml 子分段（如 profile）中也设置了 model_verbosity，使用对应 profile 时会覆盖顶层设置："
    printf '%s\n' "$sub_verb" | sed 's/^/     /'
  fi

  if [[ -f "$AGENTS_DST" ]] && grep -Fq "$START_MARK" "$AGENTS_DST" && grep -Fq "$END_MARK" "$AGENTS_DST"; then
    echo "  ✅ AGENTS.md 已无损注入自然中文模块: $AGENTS_DST"
  else
    echo "  ❌ 未检测到完整的自然中文模块标记: $AGENTS_DST"
    return 1
  fi

  if [[ -f "$CODEX_HOME_DIR/AGENTS.override.md" ]]; then
    echo "  ⚠️ 提醒：检测到 $CODEX_HOME_DIR/AGENTS.override.md，它会优先生效并覆盖同目录 AGENTS.md，请确认是否需要保留。"
  fi

  if command -v codex >/dev/null 2>&1; then
    if CODEX_HOME="$CODEX_HOME_DIR" codex debug prompt-input "ping" 2>/dev/null | grep -Fq "$START_MARK"; then
      echo "  ✅ Codex CLI 解析通过，已确认自然中文模块注入模型"
    else
      echo "  ⚠️ Codex CLI 自检未检测到注入（可能是未登录或 CLI 版本差异），请重启客户端开新对话核对"
    fi
  else
    echo "  ℹ️ 未在 PATH 中检测到 codex CLI，已跳过 CLI 注入校验（Codex Desktop 重启后生效）"
  fi
}

inject_agents_block() {
  local src="$1"
  local dst="$2"
  local tmp_src tmp_file
  tmp_src="$(mktemp)"
  tmp_file="$(mktemp)"

  # Normalize source so END_MARK is always guaranteed to sit on its own line
  awk '{print}' "$src" > "$tmp_src"

  if [[ ! -f "$dst" ]]; then
    {
      printf '%s\n' "$START_MARK"
      cat "$tmp_src"
      printf '%s\n' "$END_MARK"
    } > "$dst"
    rm -f "$tmp_src" "$tmp_file"
    return 0
  fi

  local has_start=0 has_end=0
  grep -Fqx "$START_MARK" "$dst" && has_start=1 || true
  grep -Fqx "$END_MARK" "$dst" && has_end=1 || true

  if [[ "$has_start" -eq 1 && "$has_end" -eq 0 ]] || [[ "$has_start" -eq 0 && "$has_end" -eq 1 ]]; then
    rm -f "$tmp_src" "$tmp_file"
    echo "❌ 检测到 $dst 中的标记块不完整（缺少配对的 start/end 标记），已中止写入以保护你原有规则。" >&2
    exit 1
  fi

  if [[ "$has_start" -eq 1 && "$has_end" -eq 1 ]]; then
    awk -v start="$START_MARK" -v end="$END_MARK" -v src="$tmp_src" '
      $0 == start && !done_once {
        print start
        while ((getline line < src) > 0) print line
        close(src)
        print end
        in_block = 1
        done_once = 1
        next
      }
      $0 == end && in_block {
        in_block = 0
        next
      }
      !in_block { print }
    ' "$dst" > "$tmp_file"
    cat "$tmp_file" > "$dst"
  else
    {
      printf '%s\n' "$START_MARK"
      cat "$tmp_src"
      printf '%s\n\n' "$END_MARK"
      cat "$dst"
    } > "$tmp_file"
    cat "$tmp_file" > "$dst"
  fi
  rm -f "$tmp_src" "$tmp_file"
}

remove_agents_block() {
  local dst="$1"
  if [[ ! -f "$dst" ]]; then
    return 0
  fi

  local has_start=0 has_end=0
  grep -Fqx "$START_MARK" "$dst" && has_start=1 || true
  grep -Fqx "$END_MARK" "$dst" && has_end=1 || true

  if [[ "$has_start" -eq 0 && "$has_end" -eq 0 ]]; then
    echo "  ℹ️ AGENTS.md 中未检测到自然中文模块标记，未改动"
    return 0
  fi

  if [[ "$has_start" -ne 1 || "$has_end" -ne 1 ]]; then
    echo "  ❌ AGENTS.md 中的标记块不完整，为避免误删原有规则，已跳过自动修改；请手动查看 $dst" >&2
    return 1
  fi

  local tmp_file
  tmp_file="$(mktemp)"
  awk -v start="$START_MARK" -v end="$END_MARK" '
    $0 == start && !in_block {
      in_block = 1
      skip_blank = 1
      next
    }
    $0 == end && in_block {
      in_block = 0
      next
    }
    !in_block {
      if (skip_blank && $0 ~ /^[[:space:]]*$/) {
        skip_blank = 0
        next
      }
      skip_blank = 0
      print
    }
  ' "$dst" > "$tmp_file"

  if [[ ! -s "$tmp_file" ]] && [[ -f "$BACKUP_ROOT/INITIAL/AGENTS.md.absent" ]]; then
    rm -f "$dst"
    echo "  ✅ 已移除自然中文模块并清理空 AGENTS.md（安装前原本不存在）"
  else
    cat "$tmp_file" > "$dst"
    echo "  ✅ 已精准移除自然中文模块（你原本和后续新增的 AGENTS.md 规则均完整保留）"
  fi
  rm -f "$tmp_file"
}

update_top_level_verbosity() {
  local cfg="$1"
  local target_line="${2-}"

  if [[ ! -f "$cfg" ]]; then
    if [[ -n "$target_line" ]]; then
      printf '%s\n' "$target_line" > "$cfg"
      chmod 600 "$cfg" 2>/dev/null || true
    fi
    return 0
  fi

  local tmp_file
  tmp_file="$(mktemp)"
  local prev_blank=0
  awk -v target="$target_line" '
    BEGIN { in_top = 1; handled = 0; prev = "" }
    /^[[:space:]]*\[/ {
      if (in_top && !handled && target != "") {
        print target
        if (prev !~ /^[[:space:]]*$/) print ""
        handled = 1
      }
      in_top = 0
    }
    in_top && /^[[:space:]]*model_verbosity[[:space:]]*=/ {
      if (!handled && target != "") {
        print target
        prev = target
      }
      handled = 1
      next
    }
    { print; prev = $0 }
    END {
      if (in_top && !handled && target != "") {
        print target
      }
    }
  ' "$cfg" > "$tmp_file"
  cat "$tmp_file" > "$cfg"
  rm -f "$tmp_file"
}

do_install() {
  if [[ ! -f "$AGENTS_SRC" ]]; then
    echo "❌ 找不到源文件: $AGENTS_SRC"
    exit 1
  fi

  mkdir -p "$CODEX_HOME_DIR" "$BACKUP_ROOT"
  local ts bdir
  ts="$(date +%Y%m%d-%H%M%S)"
  bdir="$BACKUP_ROOT/$ts"
  mkdir -p "$bdir"

  if [[ -f "$AGENTS_DST" ]]; then
    cp -p "$AGENTS_DST" "$bdir/AGENTS.md"
  else
    touch "$bdir/AGENTS.md.absent"
  fi

  if [[ -f "$CONFIG_DST" ]]; then
    cp -p "$CONFIG_DST" "$bdir/config.toml"
  else
    touch "$bdir/config.toml.absent"
  fi

  # Save permanent first-install snapshot & original top-level model_verbosity once
  if [[ ! -d "$BACKUP_ROOT/INITIAL" ]]; then
    mkdir -p "$BACKUP_ROOT/INITIAL"
    cp -p "$bdir/"* "$BACKUP_ROOT/INITIAL/"
    local orig_verb
    orig_verb="$(extract_top_verbosity "$CONFIG_DST")"
    printf '%s' "$orig_verb" > "$BACKUP_ROOT/INITIAL/orig_top_verbosity.txt"
  fi

  echo "$bdir" > "$BACKUP_ROOT/LATEST"
  echo "▶ 已备份当前配置到: $bdir"

  inject_agents_block "$AGENTS_SRC" "$AGENTS_DST"
  update_top_level_verbosity "$CONFIG_DST" 'model_verbosity = "medium"'

  echo "▶ 已无损注入自然中文模块（保留你原有的 AGENTS.md 规则），并在 config.toml 顶层设置 model_verbosity = \"medium\""
  check_setup || true

  echo ""
  echo "🎉 部署完成！请彻底重启 Codex 客户端（或重开终端），新建空白对话开始体验。"
  echo "   如需随时卸载，运行: ./install.sh --uninstall"
}

do_uninstall() {
  remove_agents_block "$AGENTS_DST"

  if [[ -f "$BACKUP_ROOT/INITIAL/config.toml.absent" ]] && [[ -f "$CONFIG_DST" ]]; then
    # Only remove config.toml if our verbosity line was the sole content; otherwise just remove that line
    update_top_level_verbosity "$CONFIG_DST" ""
    if [[ -z "$(tr -d '[:space:]' < "$CONFIG_DST")" ]]; then
      rm -f "$CONFIG_DST"
      echo "  ✅ 已清理新创建的 config.toml（安装前原本不存在）"
    else
      echo "  ✅ 已移除顶层 model_verbosity（保留你安装后新增的 config.toml 配置）"
    fi
  elif [[ -f "$CONFIG_DST" ]]; then
    local orig_verb=""
    if [[ -f "$BACKUP_ROOT/INITIAL/orig_top_verbosity.txt" ]]; then
      orig_verb="$(cat "$BACKUP_ROOT/INITIAL/orig_top_verbosity.txt")"
    fi
    update_top_level_verbosity "$CONFIG_DST" "$orig_verb"
    if [[ -n "$orig_verb" ]]; then
      echo "  ✅ 已将 config.toml 顶层还原为: ${orig_verb}（其余配置未动）"
    else
      echo "  ✅ 已移除 config.toml 顶层 model_verbosity（恢复默认，其余配置未动）"
    fi
  fi

  if [[ -d "$BACKUP_ROOT/INITIAL" ]]; then
    echo "  ℹ️ 首次安装前的完整原始备份仍保存在: $BACKUP_ROOT/INITIAL"
  fi
  echo "🎉 卸载完成！请彻底重启 Codex 客户端使变更生效。"
}

case "${1:-}" in
  "" ) do_install ;;
  --uninstall ) do_uninstall ;;
  --check ) check_setup ;;
  -h|--help ) usage ;;
  * ) echo "未知参数: $1"; usage; exit 1 ;;
esac
