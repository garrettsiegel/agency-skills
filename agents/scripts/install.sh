#!/usr/bin/env bash
set -euo pipefail
IFS=$'\n\t'
umask 077
PATH="/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export PATH

readonly SCRIPT_NAME="$(basename "$0")"
readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
readonly REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd -P)"
readonly INTEGRATIONS="${REPO_ROOT}/integrations"

ALL_TOOLS=(claude-code copilot antigravity gemini-cli opencode openclaw cursor aider windsurf qwen)
CONTENT_DIRS=(academic design engineering game-development marketing paid-media sales product project-management testing support spatial-computing specialized)

C_GREEN=''; C_YELLOW=''; C_RED=''; C_RESET=''
if [[ -t 1 && -z "${NO_COLOR:-}" && "${TERM:-}" != "dumb" ]]; then
  C_GREEN=$'\033[0;32m'
  C_YELLOW=$'\033[1;33m'
  C_RED=$'\033[0;31m'
  C_RESET=$'\033[0m'
fi

log_ok()   { printf "%s[OK]%s  %s\n" "$C_GREEN" "$C_RESET" "$*"; }
log_warn() { printf "%s[WARN]%s %s\n" "$C_YELLOW" "$C_RESET" "$*"; }
log_err()  { printf "%s[ERR]%s  %s\n" "$C_RED" "$C_RESET" "$*" >&2; }

die() { log_err "$*"; exit 1; }

need_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "Missing required command: $1"
}

contains_tool() {
  local t="$1" x
  for x in "${ALL_TOOLS[@]}"; do
    [[ "$x" == "$t" ]] && return 0
  done
  return 1
}

default_jobs() {
  local n
  n="$(getconf _NPROCESSORS_ONLN 2>/dev/null || true)"
  if [[ -n "${n}" && "${n}" =~ ^[0-9]+$ && "${n}" -ge 1 ]]; then
    printf "%s\n" "$n"
    return
  fi
  n="$(sysctl -n hw.ncpu 2>/dev/null || true)"
  if [[ -n "${n}" && "${n}" =~ ^[0-9]+$ && "${n}" -ge 1 ]]; then
    printf "%s\n" "$n"
    return
  fi
  printf "4\n"
}

is_valid_jobs() {
  [[ "$1" =~ ^[0-9]+$ ]] && (( "$1" >= 1 && "$1" <= 64 ))
}

usage() {
  cat <<'EOF'
Usage:
  ./scripts/install.sh [--tool <name>] [--parallel] [--jobs N] [--help]

Options:
  --tool <name>   Install one tool only. One of:
                  claude-code|copilot|antigravity|gemini-cli|opencode|openclaw|cursor|aider|windsurf|qwen
  --parallel      Install selected tools in parallel.
  --jobs N        Max parallel workers (1..64). Default: CPU count or 4.
  --help, -h      Show help.
EOF
}

assert_safe_dir() {
  local d="$1"
  if [[ -L "$d" ]]; then
    die "Refusing symlink directory: $d"
  fi
  mkdir -p "$d"
  if [[ -L "$d" ]]; then
    die "Refusing symlink directory after creation: $d"
  fi
}

safe_copy_file() {
  local src="$1"
  local dest="$2"

  [[ -f "$src" ]] || die "Source file missing: $src"
  [[ ! -L "$src" ]] || die "Refusing symlink source file: $src"

  local parent
  parent="$(dirname "$dest")"
  assert_safe_dir "$parent"

  if [[ -e "$dest" && -L "$dest" ]]; then
    die "Refusing to overwrite symlink file: $dest"
  fi

  install -m 0644 "$src" "$dest"
}

check_integrations() {
  [[ -d "$INTEGRATIONS" ]] || die "integrations/ not found. Run ./scripts/convert.sh first."
}

detect_claude_code() { [[ -d "${HOME}/.claude" ]]; }
detect_copilot()      { command -v code >/dev/null 2>&1 || [[ -d "${HOME}/.github" || -d "${HOME}/.copilot" ]]; }
detect_antigravity()  { [[ -d "${HOME}/.gemini/antigravity/skills" ]]; }
detect_gemini_cli()   { command -v gemini >/dev/null 2>&1 || [[ -d "${HOME}/.gemini" ]]; }
detect_cursor()       { command -v cursor >/dev/null 2>&1 || [[ -d "${HOME}/.cursor" ]]; }
detect_opencode()     { command -v opencode >/dev/null 2>&1 || [[ -d "${HOME}/.config/opencode" ]]; }
detect_aider()        { command -v aider >/dev/null 2>&1; }
detect_openclaw()     { command -v openclaw >/dev/null 2>&1 || [[ -d "${HOME}/.openclaw" ]]; }
detect_windsurf()     { command -v windsurf >/dev/null 2>&1 || [[ -d "${HOME}/.codeium" ]]; }
detect_qwen()         { command -v qwen >/dev/null 2>&1 || [[ -d "${HOME}/.qwen" ]]; }

