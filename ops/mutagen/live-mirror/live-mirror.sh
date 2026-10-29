#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
source "$ROOT/lib.sh"

PROFILE="${1:-}"
COMMAND="${2:-}"
[[ -n "$PROFILE" ]] || { echo "usage: $0 <profile.json> <command>" >&2; exit 2; }
live_mirror_load_profile "$PROFILE"

# shellcheck disable=SC1091
source "$ROOT/runtime-versions.env"
MUTAGEN_BIN="${LIVE_MIRROR_MUTAGEN_BIN:-$HOME/.local/libexec/live-mirror/mutagen/$MUTAGEN_VERSION/bin/mutagen}"
SSH_BIN="${LIVE_MIRROR_SSH_BIN:-${MUTAGEN_SSH_PATH}/ssh}"
TAILSCALE_BIN="${LIVE_MIRROR_TAILSCALE_BIN:-tailscale}"

usage() {
  cat <<EOF
Usage: $0 $LIVE_MIRROR_PROFILE <command>

Commands:
  start       Ensure and flush the one-way replica
  ensure      Ensure the existing session or create it once
  status      Show detailed session status
  monitor     Stream session status
  flush       Force and await a synchronization cycle
  pause       Pause the session
  resume      Resume the existing session
  smoke       Verify propagation, exclusions and beta overwrite
  check       Verify the declared live session contract
  stop        Alias for pause

Destructive terminate, reset and session recreation are intentionally absent.
Profile: $LIVE_MIRROR_ID
Alpha:   $LIVE_MIRROR_SOURCE
Beta:    $LIVE_MIRROR_REMOTE
Mode:    one-way-replica
EOF
}

log() { printf 'live-mirror[%s]: %s\n' "$LIVE_MIRROR_ID" "$*"; }

local_file_mode() {
  if stat -f '%Lp' "$1" >/dev/null 2>&1; then
    stat -f '%Lp' "$1"
  else
    stat -c '%a' "$1"
  fi
}

require_commands() {
  [[ -x "$MUTAGEN_BIN" ]] || {
    echo "live-mirror[$LIVE_MIRROR_ID]: missing pinned Mutagen $MUTAGEN_VERSION: $MUTAGEN_BIN" >&2
    exit 127
  }
  [[ "$($MUTAGEN_BIN version)" == "$MUTAGEN_VERSION" ]] || {
    echo "live-mirror[$LIVE_MIRROR_ID]: Mutagen version mismatch" >&2
    exit 1
  }
  [[ -x "$SSH_BIN" ]] || { echo "live-mirror[$LIVE_MIRROR_ID]: missing SSH wrapper: $SSH_BIN" >&2; exit 127; }
}

prepare_known_hosts() {
  command -v "$TAILSCALE_BIN" >/dev/null 2>&1 || { echo "missing Tailscale CLI: $TAILSCALE_BIN" >&2; exit 127; }
  command -v jq >/dev/null 2>&1 || { echo "missing command: jq" >&2; exit 127; }
  install -d -m 0700 "$LIVE_MIRROR_STATE_ROOT" "$MUTAGEN_DATA_DIRECTORY"
  local candidate
  candidate="$(mktemp "$LIVE_MIRROR_STATE_ROOT/ssh_known_hosts.XXXXXX")"
  chmod 0600 "$candidate"
  if ! "$TAILSCALE_BIN" status --json | jq -er --arg host "$LIVE_MIRROR_REMOTE_NODE" '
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
  ' >"$candidate"; then
    rm -f "$candidate"
    return 1
  fi
  if [[ -f "$LIVE_MIRROR_KNOWN_HOSTS" ]] && cmp -s "$candidate" "$LIVE_MIRROR_KNOWN_HOSTS"; then
    rm -f "$candidate"
  else
    mv -f "$candidate" "$LIVE_MIRROR_KNOWN_HOSTS"
    chmod 0600 "$LIVE_MIRROR_KNOWN_HOSTS"
  fi
}

ensure_daemon() { "$MUTAGEN_BIN" daemon start >/dev/null; }
session_exists() { "$MUTAGEN_BIN" sync list "$LIVE_MIRROR_SESSION_NAME" >/dev/null 2>&1; }

assert_valid_alpha_source() {
  [[ -d "$LIVE_MIRROR_SOURCE" ]] || { echo "missing alpha source: $LIVE_MIRROR_SOURCE" >&2; exit 1; }
  [[ ! -f "$LIVE_MIRROR_SOURCE/.pi-cwd-placeholder" ]] || {
    echo "invalid alpha source: Pi placeholder directory: $LIVE_MIRROR_SOURCE" >&2
    exit 1
  }
}

ensure_paths() {
  assert_valid_alpha_source
  [[ -f "$LIVE_MIRROR_MARKER_SOURCE" ]] || { echo "missing marker source: $LIVE_MIRROR_MARKER_SOURCE" >&2; exit 1; }
  "$SSH_BIN" "$LIVE_MIRROR_REMOTE_HOST" "test -d '$LIVE_MIRROR_REMOTE_PATH'" || {
    echo "remote mirror root unavailable: $LIVE_MIRROR_REMOTE" >&2
    exit 1
  }
}

