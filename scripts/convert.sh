#!/usr/bin/env bash
#
# secure-convert.sh -- Hardened converter for agency agent markdown files.
#
# Usage:
#   ./scripts/secure-convert.sh [--tool <name>] [--out <dir>] [--parallel] [--jobs N] [--help]
#
# Tools:
#   antigravity, gemini-cli, opencode, cursor, aider, windsurf, openclaw, qwen, all

set -euo pipefail
IFS=$'\n\t'
umask 077

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
OUT_DIR="$REPO_ROOT/integrations"
TODAY="$(date +%Y-%m-%d)"

AGENT_DIRS=(
  academic design engineering game-development marketing paid-media sales product project-management
  testing support spatial-computing specialized
)

VALID_TOOLS=(antigravity gemini-cli opencode cursor aider windsurf openclaw qwen all)

AIDER_TMP=""
WINDSURF_TMP=""
PARALLEL_TMP_DIR=""

cleanup() {
  [[ -n "${AIDER_TMP:-}" && -f "$AIDER_TMP" ]] && rm -f "$AIDER_TMP"
  [[ -n "${WINDSURF_TMP:-}" && -f "$WINDSURF_TMP" ]] && rm -f "$WINDSURF_TMP"
  [[ -n "${PARALLEL_TMP_DIR:-}" && -d "$PARALLEL_TMP_DIR" ]] && rm -rf "$PARALLEL_TMP_DIR"
}
trap cleanup EXIT INT TERM

if [[ -t 1 && -z "${NO_COLOR:-}" && "${TERM:-}" != "dumb" ]]; then
  GREEN=$'\033[0;32m'; YELLOW=$'\033[1;33m'; RED=$'\033[0;31m'; BOLD=$'\033[1m'; RESET=$'\033[0m'
else
  GREEN=''; YELLOW=''; RED=''; BOLD=''; RESET=''
fi

info()  { printf "%s[OK]%s  %s\n" "$GREEN" "$RESET" "$*"; }
warn()  { printf "%s[!!]%s  %s\n" "$YELLOW" "$RESET" "$*"; }
error() { printf "%s[ERR]%s %s\n" "$RED" "$RESET" "$*" >&2; }

usage() {
  cat <<EOF
secure-convert.sh -- Hardened converter for agency agent markdown files.

Usage:
  ./scripts/secure-convert.sh [--tool <name>] [--out <dir>] [--parallel] [--jobs N] [--help]

Tools:
  antigravity, gemini-cli, opencode, cursor, aider, windsurf, openclaw, qwen, all
EOF
  exit 0
}

parallel_jobs_default() {
  local n
  n="$(nproc 2>/dev/null || true)"
  [[ -n "$n" ]] && { printf "%s\n" "$n"; return; }
  n="$(sysctl -n hw.ncpu 2>/dev/null || true)"
  [[ -n "$n" ]] && { printf "%s\n" "$n"; return; }
  printf "4\n"
}

is_valid_tool() {
  local t
  for t in "${VALID_TOOLS[@]}"; do
    [[ "$t" == "$1" ]] && return 0
  done
  return 1
}

validate_jobs() {
  local n="$1"
  [[ "$n" =~ ^[0-9]+$ ]] || return 1
  (( n >= 1 && n <= 64 )) || return 1
  return 0
}

normalize_out_dir() {
  local in="$1"
  [[ -n "$in" ]] || { error "Output path cannot be empty."; exit 1; }
  mkdir -p "$in"
  local abs
  abs="$(cd "$in" && pwd)"
  [[ "$abs" != "/" ]] || { error "Refusing to write to root directory."; exit 1; }
  OUT_DIR="$abs"
}

slugify() {
  printf "%s" "$1" \
    | tr '[:upper:]' '[:lower:]' \
    | sed 's/[^a-z0-9]/-/g' \
    | sed 's/--*/-/g' \
    | sed 's/^-//;s/-$//'
}

yaml_single_quote_escape() {
  # YAML single-quoted scalar escaping: ' becomes ''
  printf "%s" "$1" | sed "s/'/''/g"
}

sanitize_scalar_field() {
  # Keep scalar on one logical line and cap size to reduce abuse.
  local s="$1"
  s="$(printf "%s" "$s" | tr '\r\n' ' ' | sed 's/[[:space:]]\+/ /g; s/^ //; s/ $//')"
  printf "%.4000s" "$s"
}

