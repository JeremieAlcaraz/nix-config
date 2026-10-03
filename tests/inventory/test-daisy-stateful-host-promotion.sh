#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
fail() { echo "stateful Daisy promotion test failed: $*" >&2; exit 1; }

for mapping in 'lotus garage' 'freesia dashboard' 'gardenia twenty'; do
  read -r host app <<<"$mapping"
  [[ ! -e "$ROOT/hosts/daisy/apps/$app" ]] || fail "legacy declaration remains: $app"
  [[ -d "$ROOT/hosts/$host/services/$app" ]] || fail "missing canonical declaration: $host/$app"
  [[ "$("$ROOT/hosts/daisy/scripts/resolve-app-dir.sh" "$app" "$host")" == "$ROOT/hosts/$host/services/$app" ]] || fail "explicit resolver mismatch: $app"
  [[ "$("$ROOT/hosts/daisy/scripts/resolve-app-dir.sh" "$app")" == "$ROOT/hosts/$host/services/$app" ]] || fail "implicit resolver mismatch: $app"
  "$ROOT/ops/proxmox/lxc-app-host/check-layout.sh" --host "$host" >/dev/null
done

[[ "$(yq -r '.spec.lxc.expected_state' "$ROOT/hosts/lotus/inventory.yaml")" == running ]] || fail "Lotus state"
[[ "$(yq -r '.spec.lxc.expected_state' "$ROOT/hosts/freesia/inventory.yaml")" == running ]] || fail "Freesia state"
[[ "$(yq -r '.spec.lxc.expected_state' "$ROOT/hosts/gardenia/inventory.yaml")" == stopped ]] || fail "Gardenia state"
[[ "$(yq -r '.spec.lxc.onboot' "$ROOT/hosts/gardenia/inventory.yaml")" == false ]] || fail "Gardenia onboot policy"
[[ "$(yq -r '.spec.management.apply // ""' "$ROOT/hosts/gardenia/inventory.yaml")" == "" ]] || fail "Gardenia must not advertise normal apply"
for host in lotus freesia gardenia; do
  [[ "$(yq -r '.spec.backup.configured' "$ROOT/hosts/$host/inventory.yaml")" == true ]] || fail "$host backup not configured"
done

grep -q 'v2.2.0' "$ROOT/hosts/lotus/services/garage/garage.service" || fail "Garage image pin lost"
grep -q 'After=network-online.target garage.service' "$ROOT/hosts/lotus/services/garage/garage-thumbnail-worker.service" || fail "Garage thumbnail worker dependency lost"
grep -q 'GARAGE_THUMBNAIL_BUCKETS' "$ROOT/hosts/daisy/scripts/garage-render-secrets.sh" || fail "Garage thumbnail worker env rendering lost"
grep -q 'thumbnail-worker-venv' "$ROOT/hosts/daisy/scripts/garage-bootstrap.sh" || fail "Garage thumbnail worker bootstrap lost"
grep -q 'def thumbnail_key' "$ROOT/hosts/lotus/services/garage/thumbnail-worker/worker.py" || fail "Garage thumbnail key convention lost"
grep -q 'sha256:74af7305a02662f43c6c6aa595d57e5cf39d9e3d8b5dffda34cc84e584eb67ef' "$ROOT/hosts/freesia/services/dashboard/release.conf" || fail "Dashboard digest lost"
grep -q 'v1.18.1' "$ROOT/hosts/gardenia/services/twenty/.env.template" || fail "Twenty release pin lost"
grep -q '^pre_backup: /opt/daisy-apps/twenty/prepare-backup-source.sh$' "$ROOT/hosts/gardenia/services/twenty/backup/config.yaml" || fail "Twenty pre-backup contract lost"

fake="$(mktemp -d)"; trap 'rm -rf "$fake"' EXIT
mkdir -p "$fake/bin"
for command in ssh scp tailscale sops; do
  cat > "$fake/bin/$command" <<'EOF'
#!/usr/bin/env bash
echo "unexpected remote/secret command during dry-run: $0 $*" >&2
exit 91
EOF
  chmod +x "$fake/bin/$command"
done
for host in lotus freesia gardenia; do
  PATH="$fake/bin:$PATH" "$ROOT/hosts/$host/scripts/provision.sh" dry-run >/dev/null
  PATH="$fake/bin:$PATH" "$ROOT/hosts/$host/scripts/apply.sh" dry-run >/dev/null
done
if PATH="$fake/bin:$PATH" "$ROOT/hosts/gardenia/scripts/apply.sh" apply >/dev/null 2>&1; then
  fail "Gardenia apply unexpectedly bypassed paused policy"
fi
PATH="$fake/bin:$PATH" "$ROOT/hosts/daisy/scripts/garage-bootstrap.sh" dry-run >/dev/null
PATH="$fake/bin:$PATH" "$ROOT/hosts/daisy/scripts/garage-render-secrets.sh" dry-run >/dev/null
"$ROOT/hosts/daisy/scripts/app-check.sh" dashboard >/dev/null
"$ROOT/hosts/daisy/scripts/app-check.sh" twenty >/dev/null

printf 'Daisy stateful promotion tests: ownership, runtime exceptions, paused policy, backups and offline plans passed\n'
