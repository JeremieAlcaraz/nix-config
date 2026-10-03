#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
INDEX="$ROOT/scripts/inventory/derive-daisy-guest-index.py"
RESOLVER="$ROOT/hosts/daisy/scripts/resolve-app-dir.sh"
fail() { echo "Daisy guest index test failed: $*" >&2; exit 1; }

[[ "$(yq -r '.api_version' "$ROOT/hosts/daisy/inventory.yaml")" == infra.jeremiealcaraz.com/v1 ]] || fail "Daisy is not v1"
[[ "$(yq -r '.kind' "$ROOT/hosts/daisy/inventory.yaml")" == proxmox-node ]] || fail "Daisy is not a Proxmox node"
[[ "$(yq -r '.spec.workloads // [] | length' "$ROOT/hosts/daisy/inventory.yaml")" == 0 ]] || fail "Daisy owns workloads"

index="$($INDEX --root "$ROOT" --format tsv)"
[[ "$(wc -l <<<"$index" | tr -d ' ')" == 22 ]] || fail "expected 22 Daisy workloads"
expected=$(cat <<'EOF'
android-builder lavender
brand peony
cal-worker primrose
content bluebell
dashboard freesia
documents lily
garage lotus
gitea dandelion
gitea-large-runner tulip
imagia dahlia
inspiration zinnia
memos violet
mimibook buttercup
mimifit anemone
mimihome heather
mimijob jonquil
mimimacro petunia
mimirelation jasmine
oss cosmos
pi-telegram-channel anemone
tailscale-service-host anemone
twenty gardenia
EOF
)
actual="$(awk -F '\t' '{print $1, $2}' <<<"$index")"
[[ "$actual" == "$expected" ]] || { diff -u <(printf '%s\n' "$expected") <(printf '%s\n' "$actual") >&2 || true; fail "canonical mapping mismatch"; }

backups="$($INDEX --root "$ROOT" --format backup-tsv)"
[[ "$(wc -l <<<"$backups" | tr -d ' ')" == 17 ]] || fail "expected 17 backup records"
cmp -s <(printf '%s\n' "$backups") "$ROOT/hosts/daisy/generated/backup-inventory.tsv" || fail "committed backup inventory is stale"
grep -q '^twenty|126|gardenia|.*|paused$' <<<"$backups" || fail "Gardenia backup is not paused"
active="$($INDEX --root "$ROOT" --format active-backup-targets)"
[[ "$(wc -l <<<"$active" | tr -d ' ')" == 16 ]] || fail "expected 16 active backup targets"
! grep -q '^gardenia:' <<<"$active" || fail "Gardenia leaked into active backup targets"

fake="$(mktemp -d)"; fixture="$(mktemp -d)"; invalid="$(mktemp -d)"; backup_fixture="$(mktemp -d)"
trap 'rm -rf "$fake" "$fixture" "$invalid" "$backup_fixture"' EXIT
mkdir -p "$fake/bin"
for command in ssh scp rsync tailscale sops; do
  cat >"$fake/bin/$command" <<'EOF'
#!/usr/bin/env bash
echo "unexpected command: $0 $*" >&2
exit 91
EOF
  chmod +x "$fake/bin/$command"
done

for command in \
  "$ROOT/hosts/daisy/scripts/app-apply.sh memos zinnia dry-run" \
  "$ROOT/hosts/daisy/scripts/app-check.sh memos zinnia" \
  "$ROOT/hosts/daisy/scripts/app-logs.sh memos zinnia" \
  "$ROOT/hosts/daisy/scripts/app-restic-status.sh memos zinnia" \
  "$ROOT/hosts/daisy/scripts/app-restic-install.sh memos zinnia /data rclone:gdrive_capsule:memos '*-*-* 02:00:00' dry-run" \
  "$ROOT/hosts/daisy/scripts/cal-worker-render-secrets.sh violet false dry-run"; do
  if PATH="$fake/bin:$PATH" bash -c "$command" >/dev/null 2>&1; then
    fail "wrong app/host pair unexpectedly succeeded: $command"
  fi