install_marker() {
  log "installing immutable runtime-mirror marker"
  "$SSH_BIN" "$LIVE_MIRROR_REMOTE_HOST" \
    "tmp=\$(mktemp); trap 'rm -f \"\$tmp\"' EXIT; cat > \"\$tmp\"; install -m 0444 -o root -g '$LIVE_MIRROR_GROUP' \"\$tmp\" '$LIVE_MIRROR_REMOTE_PATH/$LIVE_MIRROR_MARKER_NAME'" \
    <"$LIVE_MIRROR_MARKER_SOURCE"
}

start_remote_agent_mode_guard() {
  "$SSH_BIN" "$LIVE_MIRROR_REMOTE_HOST" \
    "(for i in \$(seq 1 400); do chmod 0700 ~/.mutagen-agent* 2>/dev/null || true; sleep 0.05; done) >'/tmp/live-mirror-$LIVE_MIRROR_ID-agent-mode.log' 2>&1 &" \
    </dev/null
}

create_session() {
  local args=(
    sync create
    --name "$LIVE_MIRROR_SESSION_NAME"
    --mode one-way-replica
    --ignore-vcs
    --no-global-configuration
    --permissions-mode manual
    --default-file-mode-beta 0644
    --default-directory-mode-beta 0755
    --default-owner-beta "$LIVE_MIRROR_OWNER"
    --default-group-beta "$LIVE_MIRROR_GROUP"
    --compression-beta zstandard
  )
  local ignore
  while IFS= read -r ignore; do
    args+=(--ignore "$ignore")
  done < <(live_mirror_profile_ignores)
  args+=("$LIVE_MIRROR_SOURCE" "$LIVE_MIRROR_REMOTE")
  log "creating declared one-way replica"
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
    log "resuming existing session: $LIVE_MIRROR_SESSION_NAME"
    "$MUTAGEN_BIN" sync resume "$LIVE_MIRROR_SESSION_NAME" >/dev/null || true
  else
    create_session
  fi
}

start() {
  ensure
  log "waiting for convergence"
  "$MUTAGEN_BIN" sync flush "$LIVE_MIRROR_SESSION_NAME" >/dev/null
  check
}

status() {
  require_commands
  ensure_daemon
  "$MUTAGEN_BIN" sync list --long "$LIVE_MIRROR_SESSION_NAME"
}

monitor() {
  require_commands
  ensure_daemon
  exec "$MUTAGEN_BIN" sync monitor "$LIVE_MIRROR_SESSION_NAME"
}

flush() {
  require_commands
  ensure_daemon
  session_exists || { echo "session does not exist: $LIVE_MIRROR_SESSION_NAME" >&2; exit 1; }
  "$MUTAGEN_BIN" sync flush "$LIVE_MIRROR_SESSION_NAME"
}

pause() {
  require_commands
  ensure_daemon
  if session_exists; then
    "$MUTAGEN_BIN" sync pause "$LIVE_MIRROR_SESSION_NAME"
  else
    log "session does not exist: $LIVE_MIRROR_SESSION_NAME"
  fi
}

resume() {
  require_commands
  ensure_daemon
  session_exists || { echo "session does not exist: $LIVE_MIRROR_SESSION_NAME; run start" >&2; exit 1; }
  "$MUTAGEN_BIN" sync resume "$LIVE_MIRROR_SESSION_NAME"
}

wait_remote() {
  local remote_command="$1" label="$2" started now
  started="$(date +%s)"
  for _ in $(seq 1 40); do
    if "$SSH_BIN" "$LIVE_MIRROR_REMOTE_HOST" "$remote_command" >/dev/null 2>&1; then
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
  session_exists || { echo "session does not exist: $LIVE_MIRROR_SESSION_NAME; run start" >&2; exit 1; }
  local id rel local_dir remote_dir local_file remote_file
  id="$(date +%s)-$$"
  rel=".live-mirror-smoke-$id"
  local_dir="$LIVE_MIRROR_SOURCE/$rel"
  remote_dir="$LIVE_MIRROR_REMOTE_PATH/$rel"
  local_file="$local_dir/visible.txt"
  remote_file="$remote_dir/visible.txt"
  cleanup() {
    rm -rf "$local_dir" 2>/dev/null || true
    "$MUTAGEN_BIN" sync flush "$LIVE_MIRROR_SESSION_NAME" >/dev/null 2>&1 || true
  }
  trap cleanup EXIT

  mkdir -p "$local_dir/node_modules" "$local_dir/.git" "$local_dir/secrets" "$local_dir/pb_data" "$local_dir/.cache"
  printf 'authoritative-create\n' >"$local_file"
  local blocked
  for blocked in .env node_modules/blocked .git/blocked secrets/blocked pb_data/blocked .cache/blocked; do
    printf 'must-not-sync\n' >"$local_dir/$blocked"
  done
  flush >/dev/null
  wait_remote "grep -qx 'authoritative-create' '$remote_file'" create
  for blocked in .env node_modules/blocked .git/blocked secrets/blocked pb_data/blocked .cache/blocked; do
    "$SSH_BIN" "$LIVE_MIRROR_REMOTE_HOST" "test ! -e '$remote_dir/$blocked'" || {
      echo "excluded path reached beta: $blocked" >&2
      exit 1
    }
  done
  printf 'authoritative-update\n' >"$local_file"
  flush >/dev/null
  wait_remote "grep -qx 'authoritative-update' '$remote_file'" update
  "$SSH_BIN" "$LIVE_MIRROR_REMOTE_HOST" "printf 'unauthorized-beta-write\\n' > '$remote_file'"
  flush >/dev/null
  wait_remote "grep -qx 'authoritative-update' '$remote_file'" "beta overwrite"
  grep -qx 'authoritative-update' "$local_file"
  rm -rf "$local_dir"
  flush >/dev/null
  wait_remote "test ! -e '$remote_dir'" delete
  trap - EXIT
  log "smoke OK: create/update/delete, mandatory exclusions and one-way authority"
}

