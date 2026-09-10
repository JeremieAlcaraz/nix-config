#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SERVICE="$ROOT/hosts/buttercup/services/mimibook"
WORKSPACES="$SERVICE/workspaces"
fail() { echo "mimibook-workspaces test failed: $*" >&2; exit 1; }

for file in \
  controller.py controller.test.py config.json git-askpass.sh \
  install-controller.sh deploy-controller.sh install-gitea-credential.sh \
  check-controller.sh mimibook-workspace-controller.service \
  workspace-gitea.env.example README.md; do
  [[ -f "$WORKSPACES/$file" ]] || fail "missing declaration: $file"
done
for script in "$WORKSPACES"/*.sh; do bash -n "$script"; done
PYTHONDONTWRITEBYTECODE=1 python3 "$WORKSPACES/controller.test.py"
python3 -m json.tool "$WORKSPACES/config.json" >/dev/null

python3 - "$WORKSPACES/config.json" <<'PY'
import json,sys
p=json.load(open(sys.argv[1], encoding="utf-8"))
assert p["api_version"] == "infra.jeremiealcaraz.com/mimibook-workspaces/v1"
assert p["socket_path"] == "/run/mimibook-workspaces/controller.sock"
assert p["git_root"] == "/srv/mimibook/git"
assert p["workspace_root"] == "/srv/mimibook/workspaces"
assert p["state_root"] == "/var/lib/mimibook-workspaces"
assert p["remote_url"] == "https://host.tailnet.example/jeremiealcaraz/mimibook.git"
assert p["limits"]["diff_bytes"] <= 524288
assert p["limits"]["changed_files"] <= 100
PY

for expected in \
  'User=mimibook-git' \
  'Group=mimibook-workspaces' \
  'NoNewPrivileges=true' \
  'ProtectSystem=strict' \
  'ProtectProc=invisible' \
  'RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6' \
  'EnvironmentFile=-/etc/mimibook/workspace-gitea.env' \
  'ReadWritePaths=/run/mimibook-workspaces /srv/mimibook/git /srv/mimibook/workspaces /var/lib/mimibook-workspaces'; do
  grep -Fq "$expected" "$WORKSPACES/mimibook-workspace-controller.service" || fail "systemd boundary missing: $expected"
done

plan="$("$WORKSPACES/deploy-controller.sh" dry-run)"
grep -Fq 'DRY RUN: no host mutation' <<<"$plan" || fail "dry-run boundary missing"
grep -Fq 'leave PDF_REVIEW_CHAT_ENABLED=false' <<<"$plan" || fail "chat disable boundary missing"
grep -Fq 'do not create a credential, branch, commit, push, or remote merge' <<<"$plan" || fail "mutation boundary missing"
# shellcheck disable=SC2016 # Assert the literal remote-side variable references.
grep -Fq 'install -m 0640 -o mimibook-git -g mimibook-workspaces "$BUNDLE" "$CONTROLLER_BUNDLE"' "$WORKSPACES/install-controller.sh" || fail "root-only bundle handoff missing"
# shellcheck disable=SC2016 # Assert the literal remote unit variable.
grep -Fq 'systemctl restart "$UNIT"' "$WORKSPACES/install-controller.sh" || fail "controller deploy does not restart updated runtime"
grep -Eq 'split -b 4m .*payload' "$WORKSPACES/deploy-controller.sh" || fail "bounded transfer chunks missing"
grep -Fq 'sha256sum -c -' "$WORKSPACES/deploy-controller.sh" || fail "remote payload checksum missing"
grep -Fq 'cwd=cwd or self.config.state_root' "$WORKSPACES/controller.py" || fail "controller Git cwd fallback missing"
grep -Fq '"core.sharedRepository", "false"' "$WORKSPACES/controller.py" || fail "controller conflicts with RestrictSUIDSGID"
grep -Fq 'shutil.rmtree(workspace, ignore_errors=True)' "$WORKSPACES/controller.py" || fail "failed worktree preparation cleanup missing"
if "$WORKSPACES/deploy-controller.sh" apply >/dev/null 2>&1; then fail "controller apply accepted no confirmation"; fi
if "$WORKSPACES/install-gitea-credential.sh" >/dev/null 2>&1; then fail "credential install accepted no confirmation"; fi
grep -Fq 'request --json "{\"operation\":\"health\"}"' "$WORKSPACES/install-gitea-credential.sh" || fail "credential apply lacks socket readiness wait"
grep -Fq 'request --json "{\"operation\":\"refresh\"}"' "$WORKSPACES/install-gitea-credential.sh" || fail "credential apply lacks authenticated refresh"
if "$WORKSPACES/run-live-canary.sh" >/dev/null 2>&1; then fail "live canary accepted no confirmation"; fi
grep -Fq 'protected main unexpectedly succeeded' "$WORKSPACES/live-canary.py" || fail "live canary lacks main rejection assertion"
grep -Fq 'passed_then_deleted' "$WORKSPACES/live-canary.py" || fail "live canary lacks remote cleanup evidence"
if rg -q -- '(--force|-f).*push|push.*(--force|-f)' "$WORKSPACES/live-canary.py"; then fail "live canary contains a force push"; fi

rg -q 'branch_for\(proposal_id\)' "$WORKSPACES/controller.py" || fail "derived branch guard missing"
rg -q 'outside its editorial allowlist' "$WORKSPACES/controller.py" || fail "editorial allowlist missing"
rg -q 'The proposal changed after approval' "$WORKSPACES/controller.py" || fail "stale approval guard missing"
rg -q 'terminal proposal status' "$WORKSPACES/controller.py" || fail "terminal cleanup guard missing"
if rg -n 'PDF_REVIEW_CHAT_ENABLED=true|refs/heads/main.*push' "$WORKSPACES" >/dev/null; then
  fail "unsafe chat or main-push contract found"
fi
[[ "$(grep -c '^GITEA_TOKEN=' "$WORKSPACES/workspace-gitea.env.example")" == 1 ]] || fail "credential example drift"

printf 'mimibook-workspaces tests: isolated worktrees, bounded protocol, systemd sandbox and dry-run passed\n'
