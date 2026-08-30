#!/usr/bin/env bash
# shellcheck disable=SC2088 # Profile values deliberately preserve a literal ~/ prefix.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SERVICE="$ROOT/hosts/marigold/services/content-dev-sync"
CONTROLLER="$SERVICE/content-dev-sync.sh"
PROFILE="$SERVICE/live-mirror.json"
SHARED="$ROOT/ops/mutagen/live-mirror"
MARKER="$ROOT/hosts/bluebell/services/content-dev/.CONTENT_DEV_MUTAGEN_MIRROR"
fail() { echo "content-dev-sync test failed: $*" >&2; exit 1; }

for file in \
  "$SERVICE/apply.sh" "$SERVICE/bootstrap.sh" "$SERVICE/check.sh" \
  "$SERVICE/content-dev-sync.sh" "$SERVICE/install-launchd.sh" \
  "$SERVICE/com.j12z.content-dev-sync.plist.template" \
  "$SERVICE/runtime-versions.env" "$PROFILE" \
  "$SERVICE/openssh/ssh" "$SERVICE/openssh/scp" "$MARKER"; do
  [[ -f "$file" ]] || fail "missing contract file: $file"
done

[[ "$(jq -r '."$defs".workload.properties.runtime.enum[]' "$ROOT/schemas/host-inventory/v1.schema.json" | grep -xc native-launchd)" == 1 ]] || fail "native-launchd runtime missing from schema"
[[ "$(jq -r '.spec.workloads[] | select(.name=="content-dev-sync") | .runtime' "$ROOT/hosts/marigold/inventory.yaml")" == native-launchd ]] || fail "Marigold workload is not native-launchd"
grep -Fq 'RUNTIME MIRROR — DO NOT EDIT HERE' "$MARKER" || fail "mirror marker warning missing"
"$SHARED/profile.py" validate "$PROFILE" --repo-root "$ROOT" >/dev/null
[[ "$(jq -r '.id' "$PROFILE")" == content-dev-sync ]] || fail "shared profile id drift"
[[ "$(jq -r '.source' "$PROFILE")" == '~/code/j12zcontent' ]] || fail "shared alpha drift"
[[ "$(jq -r '.destination.host + ":" + .destination.path' "$PROFILE")" == 'root@host.tailnet.example.:/srv/j12zcontent/repo' ]] || fail "shared beta drift"
[[ "$(jq -r '.session.name' "$PROFILE")" == j12z-content-bluebell ]] || fail "shared session name drift"
[[ "$(jq -r '.session.state_directory' "$PROFILE")" == '~/.local/state/live-mirror/content-dev-sync' ]] || fail "new state isolation drift"
[[ "$(jq -r '.compatibility.strategy' "$PROFILE")" == replace ]] || fail "canary must use reversible replacement"
[[ "$(jq -r '.compatibility.legacy_state_directory' "$PROFILE")" == '~/.local/state/content-dev-sync' ]] || fail "legacy rollback state drift"
[[ "$(jq -r '.compatibility.legacy_session_name' "$PROFILE")" == j12z-content-bluebell ]] || fail "legacy session identity drift"
[[ "$(jq -r '.compatibility.legacy_launch_agent_label' "$PROFILE")" == com.j12z.content-dev-sync ]] || fail "legacy LaunchAgent identity drift"
for ignore in .CONTENT_DEV_MUTAGEN_MIRROR /exports .kiwi/state '**/.kiwi/state'; do
  jq -e --arg ignore "$ignore" '.ignores | index($ignore) != null' "$PROFILE" >/dev/null || fail "legacy profile ignore missing: $ignore"
done
merged_ignores="$("$SHARED/profile.py" ignores "$PROFILE" --repo-root "$ROOT" --common-ignores "$SHARED/common-ignores.txt")"
for ignore in .git .env node_modules secrets logs pb_data '*.sqlite' /exports; do
  grep -Fxq "$ignore" <<<"$merged_ignores" || fail "mandatory or legacy merged ignore missing: $ignore"
done

fake="$(mktemp -d)"
trap 'rm -rf "$fake"' EXIT
mkdir -p "$fake/home" "$fake/local" "$fake/bin"
log="$fake/commands.log"
state="$fake/session-exists"

cat >"$fake/bin/mutagen" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf 'mutagen' >>"$FAKE_LOG"
printf ' <%s>' "$@" >>"$FAKE_LOG"
printf '\n' >>"$FAKE_LOG"
if [[ "${1:-}" == version ]]; then echo 0.18.1; exit 0; fi
if [[ "${1:-}" == daemon && "${2:-}" == start ]]; then exit 0; fi
if [[ "${1:-}" == sync && "${2:-}" == create ]]; then touch "$FAKE_STATE"; exit 0; fi
if [[ "${1:-}" == sync && "${2:-}" == resume ]]; then exit 0; fi
if [[ "${1:-}" == sync && "${2:-}" == list ]]; then
  [[ -e "$FAKE_STATE" ]] || exit 1
  if [[ " $* " == *" --long "* ]]; then
    cat <<DETAILS
