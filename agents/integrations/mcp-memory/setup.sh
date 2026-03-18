#!/usr/bin/env bash
#
# setup.sh -- Hardened MCP memory integration setup helper
#
# Purpose:
#   - Validate environment and expected MCP config locations
#   - Optionally create a minimal secure MCP config when none exists
#   - Provide secure install guidance for memory server packages
#
# Usage:
#   ./setup.sh
#   ./setup.sh --write-config --server-command mcp-memory-server
#   ./setup.sh --write-config --config "$HOME/.config/claude/mcp.json" \
#              --server-command mcp-memory-server --server-arg --stdio
#

set -euo pipefail
IFS=$'\n\t'
umask 077

readonly SCRIPT_NAME="$(basename "$0")"

WRITE_CONFIG=false
QUIET=false
CONFIG_PATH=""
SERVER_COMMAND=""
SERVER_ARGS=()

print_usage() {
  cat <<'EOF'
Usage:
  setup.sh [options]

Options:
  --write-config                  Create MCP config if it does not already exist.
  --config PATH                   Target config path for --write-config.
  --server-command COMMAND        Memory server command name/path for config.
  --server-arg ARG                Server argument (repeatable).
  --quiet                         Reduce non-essential output.
  -h, --help                      Show this help.

Notes:
  - Existing config files are never modified by default.
  - --write-config fails if target file already exists.
EOF
}

log() {
  if [ "$QUIET" = false ]; then
    printf '%s\n' "$*"
  fi
}

err() {
  printf 'ERROR: %s\n' "$*" >&2
}

die() {
  err "$*"
  exit 1
}

is_safe_command() {
  # Allow simple command names or absolute/relative paths with safe characters.
  # Reject spaces and shell metacharacters to prevent malformed config values.
  case "$1" in
    *[!A-Za-z0-9._/\-]*|"") return 1 ;;
    *) return 0 ;;
  esac
}

detect_existing_config() {
  local found=()
  local candidates=(
    "$HOME/.config/claude/mcp.json"
    "$HOME/.cursor/mcp.json"
    ".mcp.json"
  )

  for p in "${candidates[@]}"; do
    if [ -f "$p" ]; then
      found+=("$p")
    fi
  done

  if [ "${#found[@]}" -gt 0 ]; then
    log "Detected MCP config file(s):"
    for p in "${found[@]}"; do
      log "  - $p"
    done
    return 0
  fi

  log "No MCP config file detected in common locations."
  return 1
}

json_escape() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\n'/\\n}"
  printf '%s' "$s"
}

build_args_json() {
  local out="["
  local first=true
  local a escaped
  for a in "${SERVER_ARGS[@]}"; do
    escaped="$(json_escape "$a")"
    if [ "$first" = true ]; then
      out="${out}\"${escaped}\""
      first=false
    else
      out="${out}, \"${escaped}\""
    fi
  done
  out="${out}]"
  printf '%s' "$out"
}

write_config_file() {
  [ -n "$CONFIG_PATH" ] || die "--config is required with --write-config"
  [ -n "$SERVER_COMMAND" ] || die "--server-command is required with --write-config"
  is_safe_command "$SERVER_COMMAND" || die "Unsafe --server-command value"

  if [ -e "$CONFIG_PATH" ]; then
    die "Refusing to overwrite existing file: $CONFIG_PATH"
  fi

  local dir
  dir="$(dirname "$CONFIG_PATH")"
  mkdir -p "$dir"

  local tmp
  tmp="$(mktemp "${CONFIG_PATH}.tmp.XXXXXX")"

  local esc_cmd args_json
  esc_cmd="$(json_escape "$SERVER_COMMAND")"
  args_json="$(build_args_json)"

  cat >"$tmp" <<EOF
{
  "mcpServers": {
    "memory": {
      "command": "${esc_cmd}",
      "args": ${args_json}
    }
  }
}
EOF

  chmod 600 "$tmp"
  mv -f "$tmp" "$CONFIG_PATH"
  log "Created secure MCP config at: $CONFIG_PATH"
}

print_secure_guidance() {
  cat <<'EOF'
MCP Memory Integration Setup

Security-first guidance:
1. Choose a trusted MCP memory server from a verified publisher.
2. Pin an exact version during install (avoid floating latest).
3. Verify package provenance (signature/checksum/maintainer identity).
4. Run with least privilege and avoid storing secrets in plain text memory.
5. Restrict config file permissions to owner-read/write.

Example secure install patterns:
- Python: pip install package-name==X.Y.Z
- Node:   npm install package-name@X.Y.Z --save-exact

Required memory tools:
- remember
- recall
- rollback
- search
EOF
}

parse_args() {
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --write-config)
        WRITE_CONFIG=true
        ;;
      --config)
        shift
        [ "$#" -gt 0 ] || die "Missing value for --config"
        CONFIG_PATH="$1"
        ;;
      --server-command)
        shift
        [ "$#" -gt 0 ] || die "Missing value for --server-command"
        SERVER_COMMAND="$1"
        ;;
      --server-arg)
        shift
        [ "$#" -gt 0 ] || die "Missing value for --server-arg"
        SERVER_ARGS+=("$1")
        ;;
      --quiet)
        QUIET=true
        ;;
      -h|--help)
        print_usage
        exit 0
        ;;
      *)
        die "Unknown option: $1 (use --help)"
        ;;
    esac
    shift
  done
}

main() {
  parse_args "$@"
  print_secure_guidance
  echo

  detect_existing_config || true
  echo

  if [ "$WRITE_CONFIG" = true ]; then
    write_config_file
    echo
  fi

  cat <<'EOF'
Next steps:
1. Install a trusted, pinned MCP memory server version.
2. Ensure your MCP config includes the memory server entry.
3. Add memory integration instructions to your agent definitions.
EOF
}

main "$@"
