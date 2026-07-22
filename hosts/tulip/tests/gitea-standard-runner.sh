#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SCRIPT="$ROOT/hosts/tulip/services/gitea-large-runner/configure-standard-labels.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
RUNNER_ROOT="$TMP/runner"
mkdir -p "$RUNNER_ROOT/data"

write_old_state() {
  chmod 0600 "$RUNNER_ROOT/runner.env" "$RUNNER_ROOT/data/.runner" 2>/dev/null || true
  cat >"$RUNNER_ROOT/runner.env" <<'EOF'
GITEA_INSTANCE_URL=http://gitea.example.test
GITEA_RUNNER_NAME=test-runner
GITEA_RUNNER_LABELS=large-runner:host
GITEA_RUNNER_REGISTRATION_TOKEN=<TEST_PLACEHOLDER>
EOF
  cat >"$RUNNER_ROOT/data/.runner" <<'EOF'
{"id":5,"name":"test-runner","token":"test-placeholder","labels":["large-runner:host"]}
EOF
  chmod 0400 "$RUNNER_ROOT/runner.env"
  chmod 0600 "$RUNNER_ROOT/data/.runner"
}

cat >"$TMP/systemctl-ok" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat >"$TMP/flock-ok" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$TMP/systemctl-ok" "$TMP/flock-ok"

write_old_state
RUNNER_ROOT="$RUNNER_ROOT" SYSTEMCTL_BIN="$TMP/systemctl-ok" FLOCK_BIN="$TMP/flock-ok" "$SCRIPT" apply
RUNNER_ROOT="$RUNNER_ROOT" SYSTEMCTL_BIN="$TMP/systemctl-ok" FLOCK_BIN="$TMP/flock-ok" "$SCRIPT" check
grep -Fxq 'GITEA_RUNNER_LABELS=large-runner:host,ubuntu-latest:host,standard-runner-canary:host' "$RUNNER_ROOT/runner.env"
jq -e '.labels == ["large-runner:host","ubuntu-latest:host","standard-runner-canary:host"]' "$RUNNER_ROOT/data/.runner" >/dev/null
[[ "$(stat -f '%Lp' "$RUNNER_ROOT/runner.env" 2>/dev/null || stat -c '%a' "$RUNNER_ROOT/runner.env")" == 400 ]]
[[ "$(stat -f '%Lp' "$RUNNER_ROOT/data/.runner" 2>/dev/null || stat -c '%a' "$RUNNER_ROOT/data/.runner")" == 600 ]]

cat >"$TMP/systemctl-fail-once" <<EOF
#!/usr/bin/env bash
count_file="$TMP/restart-count"
if [[ "\${1:-}" == restart ]]; then
  count=0
  [[ ! -f "\$count_file" ]] || count=\$(cat "\$count_file")
  count=\$((count + 1))
  printf '%s\n' "\$count" >"\$count_file"
  [[ "\$count" -gt 1 ]]
  exit
fi
exit 0
EOF
chmod +x "$TMP/systemctl-fail-once"

write_old_state
if RUNNER_ROOT="$RUNNER_ROOT" SYSTEMCTL_BIN="$TMP/systemctl-fail-once" FLOCK_BIN="$TMP/flock-ok" "$SCRIPT" apply; then
  echo "expected label apply failure" >&2
  exit 1
fi
grep -Fxq 'GITEA_RUNNER_LABELS=large-runner:host' "$RUNNER_ROOT/runner.env"
jq -e '.labels == ["large-runner:host"]' "$RUNNER_ROOT/data/.runner" >/dev/null

echo "Tulip standard runner label tests: success, check and rollback paths passed"
