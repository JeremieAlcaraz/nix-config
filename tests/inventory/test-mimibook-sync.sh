#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SERVICE="$ROOT/hosts/marigold/services/mimibook-sync"
CONTROLLER="$SERVICE/mimibook-sync.sh"
MARKER="$ROOT/hosts/buttercup/services/mimibook/.MIMIBOOK_MUTAGEN_MIRROR"
PREPARE="$ROOT/hosts/buttercup/scripts/prepare-live.sh"
fail() { echo "mimibook-sync test failed: $*" >&2; exit 1; }

for file in \
  "$SERVICE/apply.sh" "$SERVICE/bootstrap.sh" "$SERVICE/check.sh" \
  "$SERVICE/mimibook-sync.sh" "$SERVICE/install-launchd.sh" \
  "$SERVICE/com.jeremiealcaraz.mimibook-sync.plist.template" \
  "$SERVICE/runtime-versions.env" "$SERVICE/openssh/ssh" "$SERVICE/openssh/scp" \
  "$MARKER" "$PREPARE" \
  "$ROOT/hosts/buttercup/services/mimibook/prepare-mirror.sh"; do
  [[ -f "$file" ]] || fail "missing contract file: $file"
done

[[ "$(jq -r '.spec.workloads[] | select(.name=="mimibook-sync") | .runtime' "$ROOT/hosts/marigold/inventory.yaml")" == native-launchd ]] || fail "Marigold workload is not native-launchd"
grep -Fq 'RUNTIME MIRROR — DO NOT EDIT HERE' "$MARKER" || fail "mirror marker warning missing"
grep -Fq 'never commits or pushes Git changes' "$MARKER" || fail "Git authority warning missing"
grep -Fq 'beta cache retained after source delete' "$CONTROLLER" || fail "beta-owned cache retention smoke is missing"
grep -Fq 'rm -f "$local_file"' "$CONTROLLER" || fail "smoke must delete the synchronized file without deleting its cache-owning parent"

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
if [[ "${1:-}" == sync && "${2:-}" == flush ]]; then exit 0; fi
if [[ "${1:-}" == sync && "${2:-}" == list ]]; then
  [[ -e "$FAKE_STATE" ]] || exit 1
  if [[ " $* " == *" --long "* ]]; then
    cat <<DETAILS
Name: mimibook-buttercup
Configuration:
    Synchronization mode: One Way Replica
    Ignores:
        .MIMIBOOK_MUTAGEN_MIRROR
        .DS_Store
        result
        .bin
        node_modules
        .venv
        venv
        dist
        dist-cli
        build
        target
        tmp
        .tmp
        .cache
        .turbo
        .vite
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
        *.sqlite
        *.sqlite-*
        logs
        /apps/book-pdf-review/public
        /apps/book-pdf-review/public-webapp
        /apps/book-cover/dist
        /apps/book-cover/dist-cli
        /build
        /target
Alpha:
    URL: $MIMIBOOK_SYNC_LOCAL_PATH
    Connected: Yes
Beta:
    URL: $MIMIBOOK_SYNC_REMOTE_HOST:$MIMIBOOK_SYNC_REMOTE_PATH
    File mode: 0644
    Directory mode: 0755
    Default file/directory owner: mimibook
    Default file/directory group: mimibook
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
{"Peer":{"nodekey:test":{"HostName":"buttercup","DNSName":"host.tailnet.example.","TailscaleIPs":["192.0.2.20"],"sshHostKeys":["ssh-ed25519 AAAATEST"]}},"Self":null}
JSON
EOF
chmod +x "$fake/bin/tailscale"

export HOME="$fake/home"
export MUTAGEN_BIN="$fake/bin/mutagen"
export SSH_BIN="$fake/bin/ssh"
export TAILSCALE_BIN="$fake/bin/tailscale"
export FAKE_LOG="$log"
export FAKE_STATE="$state"
export MIMIBOOK_SYNC_LOCAL_PATH="$fake/local"
export MIMIBOOK_SYNC_REMOTE_HOST=root@buttercup-test
export MIMIBOOK_SYNC_REMOTE_PATH=/srv/test/repo
export MIMIBOOK_SYNC_MARKER_SOURCE="$MARKER"