check() {
  require_commands
  [[ -r "$LIVE_MIRROR_KNOWN_HOSTS" ]] || { echo "missing dedicated Tailscale known_hosts" >&2; exit 1; }
  [[ "$(local_file_mode "$LIVE_MIRROR_KNOWN_HOSTS")" == 600 ]] || { echo "unsafe known_hosts mode" >&2; exit 1; }
  assert_valid_alpha_source
  "$SSH_BIN" "$LIVE_MIRROR_REMOTE_HOST" \
    "test -r '$LIVE_MIRROR_REMOTE_PATH/$LIVE_MIRROR_MARKER_NAME' && test \"\$(stat -c '%U:%G:%a' '$LIVE_MIRROR_REMOTE_PATH/$LIVE_MIRROR_MARKER_NAME')\" = 'root:$LIVE_MIRROR_GROUP:444'" || {
    echo "remote mirror marker missing or unsafe" >&2
    exit 1
  }
  local details ignore
  details="$("$MUTAGEN_BIN" sync list --long "$LIVE_MIRROR_SESSION_NAME")"
  grep -Fq 'Synchronization mode: One Way Replica' <<<"$details"
  grep -Fq "URL: $LIVE_MIRROR_SOURCE" <<<"$details"
  grep -Fq "URL: $LIVE_MIRROR_REMOTE" <<<"$details"
  [[ "$(grep -Fc 'Connected: Yes' <<<"$details")" -eq 2 ]]
  grep -Fq 'Status: Watching for changes' <<<"$details"
  grep -Fq 'File mode: 0644' <<<"$details"
  grep -Fq 'Directory mode: 0755' <<<"$details"
  grep -Fq "Default file/directory owner: $LIVE_MIRROR_OWNER" <<<"$details"
  grep -Fq "Default file/directory group: $LIVE_MIRROR_GROUP" <<<"$details"
  while IFS= read -r ignore; do
    grep -Fq "$ignore" <<<"$details" || { echo "session ignore drift: $ignore" >&2; exit 1; }
  done < <(live_mirror_profile_ignores)
  printf 'live-mirror check OK: %s -> %s (one-way-replica)\n' "$LIVE_MIRROR_SOURCE" "$LIVE_MIRROR_REMOTE"
}

ENSURE_LOCK_DIR=""

release_ensure_lock() {
  [[ -n "$ENSURE_LOCK_DIR" ]] || return 0
  rm -f "$ENSURE_LOCK_DIR/pid"
  rmdir "$ENSURE_LOCK_DIR" 2>/dev/null || true
}

acquire_ensure_lock() {
  ENSURE_LOCK_DIR="$LIVE_MIRROR_STATE_ROOT/ensure.lock"
  local pid_file="$ENSURE_LOCK_DIR/pid"
  local holder=""

  install -d -m 0700 "$LIVE_MIRROR_STATE_ROOT"
  if ! mkdir "$ENSURE_LOCK_DIR" 2>/dev/null; then
    holder="$(cat "$pid_file" 2>/dev/null || true)"
    if [[ "$holder" =~ ^[0-9]+$ ]] && kill -0 "$holder" 2>/dev/null; then
      log "ensure already running (pid $holder); skipping overlapping launch"
      exit 0
    fi
    rm -f "$pid_file"
    rmdir "$ENSURE_LOCK_DIR" 2>/dev/null || {
      echo "live-mirror[$LIVE_MIRROR_ID]: unable to recover stale ensure lock" >&2
      exit 1
    }
    mkdir "$ENSURE_LOCK_DIR"
  fi

  printf '%s\n' "$$" >"$pid_file"
  trap 'release_ensure_lock' EXIT
  trap 'release_ensure_lock; exit 130' INT TERM
}

case "$COMMAND" in
  start|ensure|resume|smoke) live_mirror_assert_active_profile ;;
esac

# launchd schedules ensure independently of prior invocations. Serialize it so
# slow SSH/Tailscale checks cannot overlap and create duplicate sessions.
if [[ "$COMMAND" == "ensure" ]]; then
  acquire_ensure_lock
fi

case "$COMMAND" in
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
  *) echo "unknown command: $COMMAND" >&2; usage >&2; exit 2 ;;
esac