Name: j12z-content-bluebell
Configuration:
    Synchronization mode: One Way Replica
    Ignores:
        .CONTENT_DEV_MUTAGEN_MIRROR
        .DS_Store
        result
        node_modules
        .venv
        venv
        dist
        build
        tmp
        .tmp
        .cache
        .turbo
        .astro
        coverage
        __pycache__
        *.pyc
        *.log
        *.pem
        *.key
        *.p12
        *.age
        *.token
        .env
        .env.*
        .netrc
        .npmrc
        .pypirc
        auth.json
        credentials.json
        _secrets
        secrets
        /exports
        .kiwi/state
        **/.kiwi/state
Alpha:
    URL: $CONTENT_DEV_SYNC_LOCAL_PATH
    Connected: Yes
Beta:
    URL: $CONTENT_DEV_SYNC_REMOTE_HOST:$CONTENT_DEV_SYNC_REMOTE_PATH
    File mode: 0644
    Directory mode: 0755
    Default file/directory owner: contentdev
    Default file/directory group: contentdev
    Connected: Yes
Status: Watching for changes
DETAILS
  fi
  exit 0
fi
exit 0
EOF
chmod +x "$fake/bin/mutagen"

cat >"$fake/bin/ssh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf 'ssh' >>"$FAKE_LOG"
printf ' <%s>' "$@" >>"$FAKE_LOG"
printf '\n' >>"$FAKE_LOG"
cat >/dev/null || true
exit 0
EOF
chmod +x "$fake/bin/ssh"

cat >"$fake/bin/tailscale" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ "${1:-}" == status && "${2:-}" == --json ]]
cat <<'JSON'
{"Peer":{"nodekey:test":{"HostName":"bluebell","DNSName":"host.tailnet.example.","TailscaleIPs":["192.0.2.20"],"sshHostKeys":["ssh-ed25519 AAAATEST"]}},"Self":null}
JSON
EOF
chmod +x "$fake/bin/tailscale"

export HOME="$fake/home"
export MUTAGEN_BIN="$fake/bin/mutagen"
export SSH_BIN="$fake/bin/ssh"
export TAILSCALE_BIN="$fake/bin/tailscale"
export FAKE_LOG="$log"
export FAKE_STATE="$state"
export CONTENT_DEV_SYNC_LOCAL_PATH="$fake/local"
export CONTENT_DEV_SYNC_REMOTE_HOST=root@bluebell-test
export CONTENT_DEV_SYNC_REMOTE_PATH=/srv/test/repo
export CONTENT_DEV_SYNC_MARKER_SOURCE="$MARKER"

"$CONTROLLER" start >/dev/null
"$CONTROLLER" check >/dev/null
[[ "$(stat -f '%Lp' "$HOME/.local/state/content-dev-sync/ssh_known_hosts")" == 600 ]] || fail "dedicated known_hosts mode is not 0600"
grep -Fq 'host.tailnet.example. ssh-ed25519 AAAATEST' "$HOME/.local/state/content-dev-sync/ssh_known_hosts" || fail "Tailscale DNS host key missing"
grep -Fq '192.0.2.20 ssh-ed25519 AAAATEST' "$HOME/.local/state/content-dev-sync/ssh_known_hosts" || fail "Tailscale IP host key missing"

grep -Fq 'chmod 0700 ~/.mutagen-agent*' "$log" || fail "bounded remote agent mode guard was not started"

for expected in \
  '<--name> <j12z-content-bluebell>' \
  '<--mode> <one-way-replica>' \
  '<--ignore-vcs>' \
  '<--no-global-configuration>' \
  '<--default-owner-beta> <contentdev>' \
  '<--default-group-beta> <contentdev>' \
  '<--ignore> <.env>' \
  '<--ignore> <node_modules>' \
  '<--ignore> <.kiwi/state>' \
  '<--ignore> <**/.kiwi/state>' \
  '<--ignore> <secrets>' \
  '<--ignore> <*.pem>' \
  '<--ignore> </exports>' \
  "<$fake/local> <root@bluebell-test:/srv/test/repo>"; do
  grep -Fq -- "$expected" "$log" || fail "Mutagen create argument missing: $expected"
done

HOME="$fake/dry-home" "$SERVICE/apply.sh" dry-run >/dev/null
HOME="$fake/dry-home" "$SHARED/apply.sh" "$PROFILE" dry-run >/dev/null
HOME="$fake/dry-home" "$SHARED/launchd.sh" "$PROFILE" dry-run >/dev/null
[[ ! -e "$fake/dry-home/Library/LaunchAgents/com.j12z.content-dev-sync.plist" ]] || fail "dry-run installed LaunchAgent"
[[ ! -e "$fake/dry-home/.local/libexec/content-dev-sync/bin/mutagen" ]] || fail "dry-run installed Mutagen"

plutil -lint "$SERVICE/com.j12z.content-dev-sync.plist.template" >/dev/null
for script in "$SERVICE"/*.sh "$SERVICE"/openssh/*; do
  bash -n "$script"
done

if rg -n 'j12z-acacia|/srv/j12zdotcom|hosts/acacia|hosts/azalea|c/dotfiles' "$SERVICE"/*.sh "$SERVICE"/*.template "$SERVICE"/openssh/* >/dev/null; then
  fail "sync implementation references Acacia, Azalea or dotfiles"
fi

for recipe in start status monitor flush pause resume smoke check stop; do
  rg -q "^content-dev-sync-${recipe}:" "$ROOT/justfile" || fail "missing just recipe: $recipe"
done

printf 'content-dev-sync tests: pinned bootstrap, one-way contract, exclusions, marker, dry-run and LaunchAgent passed\n'
