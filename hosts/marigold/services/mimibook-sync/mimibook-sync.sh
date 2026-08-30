#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SESSION_NAME="${MIMIBOOK_SYNC_SESSION:-mimibook-buttercup}"
LOCAL_PATH="${MIMIBOOK_SYNC_LOCAL_PATH:-$HOME/c/mimibook}"
REMOTE_NODE="${MIMIBOOK_SYNC_REMOTE_NODE:-buttercup}"
REMOTE_HOST="${MIMIBOOK_SYNC_REMOTE_HOST:-root@host.tailnet.example.}"
REMOTE_PATH="${MIMIBOOK_SYNC_REMOTE_PATH:-/srv/mimibook/repo}"
REMOTE="$REMOTE_HOST:$REMOTE_PATH"
MARKER_NAME=".MIMIBOOK_MUTAGEN_MIRROR"
MARKER_SOURCE="${MIMIBOOK_SYNC_MARKER_SOURCE:-$ROOT/../../../buttercup/services/mimibook/$MARKER_NAME}"
MUTAGEN_BIN="${MUTAGEN_BIN:-$HOME/.local/libexec/mimibook-sync/bin/mutagen}"
STATE_ROOT="${MIMIBOOK_SYNC_STATE_DIR:-$HOME/.local/state/mimibook-sync}"
MUTAGEN_DATA_DIRECTORY="${MUTAGEN_DATA_DIRECTORY:-$STATE_ROOT/mutagen}"
MIMIBOOK_SYNC_KNOWN_HOSTS="${MIMIBOOK_SYNC_KNOWN_HOSTS:-$STATE_ROOT/ssh_known_hosts}"
MUTAGEN_SSH_PATH="${MUTAGEN_SSH_PATH:-$ROOT/openssh}"
SSH_BIN="${SSH_BIN:-$MUTAGEN_SSH_PATH/ssh}"
TAILSCALE_BIN="${TAILSCALE_BIN:-tailscale}"
export MIMIBOOK_SYNC_KNOWN_HOSTS MUTAGEN_DATA_DIRECTORY MUTAGEN_SSH_PATH

IGNORES=(
  "$MARKER_NAME"
  ".DS_Store"
  "result"
  ".bin"
  "node_modules"
  ".venv"
  "venv"
  "dist"
  "dist-cli"
  "build"
  "target"
  "tmp"
  ".tmp"
  ".cache"
  ".turbo"
  ".vite"
  "coverage"
  "__pycache__"
  "*.pyc"
  "*.log"
  "*.pem"
  "*.key"
  "*.p12"
  "*.age"
  "*.token"
  ".env"
  ".env.*"
  ".netrc"
  ".npmrc"
  ".pypirc"
  "auth.json"
  "credentials.json"
  "_secrets"
  "secrets"
  "*.sqlite"
  "*.sqlite-*"
  "logs"
  "/apps/book-pdf-review/public"
  "/apps/book-pdf-review/public-webapp"
  "/apps/book-cover/dist"
  "/apps/book-cover/dist-cli"
  "/build"
  "/target"
)

usage() {
  cat <<EOF
Usage: $0 <command>

Commands:
  start       Ensure the daemon and one-way replica session are running
  status      Show detailed session status
  monitor     Stream session status
  flush       Force and await a synchronization cycle
  pause       Pause the session
  resume      Resume an existing session
  smoke       Verify create/update/delete, exclusions and beta overwrite
  check       Read-only contract and runtime verification
  stop        Alias for pause

Destructive reset and terminate operations are intentionally absent.

Contract:
  alpha: $LOCAL_PATH
  beta:  $REMOTE
  mode:  one-way-replica (alpha is authoritative)
EOF
}

log() { printf 'mimibook-sync: %s\n' "$*"; }

require_commands() {
  [[ -x "$MUTAGEN_BIN" ]] || {
    echo "missing pinned Mutagen binary: $MUTAGEN_BIN; run mimibook-sync-apply first" >&2
    exit 127
  }
  command -v "$SSH_BIN" >/dev/null 2>&1 || { echo "missing SSH client: $SSH_BIN" >&2; exit 127; }
}

