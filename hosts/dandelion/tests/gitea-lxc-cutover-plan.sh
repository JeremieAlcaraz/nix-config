#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
CONTRACT="$ROOT/hosts/dandelion/migration/cutover-contract.json"
INVENTORY="$ROOT/hosts/dandelion/inventory.yaml"
SERVICES="$ROOT/ops/tailscale/services.json"
PLAN="$ROOT/docs/plans/GITEA-LXC-IDENTITY-CUTOVER.md"

jq -e '
  .api_version == "infra.jeremiealcaraz.com/gitea-cutover/v1"
  and .issue == 620
  and .scope == "repository-only-plan"
  and .canonical_identity.name == "dandelion"
  and .source.kind == "proxmox-qemu"
  and .source.hypervisor == "muscari"
  and .source.vmid == 105
  and .target.kind == "proxmox-lxc"
  and .target.hypervisor == "daisy"
  and .target.ctid == 134
  and .target.staging_name == "dandelion-stage"
  and .target.final_name == "dandelion"
  and .target.cores == 2
  and .target.memory_mb == 3072
  and .target.swap_mb == 1024
  and .target.disk_gb == 64
  and .target.unprivileged == true
  and .target.nested_container_runtime == false
  and .final_snapshot.preflight_before_write_freeze == true
  and .final_snapshot.failure_action == "restart_source_gitea_and_abort"
  and .final_snapshot.success_action == "keep_source_gitea_stopped"
  and .final_snapshot.current_daily_service_is_not_sufficient_unchanged == true
  and .identity_transfer.source_network_inactive_before_target_canonical_start == true
  and .identity_transfer.preserve_system_ssh_host_keys == true
  and .identity_transfer.preserve_tailscale_node_identity == true
  and .identity_transfer.service_publication_flow == "just ts-service-add gitea dandelion 3000"
  and (.hard_invariants | index("source_and_target_never_announce_canonical_identity_concurrently"))
  and (.hard_invariants | index("final_snapshot_is_created_after_write_freeze"))
  and (.hard_invariants | index("no_writes_resume_on_source_after_final_snapshot"))
  and (.rollback.before_reopening_writes | length > 0)
  and (.rollback.after_reopening_writes | index("create_new_coherent_restic_snapshot_from_target"))
  and (.out_of_scope | index("change_active_host_inventory_kind"))
' "$CONTRACT" >/dev/null

# #620 is planning only: the active source of truth must still describe VM 105.
jq -e '
  .kind == "proxmox-qemu"
  and .metadata.name == "dandelion"
  and .spec.placement.hypervisor == "muscari"
  and .spec.placement.vmid == 105
  and .spec.identity.hostname == "dandelion"
  and .spec.identity.tailscale_name == "dandelion"
' "$INVENTORY" >/dev/null

# The declarative service binding stays canonical; only the serving machine changes.
jq -e '
  [.services[] | select(.name == "gitea" and .host == "dandelion" and .port == 3000)] | length == 1
' "$SERVICES" >/dev/null

for required in \
  'gitea-cutover-final' \
  'aucune écriture ne reprend sur la VM après ce snapshot' \
  'current daily service' \
  'just ts-service-add gitea dandelion 3000' \
  'Après réouverture des écritures' \
  'dandelion-rollback-vm'; do
  case "$required" in
    'current daily service')
      grep -Fq 'service quotidien actuel' "$PLAN"
      ;;
    *)
      grep -Fq "$required" "$PLAN"
      ;;
  esac
done

# No active second canonical host may be introduced by this planning story.
[[ ! -e "$ROOT/hosts/dandelion-stage/inventory.yaml" ]]

printf 'Gitea LXC cutover contract: identity, final snapshot, rollback and repository-only invariants passed\n'