is_detected() {
  case "$1" in
    claude-code) detect_claude_code ;;
    copilot) detect_copilot ;;
    antigravity) detect_antigravity ;;
    gemini-cli) detect_gemini_cli ;;
    opencode) detect_opencode ;;
    openclaw) detect_openclaw ;;
    cursor) detect_cursor ;;
    aider) detect_aider ;;
    windsurf) detect_windsurf ;;
    qwen) detect_qwen ;;
    *) return 1 ;;
  esac
}

install_claude_code() {
  local dest="${HOME}/.claude/agents"
  local count=0 d f first
  assert_safe_dir "$dest"

  for d in "${CONTENT_DIRS[@]}"; do
    [[ -d "${REPO_ROOT}/${d}" ]] || continue
    while IFS= read -r -d '' f; do
      first="$(head -n 1 "$f" || true)"
      [[ "$first" == "---" ]] || continue
      safe_copy_file "$f" "${dest}/$(basename "$f")"
      count=$((count + 1))
    done < <(find "${REPO_ROOT}/${d}" -type f -name "*.md" -print0)
  done

  log_ok "Claude Code: ${count} agents -> ${dest}"
}

install_copilot() {
  local dest1="${HOME}/.github/agents"
  local dest2="${HOME}/.copilot/agents"
  local count=0 d f first
  assert_safe_dir "$dest1"
  assert_safe_dir "$dest2"

  for d in "${CONTENT_DIRS[@]}"; do
    [[ -d "${REPO_ROOT}/${d}" ]] || continue
    while IFS= read -r -d '' f; do
      first="$(head -n 1 "$f" || true)"
      [[ "$first" == "---" ]] || continue
      safe_copy_file "$f" "${dest1}/$(basename "$f")"
      safe_copy_file "$f" "${dest2}/$(basename "$f")"
      count=$((count + 1))
    done < <(find "${REPO_ROOT}/${d}" -type f -name "*.md" -print0)
  done

  log_ok "Copilot: ${count} agents -> ${dest1}, ${dest2}"
}

install_antigravity() {
  local src="${INTEGRATIONS}/antigravity"
  local dest="${HOME}/.gemini/antigravity/skills"
  local count=0 d name
  [[ -d "$src" ]] || die "Missing source: $src"
  assert_safe_dir "$dest"

  while IFS= read -r -d '' d; do
    name="$(basename "$d")"
    assert_safe_dir "${dest}/${name}"
    safe_copy_file "${d}/SKILL.md" "${dest}/${name}/SKILL.md"
    count=$((count + 1))
  done < <(find "$src" -mindepth 1 -maxdepth 1 -type d -print0)

  log_ok "Antigravity: ${count} skills -> ${dest}"
}

install_gemini_cli() {
  local src="${INTEGRATIONS}/gemini-cli"
  local dest="${HOME}/.gemini/extensions/agency-agents"
  local count=0 d name
  [[ -d "$src" ]] || die "Missing source: $src"
  [[ -f "${src}/gemini-extension.json" ]] || die "Missing manifest: ${src}/gemini-extension.json"
  [[ -d "${src}/skills" ]] || die "Missing skills directory: ${src}/skills"

  assert_safe_dir "${dest}/skills"
  safe_copy_file "${src}/gemini-extension.json" "${dest}/gemini-extension.json"

  while IFS= read -r -d '' d; do
    name="$(basename "$d")"
    assert_safe_dir "${dest}/skills/${name}"
    safe_copy_file "${d}/SKILL.md" "${dest}/skills/${name}/SKILL.md"
    count=$((count + 1))
  done < <(find "${src}/skills" -mindepth 1 -maxdepth 1 -type d -print0)

  log_ok "Gemini CLI: ${count} skills -> ${dest}"
}

install_opencode() {
  local src="${INTEGRATIONS}/opencode/agents"
  local dest="${PWD}/.opencode/agents"
  local count=0 f
  [[ -d "$src" ]] || die "Missing source: $src"
  assert_safe_dir "$dest"

  while IFS= read -r -d '' f; do
    safe_copy_file "$f" "${dest}/$(basename "$f")"
    count=$((count + 1))
  done < <(find "$src" -maxdepth 1 -type f -name "*.md" -print0)

  log_ok "OpenCode: ${count} agents -> ${dest}"
}

install_openclaw() {
  local src="${INTEGRATIONS}/openclaw"
  local dest="${HOME}/.openclaw/agency-agents"
  local count=0 d name
  [[ -d "$src" ]] || die "Missing source: $src"
  assert_safe_dir "$dest"

  while IFS= read -r -d '' d; do
    name="$(basename "$d")"
    assert_safe_dir "${dest}/${name}"
    safe_copy_file "${d}/SOUL.md" "${dest}/${name}/SOUL.md"
    safe_copy_file "${d}/AGENTS.md" "${dest}/${name}/AGENTS.md"
    safe_copy_file "${d}/IDENTITY.md" "${dest}/${name}/IDENTITY.md"
    if command -v openclaw >/dev/null 2>&1; then
      if ! openclaw agents add -- "${name}" --workspace "${dest}/${name}" --non-interactive; then
        log_warn "OpenClaw registration failed for ${name}; files copied but registration skipped."
      fi
    fi
    count=$((count + 1))
  done < <(find "$src" -mindepth 1 -maxdepth 1 -type d -print0)

  log_ok "OpenClaw: ${count} workspaces -> ${dest}"
}