"$CONTROLLER" start >/dev/null
"$CONTROLLER" check >/dev/null
"$CONTROLLER" pause >/dev/null
"$CONTROLLER" resume >/dev/null
"$CONTROLLER" stop >/dev/null
"$CONTROLLER" start >/dev/null
[[ "$(grep -Fc 'mutagen <sync> <create>' "$log")" == 1 ]] || fail "existing session was recreated instead of recovered"
[[ "$(grep -Fc 'mutagen <sync> <pause> <mimibook-buttercup>' "$log")" == 2 ]] || fail "pause/stop fixture coverage is incomplete"
[[ "$(grep -Fc 'mutagen <sync> <resume> <mimibook-buttercup>' "$log")" -ge 2 ]] || fail "resume/recovery fixture coverage is incomplete"
known_hosts="$HOME/.local/state/mimibook-sync/ssh_known_hosts"
[[ "$(stat -f '%Lp' "$known_hosts")" == 600 ]] || fail "dedicated known_hosts mode is not 0600"
grep -Fq 'host.tailnet.example. ssh-ed25519 AAAATEST' "$known_hosts" || fail "Tailscale DNS host key missing"
grep -Fq '192.0.2.20 ssh-ed25519 AAAATEST' "$known_hosts" || fail "Tailscale IP host key missing"
grep -Fq 'chmod 0700 ~/.mutagen-agent*' "$log" || fail "bounded remote agent mode guard was not started"

for expected in \
  '<--name> <mimibook-buttercup>' \
  '<--mode> <one-way-replica>' \
  '<--ignore-vcs>' \
  '<--no-global-configuration>' \
  '<--default-owner-beta> <mimibook>' \
  '<--default-group-beta> <mimibook>' \
  '<--ignore> <.env>' \
  '<--ignore> <node_modules>' \
  '<--ignore> <*.sqlite>' \
  '<--ignore> </apps/book-pdf-review/public>' \
  '<--ignore> </apps/book-cover/dist>' \
  '<--ignore> </build>' \
  '<--ignore> </target>' \
  "<$fake/local> <root@buttercup-test:/srv/test/repo>"; do
  grep -Fq -- "$expected" "$log" || fail "Mutagen create argument missing: $expected"
done

if rg -n '^[[:space:]]*(reset|terminate)\)' "$CONTROLLER" >/dev/null; then
  fail "destructive normal command is exposed"
fi

HOME="$fake/dry-home" "$SERVICE/apply.sh" dry-run >/dev/null
"$PREPARE" dry-run >/dev/null
[[ ! -e "$fake/dry-home/Library/LaunchAgents/com.jeremiealcaraz.mimibook-sync.plist" ]] || fail "dry-run installed LaunchAgent"
[[ ! -e "$fake/dry-home/.local/libexec/mimibook-sync/bin/mutagen" ]] || fail "dry-run installed Mutagen"

plutil -lint "$SERVICE/com.jeremiealcaraz.mimibook-sync.plist.template" >/dev/null
for script in "$SERVICE"/*.sh "$SERVICE"/openssh/* "$PREPARE" "$ROOT/hosts/buttercup/services/mimibook/prepare-mirror.sh"; do
  bash -n "$script"
done

if rg -n 'j12z|bluebell|cosmos|oss-observatory|pb_data|contentdev' "$SERVICE" "$PREPARE" "$MARKER" >/dev/null; then
  fail "sync declaration references another workload"
fi

for recipe in start status monitor flush pause resume smoke check stop; do
  rg -q "^mimibook-sync-${recipe}:" "$ROOT/justfile" || fail "missing just recipe: $recipe"
done
rg -q '^mimibook-live-prepare ' "$ROOT/justfile" || fail "missing Buttercup prerequisite recipe"

printf 'mimibook-sync tests: pinned bootstrap, one-way contract, exclusions, beta retention declaration, marker, dry-runs and LaunchAgent passed\n'
