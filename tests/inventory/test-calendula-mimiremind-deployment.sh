#!/usr/bin/env bash
# shellcheck disable=SC2016 # Literal deployment-script fragments are asserted below.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DEPLOY="$ROOT/hosts/calendula/scripts/deploy-mimiremind.sh"
DASHBOARD_CONFIG="$ROOT/hosts/calendula/scripts/configure-mimiremind-dashboard.sh"
CONSUMER_CONFIG="$ROOT/hosts/calendula/scripts/configure-mimiremind-consumers.sh"
HOST_CHECK="$ROOT/hosts/calendula/scripts/check.sh"
RELEASE="$ROOT/hosts/calendula/services/mimiremind/release.json"
POLICY="$ROOT/scripts/inventory/fleet-certification-policy.json"
TMP="$(mktemp -d)"
GO_BIN="${GO_BIN:-$(command -v go || true)}"
[[ -n "$GO_BIN" ]] || GO_BIN=/opt/homebrew/bin/go
[[ -x "$GO_BIN" ]] || { echo "Go toolchain launcher not found" >&2; exit 1; }
trap 'rm -rf "$TMP"' EXIT

fail() { echo "Calendula MimiRemind deployment test failed: $*" >&2; exit 1; }

[[ -x "$DEPLOY" ]] || fail "deploy script is not executable"
[[ -x "$DASHBOARD_CONFIG" ]] || fail "dashboard configuration script is not executable"
[[ -x "$CONSUMER_CONFIG" ]] || fail "consumer registry configuration script is not executable"
bash -n "$DEPLOY" "$DASHBOARD_CONFIG" "$CONSUMER_CONFIG" "$HOST_CHECK"
python3 -m json.tool "$RELEASE" >/dev/null

[[ "$(jq -r '.product' "$RELEASE")" == mimiremind ]] || fail "wrong product"
[[ "$(jq -r '.sourceCommit' "$RELEASE")" =~ ^[0-9a-f]{40}$ ]] || fail "source commit is not pinned"
[[ "$(jq -r '.binarySha256' "$RELEASE")" =~ ^[0-9a-f]{64}$ ]] || fail "binary checksum is not pinned"
[[ "$(jq -r '.runtime.service' "$RELEASE")" == reminderd.service ]] || fail "compatibility unit changed"
[[ "$(jq -r '.runtime.binary' "$RELEASE")" == /opt/reminderd/reminderd ]] || fail "compatibility binary path changed"
[[ "$(jq -r '.runtime.database' "$RELEASE")" == /opt/reminderd/reminders.sqlite ]] || fail "production database path changed"
[[ "$(jq -r '.sourceRepo' "$RELEASE")" == "$(jq -r '.host_adapters.calendula.reminderd_source_repo' "$POLICY")" ]] || fail "reconstruction source repo drift"
[[ "$(jq -r '.sourceCommit' "$RELEASE")" == "$(jq -r '.host_adapters.calendula.reminderd_source_commit' "$POLICY")" ]] || fail "reconstruction source commit drift"
[[ "$(jq -r '.binarySha256' "$RELEASE")" == "$(jq -r '.host_adapters.calendula.reminderd_binary_sha256' "$POLICY")" ]] || fail "reconstruction binary checksum drift"

source_repo="$TMP/source"
mkdir -p "$source_repo"
git -C "$source_repo" init -q
git -C "$source_repo" config user.email fixture@example.invalid
git -C "$source_repo" config user.name Fixture
cat >"$source_repo/go.mod" <<'EOF'
module fixture-mimiremind
go 1.26.0
EOF
cat >"$source_repo/main.go" <<'EOF'
package main
func main() {}
EOF
git -C "$source_repo" add .
git -C "$source_repo" commit -qm init
commit="$(git -C "$source_repo" rev-parse HEAD)"
(
  cd "$source_repo"
  env GOTOOLCHAIN=go1.26.3 GOOS=linux GOARCH=amd64 CGO_ENABLED=0 \
    "$GO_BIN" build -trimpath -buildvcs=false -ldflags='-s -w' -o "$TMP/fixture" .
)
sha="$(shasum -a 256 "$TMP/fixture" | awk '{print $1}')"

jq --arg repo "$source_repo" --arg commit "$commit" --arg sha "$sha" '
  .sourceRepo=$repo | .sourceCommit=$commit | .binarySha256=$sha
' "$RELEASE" >"$TMP/release.json"

mkdir -p "$TMP/bin"
for command in ssh scp; do
  cat >"$TMP/bin/$command" <<'EOF'
#!/usr/bin/env bash
echo "remote command must not run during plan or rejected confirmation" >&2
exit 97
EOF
  chmod +x "$TMP/bin/$command"
done