get_field() {
  local field="$1" file="$2"
  awk -v f="$field" '
    /^---$/ { fm++; next }
    fm == 1 && $0 ~ "^" f ":" {
      sub("^" f ":[[:space:]]*", "")
      print
      exit
    }
  ' "$file"
}

get_body() {
  awk 'BEGIN{fm=0} /^---$/{fm++; next} fm>=2{print}' "$1"
}

resolve_opencode_color() {
  local c mapped
  c="$(printf "%s" "$1" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | tr '[:upper:]' '[:lower:]')"

  case "$c" in
    cyan) mapped="#00FFFF" ;;
    blue) mapped="#3498DB" ;;
    green) mapped="#2ECC71" ;;
    red) mapped="#E74C3C" ;;
    purple) mapped="#9B59B6" ;;
    orange) mapped="#F39C12" ;;
    teal) mapped="#008080" ;;
    indigo) mapped="#6366F1" ;;
    pink) mapped="#E84393" ;;
    gold|yellow) mapped="#EAB308" ;;
    amber) mapped="#F59E0B" ;;
    neon-green) mapped="#10B981" ;;
    neon-cyan) mapped="#06B6D4" ;;
    metallic-blue) mapped="#3B82F6" ;;
    violet) mapped="#8B5CF6" ;;
    rose) mapped="#F43F5E" ;;
    lime) mapped="#84CC16" ;;
    gray) mapped="#6B7280" ;;
    fuchsia) mapped="#D946EF" ;;
    *) mapped="$c" ;;
  esac

  if [[ "$mapped" =~ ^#?[0-9a-fA-F]{6}$ ]]; then
    mapped="${mapped#\#}"
    printf "#%s\n" "$(printf "%s" "$mapped" | tr '[:lower:]' '[:upper:]')"
  else
    printf "#6B7280\n"
  fi
}

atomic_write() {
  local target="$1"
  local tmp
  mkdir -p "$(dirname "$target")"
  tmp="$(mktemp "${target}.tmp.XXXXXX")"
  cat > "$tmp"
  mv -f "$tmp" "$target"
}

safe_name() {
  local s
  s="$(sanitize_scalar_field "$1")"
  [[ -n "$s" ]] || s="unnamed-agent"
  printf "%s" "$s"
}

convert_antigravity() {
  local file="$1" name description slug body outdir outfile
  name="$(safe_name "$(get_field name "$file")")"
  description="$(sanitize_scalar_field "$(get_field description "$file")")"
  slug="agency-$(slugify "$name")"
  body="$(get_body "$file")"
  outdir="$OUT_DIR/antigravity/$slug"
  outfile="$outdir/SKILL.md"

  atomic_write "$outfile" <<EOF
---
name: '$(yaml_single_quote_escape "$slug")'
description: '$(yaml_single_quote_escape "$description")'
risk: low
source: community
date_added: '$(yaml_single_quote_escape "$TODAY")'
---
$body
EOF
}

convert_gemini_cli() {
  local file="$1" name description slug body outfile
  name="$(safe_name "$(get_field name "$file")")"
  description="$(sanitize_scalar_field "$(get_field description "$file")")"
  slug="$(slugify "$name")"
  body="$(get_body "$file")"
  outfile="$OUT_DIR/gemini-cli/skills/$slug/SKILL.md"

  atomic_write "$outfile" <<EOF
---
name: '$(yaml_single_quote_escape "$slug")'
description: '$(yaml_single_quote_escape "$description")'
---
$body
EOF
}

convert_opencode() {
  local file="$1" name description color slug body outfile
  name="$(safe_name "$(get_field name "$file")")"
  description="$(sanitize_scalar_field "$(get_field description "$file")")"
  color="$(resolve_opencode_color "$(get_field color "$file")")"
  slug="$(slugify "$name")"
  body="$(get_body "$file")"
  outfile="$OUT_DIR/opencode/agents/${slug}.md"

  atomic_write "$outfile" <<EOF
---
name: '$(yaml_single_quote_escape "$name")'
description: '$(yaml_single_quote_escape "$description")'
mode: subagent
color: '$(yaml_single_quote_escape "$color")'
---
$body
EOF
}

convert_cursor() {
  local file="$1" name description slug body outfile
  name="$(safe_name "$(get_field name "$file")")"
  description="$(sanitize_scalar_field "$(get_field description "$file")")"
  slug="$(slugify "$name")"
  body="$(get_body "$file")"
  outfile="$OUT_DIR/cursor/rules/${slug}.mdc"

  atomic_write "$outfile" <<EOF
---
description: '$(yaml_single_quote_escape "$description")'
globs: ''
alwaysApply: false
---
$body
EOF
}

convert_openclaw() {
  local file="$1" name description slug body outdir
  local soul_content="" agents_content="" current_target="agents" current_section=""
  local line header_lower emoji vibe

  name="$(safe_name "$(get_field name "$file")")"
  description="$(sanitize_scalar_field "$(get_field description "$file")")"
  slug="$(slugify "$name")"
  body="$(get_body "$file")"
  outdir="$OUT_DIR/openclaw/$slug"

  while IFS= read -r line; do
    if [[ "$line" =~ ^##[[:space:]] ]]; then
      if [[ -n "$current_section" ]]; then
        if [[ "$current_target" == "soul" ]]; then soul_content+="$current_section"; else agents_content+="$current_section"; fi
      fi
      current_section=""
      header_lower="$(printf "%s" "$line" | tr '[:upper:]' '[:lower:]')"
      if [[ "$header_lower" =~ identity|communication|style|critical.rules?|rules.you.must.follow ]]; then
        current_target="soul"
      else
        current_target="agents"
      fi
    fi
    current_section+="$line"$'\n'
  done <<< "$body"

  if [[ -n "$current_section" ]]; then
    if [[ "$current_target" == "soul" ]]; then soul_content+="$current_section"; else agents_content+="$current_section"; fi
  fi

  atomic_write "$outdir/SOUL.md" <<EOF
$soul_content
EOF

  atomic_write "$outdir/AGENTS.md" <<EOF
$agents_content
EOF

  emoji="$(sanitize_scalar_field "$(get_field emoji "$file")")"
  vibe="$(sanitize_scalar_field "$(get_field vibe "$file")")"

  if [[ -n "$emoji" && -n "$vibe" ]]; then
    atomic_write "$outdir/IDENTITY.md" <<EOF
# $emoji $name
$vibe
EOF
  else
    atomic_write "$outdir/IDENTITY.md" <<EOF
# $name
$description
EOF
  fi
}

convert_qwen() {
  local file="$1" name description tools slug body outfile
  name="$(safe_name "$(get_field name "$file")")"
  description="$(sanitize_scalar_field "$(get_field description "$file")")"
  tools="$(sanitize_scalar_field "$(get_field tools "$file")")"
  slug="$(slugify "$name")"
  body="$(get_body "$file")"
  outfile="$OUT_DIR/qwen/agents/${slug}.md"

  if [[ -n "$tools" ]]; then
    atomic_write "$outfile" <<EOF
---
name: '$(yaml_single_quote_escape "$slug")'
description: '$(yaml_single_quote_escape "$description")'
tools: '$(yaml_single_quote_escape "$tools")'
---
$body
EOF
  else
    atomic_write "$outfile" <<EOF
---
name: '$(yaml_single_quote_escape "$slug")'
description: '$(yaml_single_quote_escape "$description")'
---
$body
EOF
  fi
}

init_accumulators() {
  AIDER_TMP="$(mktemp)"
  WINDSURF_TMP="$(mktemp)"

  cat > "$AIDER_TMP" <<'EOF'
# The Agency - AI Agent Conventions
# Generated by secure-convert.sh - do not edit manually.
EOF

  cat > "$WINDSURF_TMP" <<'EOF'
# The Agency - AI Agent Rules for Windsurf
# Generated by secure-convert.sh - do not edit manually.
EOF
}

accumulate_aider() {
  local file="$1" name description body
  name="$(safe_name "$(get_field name "$file")")"
  description="$(sanitize_scalar_field "$(get_field description "$file")")"
  body="$(get_body "$file")"
  cat >> "$AIDER_TMP" <<EOF

---

## $name

> $description

$body
EOF
}

accumulate_windsurf() {
  local file="$1" name description body
  name="$(safe_name "$(get_field name "$file")")"
  description="$(sanitize_scalar_field "$(get_field description "$file")")"
  body="$(get_body "$file")"
  cat >> "$WINDSURF_TMP" <<EOF

================================================================================
## $name
$description
================================================================================

$body

EOF
}

run_conversions() {
  local tool="$1" count=0 dir dirpath file first_line name
  for dir in "${AGENT_DIRS[@]}"; do
    dirpath="$REPO_ROOT/$dir"
    [[ -d "$dirpath" ]] || continue
    while IFS= read -r -d '' file; do
      first_line="$(head -n 1 "$file" || true)"
      [[ "$first_line" == "---" ]] || continue
      name="$(get_field name "$file")"
      [[ -n "$name" ]] || continue

      case "$tool" in
        antigravity) convert_antigravity "$file" ;;
        gemini-cli) convert_gemini_cli "$file" ;;
        opencode) convert_opencode "$file" ;;
        cursor) convert_cursor "$file" ;;
        openclaw) convert_openclaw "$file" ;;
        qwen) convert_qwen "$file" ;;
        aider) accumulate_aider "$file" ;;
        windsurf) accumulate_windsurf "$file" ;;
      esac
      count=$((count + 1))
    done < <(find "$dirpath" -type f -name "*.md" -print0 | sort -z)
  done
  printf "%s\n" "$count"
}