done
PATH="$fake/bin:$PATH" "$ROOT/hosts/daisy/scripts/app-apply.sh" memos violet dry-run >/dev/null
PATH="$fake/bin:$PATH" "$ROOT/hosts/daisy/scripts/app-new.sh" demo-app 8123 >/dev/null
[[ ! -e "$ROOT/hosts/daisy/apps/demo-app" ]] || fail "legacy app-new recreated a nested declaration"
PATH="$fake/bin:$PATH" "$ROOT/hosts/daisy/scripts/app-new.sh" demo-app 8123 demo-flower 999 dry-run >/dev/null
[[ ! -e "$ROOT/hosts/demo-flower" ]] || fail "app-new dry-run wrote a host scaffold"
PATH="$fake/bin:$PATH" "$ROOT/hosts/daisy/scripts/restic-rclone-rollout.sh" all dry-run >/dev/null
PATH="$fake/bin:$PATH" "$ROOT/hosts/daisy/scripts/install-backup-status-metrics.sh" dry-run >/dev/null

make_inventory() {
  local root="$1" host="$2" hypervisor="$3" workload="$4" source="$5" ctid="$6"
  mkdir -p "$root/hosts/$host/${source}"
  cat >"$root/hosts/$host/inventory.yaml" <<EOF
api_version: infra.jeremiealcaraz.com/v1
kind: proxmox-lxc
metadata: {name: $host, lifecycle: active}
spec:
  placement: {hypervisor: $hypervisor, ctid: $ctid}
  lxc: {expected_state: running}
  workloads:
    - {name: $workload, source: $source}
EOF
}
make_inventory "$fixture" alpha daisy duplicate services/one 201
make_inventory "$fixture" beta daisy duplicate services/two 202
make_inventory "$fixture" gamma crocus foreign services/foreign 203
if INFRA_ROOT="$fixture" DAISY_GUEST_INDEX_HELPER="$INDEX" "$RESOLVER" duplicate >"$fake/ambiguous.out" 2>&1; then
  fail "ambiguous workload unexpectedly resolved"
fi
grep -q 'candidate owners: alpha beta' "$fake/ambiguous.out" || fail "ambiguous candidates were not reported"
if INFRA_ROOT="$fixture" DAISY_GUEST_INDEX_HELPER="$INDEX" "$RESOLVER" foreign >/dev/null 2>&1; then
  fail "non-Daisy workload unexpectedly resolved"
fi

make_inventory "$invalid" broken daisy demo ../escape 204
if "$INDEX" --root "$invalid" --format tsv >/dev/null 2>&1; then
  fail "traversing workload source unexpectedly indexed"
fi

mkdir -p "$backup_fixture/hosts/multi/services/app/backup" "$backup_fixture/hosts/multi/services/worker"
cat >"$backup_fixture/hosts/multi/inventory.yaml" <<'EOF'
api_version: infra.jeremiealcaraz.com/v1
kind: proxmox-lxc
metadata: {name: multi, lifecycle: active}
spec:
  placement: {hypervisor: daisy, ctid: 205}
  lxc: {expected_state: running}
  workloads:
    - {name: app, source: services/app}
    - {name: worker, source: services/worker}
  backup:
    required: true
    configured: true
    configuration: services/app/backup/config.yaml
EOF
cat >"$backup_fixture/hosts/multi/services/app/backup/config.yaml" <<'EOF'
repository: rclone:test:app
source: /var/lib/app
EOF
multi_backup="$($INDEX --root "$backup_fixture" --format backup-tsv)"
[[ "$multi_backup" == app\|205\|multi\|app-restic-backup.timer\|app-restic-backup.service\|rclone:test:app\|active ]] || fail "multi-workload backup owner was not derived from its configuration path"

printf 'Daisy guest index tests: v1 node, 22 workloads, backups, multi-workload ownership, aliases, ambiguity and fail-closed isolation passed\n'