prepare_known_hosts() {
  command -v "$TAILSCALE_BIN" >/dev/null 2>&1 || { echo "missing Tailscale CLI: $TAILSCALE_BIN" >&2; exit 127; }
  command -v jq >/dev/null 2>&1 || { echo "missing command: jq" >&2; exit 127; }
  install -d -m 0700 "$STATE_ROOT" "$MUTAGEN_DATA_DIRECTORY"
  local candidate
  candidate="$(mktemp "$STATE_ROOT/ssh_known_hosts.XXXXXX")"
  chmod 0600 "$candidate"
  if ! "$TAILSCALE_BIN" status --json | jq -er --arg host "$REMOTE_NODE" '
    [((.Peer // {})[]), .Self]
    | map(select(. != null and .HostName == $host))
    | first as $peer
    | if $peer == null or (($peer.sshHostKeys // []) | length) == 0 then
        error("Tailscale SSH host keys unavailable for " + $host)
      else
        $peer.sshHostKeys[] as $key
        | ($peer.DNSName + " " + $key),
          ($peer.TailscaleIPs[] + " " + $key)
      end
  ' > "$candidate"; then
    rm -f "$candidate"
    return 1
  fi
  if [[ -f "$MIMIBOOK_SYNC_KNOWN_HOSTS" ]] && cmp -s "$candidate" "$MIMIBOOK_SYNC_KNOWN_HOSTS"; then
    rm -f "$candidate"
  else
    mv -f "$candidate" "$MIMIBOOK_SYNC_KNOWN_HOSTS"
    chmod 0600 "$MIMIBOOK_SYNC_KNOWN_HOSTS"
  fi
}

ensure_daemon() {
  "$MUTAGEN_BIN" daemon start >/dev/null
}

session_exists() {
  "$MUTAGEN_BIN" sync list "$SESSION_NAME" >/dev/null 2>&1
}

ensure_paths() {
  [[ -d "$LOCAL_PATH" ]] || { echo "missing local source: $LOCAL_PATH" >&2; exit 1; }
  [[ -f "$MARKER_SOURCE" ]] || { echo "missing mirror marker source: $MARKER_SOURCE" >&2; exit 1; }
  "$SSH_BIN" "$REMOTE_HOST" "test -d '$REMOTE_PATH'" || {
    echo "remote mirror root unavailable: $REMOTE" >&2
    exit 1
  }
}

install_marker() {
  log "installing immutable runtime-mirror marker"
  "$SSH_BIN" "$REMOTE_HOST" \
    "tmp=\$(mktemp); trap 'rm -f \"\$tmp\"' EXIT; cat > \"\$tmp\"; install -m 0444 -o root -g mimibook \"\$tmp\" '$REMOTE_PATH/$MARKER_NAME'" \
    < "$MARKER_SOURCE"
}

start_remote_agent_mode_guard() {
  # Tailscale's SFTP implementation can materialize Mutagen 0.18.1's transient
  # agent without its executable bit. Bound the workaround to first creation;
  # it touches only root's temporary .mutagen-agent* files and expires in 20s.
  "$SSH_BIN" "$REMOTE_HOST" \
    "(for i in \$(seq 1 400); do chmod 0700 ~/.mutagen-agent* 2>/dev/null || true; sleep 0.05; done) >/tmp/mimibook-mutagen-agent-mode.log 2>&1 &" \
    </dev/null
}

create_session() {
  local args=(
    sync create
    --name "$SESSION_NAME"
    --mode one-way-replica
    --ignore-vcs
    --no-global-configuration
    --permissions-mode manual
    --default-file-mode-beta 0644
    --default-directory-mode-beta 0755
    --default-owner-beta mimibook
    --default-group-beta mimibook
    --compression-beta zstandard
  )
  local ignore
  for ignore in "${IGNORES[@]}"; do
    args+=(--ignore "$ignore")
  done
  args+=("$LOCAL_PATH" "$REMOTE")
  log "creating one-way replica: $LOCAL_PATH -> $REMOTE"
  start_remote_agent_mode_guard
  "$MUTAGEN_BIN" "${args[@]}"
}

ensure() {
  require_commands
  prepare_known_hosts
  ensure_daemon
  ensure_paths
  install_marker
  if session_exists; then
    log "resuming existing session: $SESSION_NAME"
    "$MUTAGEN_BIN" sync resume "$SESSION_NAME" >/dev/null || true
  else
    create_session
  fi
}

start() {
  ensure
  log "waiting for initial convergence"
  "$MUTAGEN_BIN" sync flush "$SESSION_NAME" >/dev/null
  check
}

status() {
  require_commands
  ensure_daemon
  "$MUTAGEN_BIN" sync list --long "$SESSION_NAME"
}

monitor() {
  require_commands
  ensure_daemon
  exec "$MUTAGEN_BIN" sync monitor "$SESSION_NAME"
}

flush() {
  require_commands
  ensure_daemon
  session_exists || { echo "session does not exist: $SESSION_NAME" >&2; exit 1; }
  "$MUTAGEN_BIN" sync flush "$SESSION_NAME"
}

pause() {
  require_commands
  ensure_daemon
  if session_exists; then
    "$MUTAGEN_BIN" sync pause "$SESSION_NAME"
  else
    log "session does not exist: $SESSION_NAME"
  fi
}

resume() {
  require_commands
  ensure_daemon
  session_exists || { echo "session does not exist: $SESSION_NAME; run start" >&2; exit 1; }
  "$MUTAGEN_BIN" sync resume "$SESSION_NAME"
}

wait_remote() {
  local command="$1" label="$2"
  local started now
  started="$(date +%s)"
  for _ in $(seq 1 40); do
    if "$SSH_BIN" "$REMOTE_HOST" "$command" >/dev/null 2>&1; then
      now="$(date +%s)"
      log "$label in $((now - started))s"
      return 0
    fi
    sleep 1
  done
  echo "timeout waiting for remote condition: $label" >&2
  return 1
}

smoke() {
  require_commands
  ensure_daemon
  session_exists || { echo "session does not exist: $SESSION_NAME; run start" >&2; exit 1; }

  local id rel local_dir remote_dir local_file remote_file
  id="$(date +%s)-$$"
  rel=".mimibook-sync-smoke-$id"
  local_dir="$LOCAL_PATH/$rel"
  remote_dir="$REMOTE_PATH/$rel"
  local_file="$local_dir/visible.txt"
  remote_file="$remote_dir/visible.txt"

  cleanup() {
    rm -rf "$local_dir" 2>/dev/null || true
    "$MUTAGEN_BIN" sync flush "$SESSION_NAME" >/dev/null 2>&1 || true
    "$SSH_BIN" "$REMOTE_HOST" "rm -rf '$remote_dir'" >/dev/null 2>&1 || true
  }
  trap cleanup EXIT

  mkdir -p \
    "$local_dir/node_modules" "$local_dir/.bin" "$local_dir/dist" \
    "$local_dir/build" "$local_dir/target" "$local_dir/secrets" "$local_dir/.git"
  printf 'authoritative-create\n' > "$local_file"
  for blocked in .env .npmrc auth.json node_modules/blocked .bin/blocked dist/blocked build/blocked target/blocked secrets/blocked .git/blocked; do
    printf 'must-not-sync\n' > "$local_dir/$blocked"
  done
  flush >/dev/null
  wait_remote "grep -qx 'authoritative-create' '$remote_file'" "create"

  for blocked in .env .npmrc auth.json node_modules/blocked .bin/blocked dist/blocked build/blocked target/blocked secrets/blocked .git/blocked; do
    "$SSH_BIN" "$REMOTE_HOST" "test ! -e '$remote_dir/$blocked'" || {
      echo "excluded path reached beta: $blocked" >&2
      exit 1
    }
  done
  log "alpha exclusions verified"

  "$SSH_BIN" "$REMOTE_HOST" "install -d -m 0755 -o mimibook -g mimibook '$remote_dir/node_modules' && printf 'beta-cache\n' > '$remote_dir/node_modules/retained'"
  flush >/dev/null
  wait_remote "grep -qx 'beta-cache' '$remote_dir/node_modules/retained'" "beta cache retention"

  printf 'authoritative-update\n' > "$local_file"
  flush >/dev/null
  wait_remote "grep -qx 'authoritative-update' '$remote_file'" "update"

  "$SSH_BIN" "$REMOTE_HOST" "printf 'unauthorized-beta-write\\n' > '$remote_file'"
  flush >/dev/null
  wait_remote "grep -qx 'authoritative-update' '$remote_file'" "beta overwrite"
  grep -qx 'authoritative-update' "$local_file"

  # Delete the synchronized file rather than its parent: the ignored beta-owned
  # cache intentionally keeps the parent directory non-empty.
  rm -f "$local_file"
  flush >/dev/null
  wait_remote "test ! -e '$remote_file'" "delete"
  wait_remote "grep -qx 'beta-cache' '$remote_dir/node_modules/retained'" "beta cache retained after source delete"
  rm -rf "$local_dir"
  "$SSH_BIN" "$REMOTE_HOST" "rm -rf '$remote_dir'"
  trap - EXIT
  log "smoke OK: create/update/delete, exclusions, beta cache retention and one-way authority"
}

check() {
  require_commands
  [[ -r "$MIMIBOOK_SYNC_KNOWN_HOSTS" ]] || { echo "missing dedicated Tailscale known_hosts" >&2; exit 1; }
  [[ "$(stat -f '%Lp' "$MIMIBOOK_SYNC_KNOWN_HOSTS")" == 600 ]] || { echo "unsafe known_hosts mode" >&2; exit 1; }
  [[ -d "$LOCAL_PATH" ]] || { echo "missing local source: $LOCAL_PATH" >&2; exit 1; }
  "$SSH_BIN" "$REMOTE_HOST" "test -r '$REMOTE_PATH/$MARKER_NAME' && test \"\$(stat -c '%U:%G:%a' '$REMOTE_PATH/$MARKER_NAME')\" = root:mimibook:444" || {
    echo "remote mirror marker missing or unsafe" >&2
    exit 1
  }
  local details
  details="$("$MUTAGEN_BIN" sync list --long "$SESSION_NAME")"
  grep -Fq 'Synchronization mode: One Way Replica' <<<"$details"
  grep -Fq "URL: $LOCAL_PATH" <<<"$details"
  grep -Fq "URL: $REMOTE" <<<"$details"
  [[ "$(grep -Fc 'Connected: Yes' <<<"$details")" -eq 2 ]]
  grep -Fq 'Status: Watching for changes' <<<"$details"
  grep -Fq 'File mode: 0644' <<<"$details"
  grep -Fq 'Directory mode: 0755' <<<"$details"
  grep -Fq 'Default file/directory owner: mimibook' <<<"$details"
  grep -Fq 'Default file/directory group: mimibook' <<<"$details"
  local ignore
  for ignore in "${IGNORES[@]}"; do
    grep -Fq "$ignore" <<<"$details" || { echo "session ignore drift: $ignore" >&2; exit 1; }
  done
  printf 'mimibook sync check OK: %s -> %s (one-way-replica)\n' "$LOCAL_PATH" "$REMOTE"
}

main() {
  case "${1:-}" in
    start) start ;;
    ensure) ensure ;;
    status) status ;;
    monitor) monitor ;;
    flush) flush ;;
    pause|stop) pause ;;
    resume) resume ;;
    smoke) smoke ;;
    check) check ;;
    help|-h|--help|"") usage ;;
    *) echo "unknown command: $1" >&2; usage >&2; exit 2 ;;
  esac
}

main "$@"