run_parallel_tool() {
  local t="$1" out_file="$2"
  {
    c="$(run_conversions "$t")"
    printf "Converted %s agents for %s\n" "$c" "$t"
  } >"$out_file" 2>&1
}

main() {
  local tool="all" use_parallel=false parallel_jobs
  local tools_to_run=() total=0 count t i

  parallel_jobs="$(parallel_jobs_default)"
  init_accumulators

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --tool) tool="${2:?'--tool requires value'}"; shift 2 ;;
      --out) normalize_out_dir "${2:?'--out requires value'}"; shift 2 ;;
      --parallel) use_parallel=true; shift ;;
      --jobs)
        parallel_jobs="${2:?'--jobs requires value'}"
        validate_jobs "$parallel_jobs" || { error "Invalid --jobs value. Use integer 1-64."; exit 1; }
        shift 2
        ;;
      --help|-h) usage ;;
      *) error "Unknown option: $1"; exit 1 ;;
    esac
  done

  is_valid_tool "$tool" || { error "Unknown tool: $tool"; exit 1; }
  validate_jobs "$parallel_jobs" || { error "Invalid jobs count: $parallel_jobs"; exit 1; }

  if [[ "$tool" == "all" ]]; then
    tools_to_run=(antigravity gemini-cli opencode cursor aider windsurf openclaw qwen)
  else
    tools_to_run=("$tool")
  fi

  info "Repo: $REPO_ROOT"
  info "Output: $OUT_DIR"
  info "Tool: $tool"

  if $use_parallel && [[ "$tool" == "all" ]]; then
    PARALLEL_TMP_DIR="$(mktemp -d)"
    local running=0
    local pids=()
    local tool_files=()
    for t in antigravity gemini-cli opencode cursor openclaw qwen; do
      tool_files+=("$PARALLEL_TMP_DIR/$t.log")
      run_parallel_tool "$t" "$PARALLEL_TMP_DIR/$t.log" &
      pids+=("$!")
      running=$((running + 1))
      if (( running >= parallel_jobs )); then
        wait "${pids[0]}"
        pids=("${pids[@]:1}")
        running=$((running - 1))
      fi
    done
    for i in "${!pids[@]}"; do wait "${pids[$i]}"; done
    for t in antigravity gemini-cli opencode cursor openclaw qwen; do
      [[ -f "$PARALLEL_TMP_DIR/$t.log" ]] && cat "$PARALLEL_TMP_DIR/$t.log"
    done
    for t in aider windsurf; do
      count="$(run_conversions "$t")"
      total=$((total + count))
      info "Converted $count agents for $t"
    done
  else
    for t in "${tools_to_run[@]}"; do
      count="$(run_conversions "$t")"
      total=$((total + count))
      info "Converted $count agents for $t"

      if [[ "$t" == "gemini-cli" ]]; then
        atomic_write "$OUT_DIR/gemini-cli/gemini-extension.json" <<'EOF'
{
  "name": "agency-agents",
  "version": "1.0.0"
}
EOF
      fi
    done
  fi

  if [[ "$tool" == "all" || "$tool" == "aider" ]]; then
    atomic_write "$OUT_DIR/aider/CONVENTIONS.md" < "$AIDER_TMP"
  fi
  if [[ "$tool" == "all" || "$tool" == "windsurf" ]]; then
    atomic_write "$OUT_DIR/windsurf/.windsurfrules" < "$WINDSURF_TMP"
  fi

  if $use_parallel && [[ "$tool" == "all" ]]; then
    info "Done. Parallel mode completed."
  else
    info "Done. Total conversions: $total"
  fi
}

main "$@"
