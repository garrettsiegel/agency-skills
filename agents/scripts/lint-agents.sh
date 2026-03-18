#!/usr/bin/env bash
#
# Hardened agent markdown linter
# - Validates YAML-like frontmatter presence and required fields
# - Warns on missing recommended sections
# - Rejects unsafe file inputs (outside allowed dirs, symlinks, non-regular files)
# - Handles filenames safely with null-delimited discovery
#
# Usage:
#   ./scripts/lint-agents.sh [--] [file ...]
#   If no files are provided, scans all configured agent directories.

set -euo pipefail
IFS=$'\n\t'
umask 077

readonly MAX_FILE_BYTES=1048576

AGENT_DIRS=(
  design
  engineering
  game-development
  marketing
  paid-media
  sales
  product
  project-management
  testing
  support
  spatial-computing
  specialized
)

REQUIRED_FRONTMATTER=(
  name
  description
  color
)

RECOMMENDED_SECTIONS=(
  "Identity"
  "Core Mission"
  "Critical Rules"
)

errors=0
warnings=0

error() {
  printf 'ERROR %s\n' "$1"
  errors=$((errors + 1))
}

warn() {
  printf 'WARN  %s\n' "$1"
  warnings=$((warnings + 1))
}

in_allowed_dir() {
  local p="$1"
  local d
  for d in "${AGENT_DIRS[@]}"; do
    case "$p" in
      "$d"/*) return 0 ;;
    esac
  done
  return 1
}

is_markdown_file() {
  local p="$1"
  [[ "$p" == *.md ]]
}

validate_input_file() {
  local file="$1"

  if [[ "$file" == -* ]]; then
    error "$file: option-like filename is not allowed"
    return 1
  fi

  if ! in_allowed_dir "$file"; then
    error "$file: file is outside allowed agent directories"
    return 1
  fi

  if ! is_markdown_file "$file"; then
    error "$file: not a markdown file"
    return 1
  fi

  if [[ ! -e "$file" ]]; then
    error "$file: file does not exist"
    return 1
  fi

  if [[ -L "$file" ]]; then
    error "$file: symlink is not allowed"
    return 1
  fi

  if [[ ! -f "$file" ]]; then
    error "$file: not a regular file"
    return 1
  fi

  local size
  size=$(wc -c < "$file")
  if (( size > MAX_FILE_BYTES )); then
    error "$file: file too large (${size} bytes > ${MAX_FILE_BYTES} bytes)"
    return 1
  fi

  return 0
}

lint_file() {
  local file="$1"

  if ! validate_input_file "$file"; then
    return
  fi

  local first_line
  first_line=$(head -n 1 -- "$file" || true)
  if [[ "$first_line" != "---" ]]; then
    error "$file: missing frontmatter opening delimiter"
    return
  fi

  local second_delim_line
  second_delim_line=$(awk 'NR>1 && /^---[[:space:]]*$/ { print NR; exit }' "$file")
  if [[ -z "${second_delim_line:-}" ]]; then
    error "$file: missing frontmatter closing delimiter"
    return
  fi

  local frontmatter
  frontmatter=$(awk '
    NR==1 { next }
    /^---[[:space:]]*$/ { exit }
    { print }
  ' "$file")

  if [[ -z "${frontmatter//[[:space:]]/}" ]]; then
    error "$file: empty frontmatter"
    return
  fi

  local field
  for field in "${REQUIRED_FRONTMATTER[@]}"; do
    if ! grep -Eq "^[[:space:]]*${field}[[:space:]]*:" <<< "$frontmatter"; then
      error "$file: missing frontmatter field ${field}"
    fi
  done

  local body
  body=$(awk '
    BEGIN { seen=0 }
    /^---[[:space:]]*$/ { seen++; next }
    seen>=2 { print }
  ' "$file")

  local section
  for section in "${RECOMMENDED_SECTIONS[@]}"; do
    if ! grep -qiF "$section" <<< "$body"; then
      warn "$file: missing recommended section ${section}"
    fi
  done

  local words
  words=$(wc -w <<< "$body")
  if (( words < 50 )); then
    warn "$file: body seems very short (< 50 words)"
  fi
}

collect_files() {
  local -n out_ref="$1"
  out_ref=()

  if (( $# > 1 )); then
    local arg
    for arg in "${@:2}"; do
      out_ref+=("$arg")
    done
    return 0
  fi

  local dir
  local f
  for dir in "${AGENT_DIRS[@]}"; do
    [[ -d "$dir" ]] || continue
    while IFS= read -r -d '' f; do
      out_ref+=("$f")
    done < <(find "$dir" -type f -name '*.md' -print0)
  done

  if ((${#out_ref[@]} > 0)); then
    IFS=$'\n' out_ref=($(printf '%s\n' "${out_ref[@]}" | LC_ALL=C sort -u))
    unset IFS
  fi

  return 0
}

main() {
  local args=("$@")
  local files=()

  if (( ${#args[@]} > 0 )) && [[ "${args[0]}" == "--" ]]; then
    args=("${args[@]:1}")
  fi

  collect_files files "${args[@]}"

  if ((${#files[@]} == 0)); then
    printf 'No agent files found.\n'
    exit 1
  fi

  printf 'Linting %d agent files...\n\n' "${#files[@]}"

  local file
  for file in "${files[@]}"; do
    lint_file "$file"
  done

  printf '\nResults: %d error(s), %d warning(s) in %d files.\n' "$errors" "$warnings" "${#files[@]}"

  if (( errors > 0 )); then
    printf 'FAILED: fix the errors above before merging.\n'
    exit 1
  fi

  printf 'PASSED\n'
  exit 0
}

main "$@"