plan="$(PATH="$TMP/bin:$PATH" GO_BIN="$GO_BIN" CALENDULA_RELEASE_FILE="$TMP/release.json" SSH_BIN="$TMP/bin/ssh" SCP_BIN="$TMP/bin/scp" "$DEPLOY" plan)"
grep -Fq 'plan verified; no SSH connection or runtime mutation performed' <<<"$plan" || fail "read-only plan did not complete"
grep -Fq "commit:           $commit" <<<"$plan" || fail "plan omitted source commit"
grep -Fq 'systemd service:  reminderd.service (preserved)' <<<"$plan" || fail "unit preservation missing"
grep -Fq 'SQLite database:  /opt/reminderd/reminders.sqlite (never replaced by a normal binary rollout)' <<<"$plan" || fail "database safety boundary missing"

for mode in stage backup apply rollback; do
  if PATH="$TMP/bin:$PATH" CALENDULA_RELEASE_FILE="$TMP/release.json" SSH_BIN="$TMP/bin/ssh" SCP_BIN="$TMP/bin/scp" "$DEPLOY" "$mode" wrong >"$TMP/$mode.log" 2>&1; then
    fail "$mode accepted an invalid confirmation"
  fi
  grep -Fq 'exact confirmation required' "$TMP/$mode.log" || fail "$mode failed for the wrong reason"
done

grep -Fq 'build -trimpath -buildvcs=false' "$DEPLOY" || fail "deterministic build flags missing"
grep -Fq 'cmp "$first" "$second"' "$DEPLOY" || fail "double-build comparison missing"
grep -Fq 'read.backup(write)' "$DEPLOY" || fail "coherent SQLite backup missing"
grep -Fq 'PRAGMA integrity_check' "$DEPLOY" || fail "SQLite integrity checks missing"
grep -Fq 'infra repository must be clean before a runtime mutation' "$DEPLOY" || fail "clean repository gate missing"
grep -Fq 'Authorization: Bearer $API_TOKEN' "$DEPLOY" || fail "authenticated metrics verification missing"
grep -Fq 'http://127.0.0.1:$PORT/dashboard/login' "$DEPLOY" || fail "private dashboard deployment check missing"
grep -Fq 'content-security-policy:' "$DEPLOY" || fail "dashboard security header check missing"
grep -Fq 'deployment check failed; restoring previous binary' "$DEPLOY" || fail "automatic binary rollback missing"
grep -Fq 'previous binary restored; SQLite was left in place' "$DEPLOY" || fail "manual rollback boundary missing"
! grep -Fq 'tailscale serve reset' "$DEPLOY" || fail "global Tailscale reset is forbidden"
"$DASHBOARD_CONFIG" plan | grep -Fq 'no SSH or environment mutation performed'
if "$DASHBOARD_CONFIG" apply wrong >"$TMP/dashboard-config.log" 2>&1; then
  fail "dashboard configuration accepted an invalid confirmation"
fi
grep -Fq 'dashboard-user:you@example.com' "$TMP/dashboard-config.log" || fail "dashboard confirmation boundary missing"
grep -Fq "MIMIREMIND_DASHBOARD_USERS=you@example.com" "$ROOT/hosts/calendula/services/mimiremind/mimiremind.env.example" || fail "dashboard allowlist example missing"

consumer_plan="$(PATH="$TMP/bin:$PATH" SSH_BIN="$TMP/bin/ssh" SCP_BIN="$TMP/bin/scp" "$CONSUMER_CONFIG" plan)"
grep -Fq 'plan verified; no SSH or runtime mutation performed' <<<"$consumer_plan" || fail "consumer registry plan is not offline"
grep -Eq 'registry sha256:   [0-9a-f]{64}' <<<"$consumer_plan" || fail "consumer registry plan omitted its hash"
if PATH="$TMP/bin:$PATH" SSH_BIN="$TMP/bin/ssh" SCP_BIN="$TMP/bin/scp" "$CONSUMER_CONFIG" apply wrong >"$TMP/consumer-config.log" 2>&1; then
  fail "consumer registry configuration accepted an invalid confirmation"
fi
grep -Fq 'exact confirmation required' "$TMP/consumer-config.log" || fail "consumer registry confirmation boundary missing"
grep -Fq 'install -m 0644 "$CANDIDATE" "$REGISTRY.new"' "$CONSUMER_CONFIG" || fail "consumer registry atomic candidate install missing"
grep -Fq 'mv -f "$REGISTRY.new" "$REGISTRY"' "$CONSUMER_CONFIG" || fail "consumer registry atomic replacement missing"
grep -Fq 'MIMIREMIND_CONSUMERS_FILE=/etc/mimiremind/consumers.json' "$ROOT/hosts/calendula/services/mimiremind/mimiremind.env.example" || fail "consumer registry environment example missing"
grep -Fq '/dashboard/api/consumers' "$HOST_CHECK" || fail "Calendula check does not compare dashboard consumers"
grep -Fq 'EXPECTED_REGISTRY_SHA' "$HOST_CHECK" || fail "Calendula check does not verify the runtime registry hash"
! grep -Fq 'tailscale serve' "$CONSUMER_CONFIG" || fail "consumer registry rollout must not mutate Tailscale Serve"

echo "Calendula MimiRemind deployment tests passed"