install_cursor() {
  local src="${INTEGRATIONS}/cursor/rules"
  local dest="${PWD}/.cursor/rules"
  local count=0 f
  [[ -d "$src" ]] || die "Missing source: $src"
  assert_safe_dir "$dest"

  while IFS= read -r -d '' f; do
    safe_copy_file "$f" "${dest}/$(basename "$f")"
    count=$((count + 1))
  done < <(find "$src" -maxdepth 1 -type f -name "*.mdc" -print0)

  log_ok "Cursor: ${count} rules -> ${dest}"
}

install_aider() {
  local src="${INTEGRATIONS}/aider/CONVENTIONS.md"
  local dest="${PWD}/CONVENTIONS.md"
  [[ -f "$src" ]] || die "Missing source: $src"
  [[ -e "$dest" ]] && die "Destination exists, refusing overwrite: $dest"
  safe_copy_file "$src" "$dest"
  log_ok "Aider: installed -> ${dest}"
}

install_windsurf() {
  local src="${INTEGRATIONS}/windsurf/.windsurfrules"
  local dest="${PWD}/.windsurfrules"
  [[ -f "$src" ]] || die "Missing source: $src"
  [[ -e "$dest" ]] && die "Destination exists, refusing overwrite: $dest"
  safe_copy_file "$src" "$dest"
  log_ok "Windsurf: installed -> ${dest}"
}

install_qwen() {
  local src="${INTEGRATIONS}/qwen/agents"
  local dest="${PWD}/.qwen/agents"
  local count=0 f
  [[ -d "$src" ]] || die "Missing source: $src"
  assert_safe_dir "$dest"

  while IFS= read -r -d '' f; do
    safe_copy_file "$f" "${dest}/$(basename "$f")"
    count=$((count + 1))
  done < <(find "$src" -maxdepth 1 -type f -name "*.md" -print0)

  log_ok "Qwen: ${count} agents -> ${dest}"
}

install_tool() {
  case "$1" in
    claude-code) install_claude_code ;;
    copilot) install_copilot ;;
    antigravity) install_antigravity ;;
    gemini-cli) install_gemini_cli ;;
    opencode) install_opencode ;;
    openclaw) install_openclaw ;;
    cursor) install_cursor ;;
    aider) install_aider ;;
    windsurf) install_windsurf ;;
    qwen) install_qwen ;;
    *) die "Unknown tool: $1" ;;
  esac
}

main() {
  need_cmd find
  need_cmd install
  need_cmd head

  local tool="all"
  local use_parallel=false
  local jobs
  jobs="$(default_jobs)"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --tool)
        [[ $# -ge 2 ]] || die "--tool requires a value"
        tool="$2"
        shift 2
        ;;
      --parallel)
        use_parallel=true
        shift
        ;;
      --jobs)
        [[ $# -ge 2 ]] || die "--jobs requires a value"
        jobs="$2"
        shift 2
        ;;
      --help|-h)
        usage
        exit 0
        ;;
      *)
        die "Unknown option: $1"
        ;;
    esac
  done

  is_valid_jobs "$jobs" || die "--jobs must be an integer between 1 and 64"

  check_integrations

  local selected=()
  local t
  if [[ "$tool" == "all" ]]; then
    for t in "${ALL_TOOLS[@]}"; do
      if is_detected "$t"; then
        selected+=("$t")
      fi
    done
  else
    contains_tool "$tool" || die "Unknown tool: $tool"
    selected=("$tool")
  fi

  if [[ "${#selected[@]}" -eq 0 ]]; then
    log_warn "No tools detected/selected. Nothing to install."
    exit 0
  fi

  log_ok "Installing: ${selected[*]}"

  if ! $use_parallel || [[ "${#selected[@]}" -eq 1 ]]; then
    for t in "${selected[@]}"; do
      install_tool "$t"
    done
    log_ok "Done."
    exit 0
  fi

  local tmp_dir
  tmp_dir="$(mktemp -d)"
  cleanup() {
    rm -rf "$tmp_dir"
  }
  trap cleanup EXIT INT TERM

  local pids=()
  local running=0
  for t in "${selected[@]}"; do
    (
      install_tool "$t"
    ) > "${tmp_dir}/${t}.log" 2>&1 &
    pids+=("$!")
    running=$((running + 1))

    while (( running >= jobs )); do
      wait -n 2>/dev/null || true
      running="$(jobs -pr | wc -l | tr -d ' ')"
    done
  done

  local rc=0
  local pid
  for pid in "${pids[@]}"; do
    if ! wait "$pid"; then
      rc=1
    fi
  done

  for t in "${selected[@]}"; do
    [[ -f "${tmp_dir}/${t}.log" ]] && cat "${tmp_dir}/${t}.log"
  done

  if (( rc != 0 )); then
    die "One or more installations failed."
  fi

  log_ok "Done."
}

main "$@"
