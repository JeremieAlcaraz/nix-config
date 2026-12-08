set shell := ["bash", "-lc"]

# Promote playground → main : commit (si changes), push, merge, hm-prod
promote:
    git add --all
    git diff-index --quiet HEAD -- || git commit -m "chore: promote playground → main"
    git push -u origin playground
    git -C ~/code/infra/main fetch origin
    git -C ~/code/infra/main merge playground --no-edit
    git -C ~/code/infra/main push origin main
    cd ~/code/infra/main && home-manager switch -b backup --flake .#jeremiealcaraz

restore-n8n:
	sudo nix-shell -p sops rclone fzf jq yq-go --run ./scripts/restore-n8n.sh

restore-gitea:
	sudo nix-shell -p sops rclone fzf jq yq-go --run ./scripts/restore-gitea.sh

update-host-tsv:
	./scripts/update-install-hosts.py --tailscale

check-hm-scope:
	./scripts/check-hm-scope.sh

inventory-schema-check:
	./scripts/inventory/check-schema-v1.sh

inventory-validate *args='':
	python3 ./scripts/inventory/validate-host-inventory.py {{args}}

inventory-validator-test:
	python3 ./tests/inventory/test-validator.py

host-skeleton-check:
	python3 ./scripts/inventory/check-host-skeleton.py

host-skeleton-test:
	python3 ./tests/inventory/test-host-skeleton.py

fleet-index-generate:
	python3 ./scripts/inventory/generate-fleet-index.py

fleet-index-check:
	python3 ./scripts/inventory/generate-fleet-index.py --check

fleet-reconcile output_dir='':
	if [ -n "{{output_dir}}" ]; then python3 ./scripts/inventory/reconcile-fleet.py --live --output-dir {{output_dir}}; else python3 ./scripts/inventory/reconcile-fleet.py --live; fi

fleet-reconciliation-test:
	python3 ./tests/inventory/test-fleet-index-reconciliation.py

inventory-notion-check:
	python3 ./scripts/inventory/reconcile-notion-machines.py check

inventory-notion-sync mode='plan' confirm='' host='':
	python3 ./scripts/inventory/reconcile-notion-machines.py {{mode}} $([ -n "{{confirm}}" ] && printf '%s' '--confirm {{confirm}}') $([ -n "{{host}}" ] && printf '%s' '--host {{host}}')

inventory-notion-test:
	python3 ./tests/inventory/test-notion-machines-reconciliation.py

obsolete-paths-check:
	python3 ./scripts/inventory/check-obsolete-paths.py

repository-architecture-check:
	python3 ./tests/repository/test-architecture.py

# Historical default: complete sequential offline coverage.
inventory-guardrails:
	./scripts/inventory/run-guardrails.sh --profile full

inventory-guardrails-quick:
	./scripts/inventory/run-guardrails.sh --profile quick

inventory-guardrails-host host:
	./scripts/inventory/run-guardrails.sh --profile host --host {{host}}

inventory-guardrails-full:
	./scripts/inventory/run-guardrails.sh --profile full

inventory-guardrails-test:
	./tests/inventory/test-inventory-guardrails.sh
	./tests/inventory/test-guardrail-profiles.sh

mimosa-content-release-test:
	python3 ./hosts/mimosa/services/j12zdotcom/content-release-control.test.py -v

fleet-certification-plan host='':
	if [ -n "{{host}}" ]; then python3 ./scripts/inventory/plan-fleet-certification.py --host {{host}}; else python3 ./scripts/inventory/plan-fleet-certification.py; fi

fleet-certification-matrix-generate:
	python3 ./scripts/inventory/plan-fleet-certification.py --write-matrix

fleet-certification-matrix-check:
	python3 ./scripts/inventory/plan-fleet-certification.py --check-matrix

fleet-certification-run host mode='dry-run' confirmation='':
	./scripts/inventory/run-host-certification.sh {{host}} {{mode}} {{confirmation}}

fleet-certification-cleanup-check host observed_file='':
	python3 ./scripts/inventory/verify-test-cleanup.py --host {{host}} $([ -n "{{observed_file}}" ] && printf '%s' '--observed-file {{observed_file}}')

fleet-certification-test:
	python3 ./tests/inventory/test-fleet-certification-harness.py
	./tests/inventory/test-edelweiss-certification-adapter.sh
	./tests/inventory/test-verbena-certification-adapter.sh
	./tests/inventory/test-seedling-certification-adapter.sh
	python3 ./tests/inventory/test-ts-device-find.py
	python3 ./tests/inventory/test-ts-device-delete.py
	./tests/inventory/test-anemone-certification-adapter.sh
	./tests/inventory/test-aster-certification-adapter.sh
	python3 ./tests/inventory/test-ts-authkey-create.py
	python3 ./tests/inventory/test-ts-authkey-revoke.py
	./tests/inventory/test-azalea-certification-adapter.sh
	python3 ./tests/inventory/test-bellflower-restore-validator.py
	./tests/inventory/test-bellflower-certification-adapter.sh
	python3 ./tests/inventory/test-calendula-restore-validator.py
	./tests/inventory/test-calendula-certification-adapter.sh
	./tests/inventory/test-camellia-reconstruction-contract.sh
	python3 ./tests/inventory/test-carnation-restore-validator.py
	./tests/inventory/test-carnation-certification-adapter.sh
	python3 ./tests/inventory/test-clover-restore-validator.py
	./tests/inventory/test-clover-certification-adapter.sh
	python3 ./tests/inventory/test-cosmos-restore-validator.py
	./tests/inventory/test-cosmos-certification-adapter.sh
	python3 ./tests/inventory/test-dahlia-restore-validator.py
	./tests/inventory/test-dahlia-certification-adapter.sh
	./tests/inventory/test-dandelion-restore-validator.sh
	./tests/inventory/test-dandelion-certification-adapter.sh
	python3 ./tests/inventory/test-freesia-restore-validator.py
	./tests/inventory/test-freesia-certification-adapter.sh

remaining-fleet-inventory-test:
	./tests/inventory/test-remaining-fleet-normalization.sh

lxc-host-scaffold host workload ctid hypervisor port mode='dry-run' service='template' environment='production' runtime='process-compose' cores='1' memory_mb='1024' swap_mb='512' disk_gb='16' onboot='true' protection='false' os_template='local:vztmpl/debian-12-standard_12.12-1_amd64.tar.zst' code_source='remote':
	./ops/proxmox/lxc-app-host/scaffold.sh --host {{host}} --workload {{workload}} --ctid {{ctid}} --hypervisor {{hypervisor}} --port {{port}} --mode {{mode}} --service {{service}} --environment {{environment}} --runtime {{runtime}} --code-source {{code_source}} --cores {{cores}} --memory-mb {{memory_mb}} --swap-mb {{swap_mb}} --disk-gb {{disk_gb}} --onboot {{onboot}} --protection {{protection}} --os-template {{os_template}}

lxc-host-new host workload port ctid='' hypervisor='daisy' environment='production' runtime='native-systemd' cores='1' memory_mb='1024' swap_mb='512' disk_gb='16' mode='live' code_source='remote':
	if [ "{{mode}}" = "live" ]; then ./ops/proxmox/lxc-app-host/plan-new-host.py --host {{host}} --workload {{workload}} --port {{port}} $([ -n "{{ctid}}" ] && printf '%s' '--ctid {{ctid}}') --hypervisor {{hypervisor}} --environment {{environment}} --runtime {{runtime}} --code-source {{code_source}} --cores {{cores}} --memory-mb {{memory_mb}} --swap-mb {{swap_mb}} --disk-gb {{disk_gb}} --live; else echo 'mode must be live; use the planner directly with fixture files for offline tests' >&2; exit 2; fi

# Planifier un host avec un modèle explicite ; aucune mutation runtime.
lxc-host-new-model host workload port code_source:
	./ops/proxmox/lxc-app-host/plan-new-host.py --host {{host}} --workload {{workload}} --port {{port}} --code-source {{code_source}} --live

lxc-host-migrate-daisy-app host app mode='dry-run':
	./ops/proxmox/lxc-app-host/migrate-daisy-app.sh --host {{host}} --app {{app}} --mode {{mode}}

lxc-host-layout-check host level='local':
	if [ "{{level}}" = "full" ]; then ./ops/proxmox/lxc-app-host/check-layout.sh --host {{host}} --full; else ./ops/proxmox/lxc-app-host/check-layout.sh --host {{host}}; fi

lxc-host-tooling-test:
	./tests/inventory/test-lxc-host-tooling.sh

lxc-host-creation-test:
	python3 ./tests/inventory/test-lxc-host-creation-workflow.py

lxc-lifecycle-flags host mode='dry-run' confirm='' evidence='':
	./ops/proxmox/lxc-app-host/lifecycle-flags.py --host {{host}} {{mode}} $([ -n "{{confirm}}" ] && printf '%s' '--confirm {{confirm}}') $([ -n "{{evidence}}" ] && printf '%s' '--evidence {{evidence}}')

lxc-lifecycle-flags-test:
	python3 ./tests/inventory/test-lxc-lifecycle-flags.py

# Existing LXC/QEMU guests: onboot only, never power actions or protection changes.
guest-onboot host mode='dry-run' confirm='':
	python3 ./ops/proxmox/guest-onboot.py {{host}} {{mode}} $([ -n "{{confirm}}" ] && printf '%s' '--confirm {{confirm}}')

guest-onboot-test:
	python3 ./tests/inventory/test-guest-onboot.py

qemu-host-scaffold host vmid hypervisor mode='dry-run' storage='local-lvm':
	./ops/proxmox/qemu-host/scaffold.sh --host {{host}} --vmid {{vmid}} --hypervisor {{hypervisor}} --mode {{mode}} --storage {{storage}}

qemu-identity host mode='dry-run' confirm='' evidence='':
	./ops/proxmox/qemu-host/reconcile-identity.py --host {{host}} {{mode}} $([ -n "{{confirm}}" ] && printf '%s' '--confirm {{confirm}}') $([ -n "{{evidence}}" ] && printf '%s' '--evidence {{evidence}}')

qemu-identity-test:
	python3 ./tests/inventory/test-qemu-host-identity.py

snowdrop-apply-guest confirm='':
	./ops/proxmox/qemu-host/reconcile-identity.py --host snowdrop apply-guest --confirm {{confirm}}

snowdrop-verify-boot confirm='':
	./ops/proxmox/qemu-host/reconcile-identity.py --host snowdrop verify-boot --confirm {{confirm}}

nixos-template-normalize host mode='dry-run' confirm='':
	if [ -n "{{confirm}}" ]; then ./ops/proxmox/nixos-template-pair/normalize.sh --host {{host}} {{mode}} --confirm {{confirm}}; else ./ops/proxmox/nixos-template-pair/normalize.sh --host {{host}} {{mode}}; fi

nixos-template-pair-check:
	./ops/proxmox/nixos-template-pair/check.py
	./ops/proxmox/nixos-template-pair/check-guest-identity.sh --host edelweiss
	./ops/proxmox/nixos-template-pair/check-guest-identity.sh --host verbena

nixos-template-pair-test:
	./tests/inventory/test-nixos-template-pair.sh

secret-guardrails-check:
	python3 ./scripts/inventory/validate-host-inventory.py
	python3 ./scripts/secrets/check-secret-guardrails.py

secret-layout-test:
	./tests/inventory/test-secret-layout.sh

# Audit read-only de la norme secrets (~/c et hosts) : ✅/⚠️, aucune valeur affichée (infra#936).
audit-secrets *args:
	python3 ./scripts/secrets/audit-secrets.py {{args}}

audit-secrets-test:
	./tests/secrets/test-audit-secrets.sh

secret-atomic-write-test:
	./tests/secrets/test-atomic-secret-write.sh

anemone-tailscale-service-host-test:
	./tests/inventory/test-anemone-tailscale-service-host.sh

anemone-pi-telegram-runtime-test:
	./tests/inventory/test-anemone-pi-telegram-runtime.sh

anemone-inventory-test:
	./tests/inventory/test-anemone-promotion.sh
	./tests/inventory/test-anemone-oom-guardrails.sh
	./tests/inventory/test-anemone-tailscale-dns.sh
	./tests/inventory/test-anemone-tailscale-service-host.sh
	./tests/inventory/test-anemone-pi-telegram-runtime.sh
	./tests/inventory/test-anemone-mimifit-pi-web.sh
	./tests/inventory/test-anemone-mimifit-web.sh

daisy-simple-hosts-test:
	./tests/inventory/test-daisy-simple-host-promotion.sh

daisy-stateful-hosts-test:
	./tests/inventory/test-daisy-stateful-host-promotion.sh

daisy-guest-index-test:
	./tests/inventory/test-daisy-guest-index.sh

lxc-host-reconstruction-test:
	./tests/inventory/test-lxc-host-reconstruction.sh

jonquil-host-test:
	./tests/inventory/test-jonquil-host.sh

petunia-host-test:
	./tests/inventory/test-petunia-mimimacro-host.sh

host-provision host mode='dry-run':
	./hosts/{{host}}/scripts/provision.sh {{mode}}

host-apply host mode='dry-run':
	./hosts/{{host}}/scripts/apply.sh {{mode}}

host-check host:
	./hosts/{{host}}/scripts/check.sh

azalea-content-restore-smoke mode='dry-run' confirm='':
	./hosts/azalea/scripts/restic-restore-smoke.sh {{mode}} {{confirm}}

live-mirror profile action:
	./ops/mutagen/live-mirror/live-mirror.sh {{profile}} {{action}}

live-mirror-apply profile mode='dry-run':
	./ops/mutagen/live-mirror/apply.sh {{profile}} {{mode}}

live-mirror-launchd profile mode='dry-run':
	./ops/mutagen/live-mirror/launchd.sh {{profile}} {{mode}}

live-mirror-validate profile:
	./ops/mutagen/live-mirror/profile.py validate {{profile}} --repo-root "$PWD"

live-mirror-test:
	./tests/inventory/test-live-mirror.sh

content-sync-apply mode='dry-run':
	./ops/mutagen/live-mirror/apply.sh hosts/marigold/services/content-sync/mimicontent-live-mirror.json {{mode}}

content-sync-start:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/content-sync/mimicontent-live-mirror.json start

content-sync-status:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/content-sync/mimicontent-live-mirror.json status

content-sync-monitor:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/content-sync/mimicontent-live-mirror.json monitor

content-sync-flush:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/content-sync/mimicontent-live-mirror.json flush

content-sync-pause:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/content-sync/mimicontent-live-mirror.json pause

content-sync-resume:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/content-sync/mimicontent-live-mirror.json resume

content-sync-smoke:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/content-sync/mimicontent-live-mirror.json smoke

content-sync-check:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/content-sync/mimicontent-live-mirror.json check

content-sync-stop:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/content-sync/mimicontent-live-mirror.json stop

content-sync-launchd-check:
	./ops/mutagen/live-mirror/launchd.sh hosts/marigold/services/content-sync/mimicontent-live-mirror.json check

content-sync-test:
	./tests/inventory/test-content-sync.sh

# Mutates Mutagen/LaunchAgent state only with the exact confirmation token.
content-sync-migrate mode='dry-run' confirm='':
	./hosts/marigold/services/content-sync/migrate.sh {{mode}} "{{confirm}}"

# Offline-only validation for the archived pre-#800 Content declarations.
# No normal recipe may start, resume, reset or terminate historical writers.
content-legacy-contract-test:
	./tests/inventory/test-content-legacy-layout.sh

mimirelation-sync-validate:
	./ops/mutagen/live-mirror/profile.py validate hosts/marigold/services/mimirelation-sync/live-mirror.json --repo-root "$PWD"

mimirelation-sync-apply mode='dry-run':
	./ops/mutagen/live-mirror/apply.sh hosts/marigold/services/mimirelation-sync/live-mirror.json {{mode}}

mimirelation-sync-start:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimirelation-sync/live-mirror.json start

mimirelation-sync-status:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimirelation-sync/live-mirror.json status

mimirelation-sync-monitor:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimirelation-sync/live-mirror.json monitor

mimirelation-sync-flush:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimirelation-sync/live-mirror.json flush

mimirelation-sync-pause:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimirelation-sync/live-mirror.json pause

mimirelation-sync-resume:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimirelation-sync/live-mirror.json resume

mimirelation-sync-smoke:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimirelation-sync/live-mirror.json smoke

mimirelation-sync-check:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimirelation-sync/live-mirror.json check

mimirelation-sync-stop:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimirelation-sync/live-mirror.json stop

mimirelation-sync-launchd-check:
	./ops/mutagen/live-mirror/launchd.sh hosts/marigold/services/mimirelation-sync/live-mirror.json check

mimirelation-sync-test:
	./tests/inventory/test-mimirelation-sync.sh

mimirelation-runtime-apply mode='dry-run':
	./hosts/jasmine/services/mimirelation/deploy-live.sh {{mode}}

mimirelation-runtime-smoke:
	./hosts/jasmine/services/mimirelation/smoke.sh

mimirelation-mimiremind-smoke:
	./hosts/jasmine/services/mimirelation/mimiremind-e2e.sh

mimirelation-publication-smoke:
	./hosts/jasmine/services/mimirelation/publication-smoke.sh

mimirelation-data-migrate archive:
	./hosts/jasmine/scripts/migrate-data.sh {{archive}}

jasmine-backup-setup mode='dry-run' confirmation='':
	./hosts/jasmine/scripts/setup-backup.sh {{mode}} {{confirmation}}

jasmine-backup-now confirmation='':
	@test "{{confirmation}}" = jasmine
	tailscale ssh root@jasmine 'systemctl start mimirelation-restic-backup.service'

jasmine-restore-smoke mode='dry-run' confirmation='':
	./hosts/jasmine/scripts/restore-smoke.sh {{mode}} {{confirmation}}

mimibook-live-prepare mode='dry-run':
	./hosts/buttercup/scripts/prepare-live.sh {{mode}}

mimibook-node-upgrade mode='dry-run':
	bash ./hosts/buttercup/services/mimibook/upgrade-node.sh {{mode}}

mimibook-runtime-smoke:
	./hosts/buttercup/scripts/smoke.sh

mimibook-clover mode='dry-run' confirmation='':
	./hosts/buttercup/scripts/configure-mimibook-clover.sh {{mode}} {{confirmation}}

mimibook-cache-repair mode='dry-run':
	bash ./hosts/buttercup/services/mimibook/repair-cache.sh {{mode}}

mimibook-runtime-test:
	./tests/inventory/test-mimibook-live.sh

mimibook-workspace-plan:
	./hosts/buttercup/services/mimibook/workspaces/deploy-controller.sh dry-run

mimibook-workspace-test:
	./tests/inventory/test-mimibook-workspaces.sh

mimibook-workspace-apply confirmation='':
	./hosts/buttercup/services/mimibook/workspaces/deploy-controller.sh apply {{confirmation}}

mimibook-workspace-check:
	./hosts/buttercup/scripts/check-workspaces.sh

mimibook-workspace-credential confirmation='':
	./hosts/buttercup/services/mimibook/workspaces/install-gitea-credential.sh {{confirmation}}

mimibook-workspace-canary confirmation='':
	./hosts/buttercup/services/mimibook/workspaces/run-live-canary.sh {{confirmation}}

buttercup-backup-setup mode='dry-run' confirmation='':
	./hosts/buttercup/scripts/setup-backup.sh {{mode}} {{confirmation}}

buttercup-restore-smoke mode='dry-run' confirmation='':
	./hosts/buttercup/scripts/restore-smoke.sh {{mode}} {{confirmation}}

buttercup-backup-now confirmation='':
	@test "{{confirmation}}" = buttercup || { echo 'exact confirmation required: just buttercup-backup-now buttercup' >&2; exit 2; }
	tailscale ssh root@buttercup 'systemctl start mimibook-restic-backup.service'

mimibook-sync-validate:
	./ops/mutagen/live-mirror/profile.py validate hosts/marigold/services/mimibook-sync/live-mirror.json --repo-root "$PWD"

mimibook-sync-apply mode='dry-run':
	./ops/mutagen/live-mirror/apply.sh hosts/marigold/services/mimibook-sync/live-mirror.json {{mode}}

mimibook-sync-start:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimibook-sync/live-mirror.json start

mimibook-sync-status:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimibook-sync/live-mirror.json status

mimibook-sync-monitor:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimibook-sync/live-mirror.json monitor

mimibook-sync-flush:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimibook-sync/live-mirror.json flush

mimibook-sync-pause:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimibook-sync/live-mirror.json pause

mimibook-sync-resume:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimibook-sync/live-mirror.json resume

mimibook-sync-smoke:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimibook-sync/live-mirror.json smoke

mimibook-sync-check:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimibook-sync/live-mirror.json check

mimibook-sync-stop:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimibook-sync/live-mirror.json stop

mimibook-sync-launchd-check:
	./ops/mutagen/live-mirror/launchd.sh hosts/marigold/services/mimibook-sync/live-mirror.json check

mimibook-sync-test:
	./tests/inventory/test-mimibook-sync.sh

mimihome-live-prepare mode='dry-run':
	./hosts/heather/scripts/prepare-live.sh {{mode}}

mimihome-sync-validate:
	./ops/mutagen/live-mirror/profile.py validate hosts/marigold/services/mimihome-sync/live-mirror.json --repo-root "$PWD"

mimihome-sync-apply mode='dry-run':
	./ops/mutagen/live-mirror/apply.sh hosts/marigold/services/mimihome-sync/live-mirror.json {{mode}}

mimihome-sync-start:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimihome-sync/live-mirror.json start

mimihome-sync-status:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimihome-sync/live-mirror.json status

mimihome-sync-monitor:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimihome-sync/live-mirror.json monitor

mimihome-sync-flush:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimihome-sync/live-mirror.json flush

mimihome-sync-pause:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimihome-sync/live-mirror.json pause

mimihome-sync-resume:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimihome-sync/live-mirror.json resume

mimihome-sync-smoke:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimihome-sync/live-mirror.json smoke

mimihome-sync-check:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimihome-sync/live-mirror.json check

mimihome-sync-stop:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimihome-sync/live-mirror.json stop

mimihome-sync-launchd-check:
	./ops/mutagen/live-mirror/launchd.sh hosts/marigold/services/mimihome-sync/live-mirror.json check

mimihome-sync-test:
	./tests/inventory/test-mimihome-sync.sh

mimijob-live-prepare mode='dry-run':
	./hosts/jonquil/scripts/prepare-live.sh {{mode}}

mimijob-sync-validate:
	./ops/mutagen/live-mirror/profile.py validate hosts/marigold/services/mimijob-sync/live-mirror.json --repo-root "$PWD"

mimijob-sync-apply mode='dry-run':
	./ops/mutagen/live-mirror/apply.sh hosts/marigold/services/mimijob-sync/live-mirror.json {{mode}}

mimijob-sync-start:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimijob-sync/live-mirror.json start

mimijob-sync-status:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimijob-sync/live-mirror.json status

mimijob-sync-monitor:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimijob-sync/live-mirror.json monitor

mimijob-sync-flush:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimijob-sync/live-mirror.json flush

mimijob-sync-pause:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimijob-sync/live-mirror.json pause

mimijob-sync-resume:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimijob-sync/live-mirror.json resume

mimijob-sync-smoke:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimijob-sync/live-mirror.json smoke

mimijob-sync-check:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimijob-sync/live-mirror.json check

mimijob-sync-stop:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/mimijob-sync/live-mirror.json stop

mimijob-sync-launchd-check:
	./ops/mutagen/live-mirror/launchd.sh hosts/marigold/services/mimijob-sync/live-mirror.json check

mimijob-sync-test:
	./tests/inventory/test-mimijob-sync.sh

mimijob-clover-credential mode='dry-run' confirmation='':
	./hosts/jonquil/services/mimijob/install-clover-credential.sh {{mode}} {{confirmation}}

mimijob-auto-session-credentials mode='dry-run' confirmation='':
	./hosts/jonquil/services/mimijob/install-auto-session-credentials.sh {{mode}} {{confirmation}}

mimijob-runtime-apply mode='dry-run':
	./hosts/jonquil/services/mimijob/deploy-live.sh {{mode}}

mimijob-runtime-check:
	tailscale ssh root@jonquil 'test -x /opt/infra/mimijob/check-runtime.sh && /opt/infra/mimijob/check-runtime.sh'

mimijob-runtime-smoke:
	./hosts/jonquil/services/mimijob/smoke.sh

mimijob-runtime-test:
	./tests/inventory/test-mimijob-live.sh

mimijob-publication-apply mode='dry-run' confirmation='':
	./hosts/jonquil/services/mimijob/publish-private.sh {{mode}} {{confirmation}}

mimijob-publication-check:
	./hosts/jonquil/services/mimijob/check-publication.sh

mimijob-publication-test:
	./tests/inventory/test-mimijob-publication.sh

mimijob-data-plan snapshot='':
	@if [ -n '{{snapshot}}' ]; then ./hosts/jonquil/services/mimijob/import-initial-data.sh dry-run '' '{{snapshot}}'; else ./hosts/jonquil/services/mimijob/import-initial-data.sh dry-run; fi

mimijob-data-apply confirmation snapshot='':
	@if [ -n '{{snapshot}}' ]; then ./hosts/jonquil/services/mimijob/import-initial-data.sh apply '{{confirmation}}' '{{snapshot}}'; else ./hosts/jonquil/services/mimijob/import-initial-data.sh apply '{{confirmation}}'; fi

mimijob-data-check:
	tailscale ssh root@jonquil 'test -x /opt/infra/mimijob/check-initial-data.sh && /opt/infra/mimijob/check-initial-data.sh'

mimijob-data-test:
	./tests/inventory/test-mimijob-data-migration.sh

mimijob-backup-setup mode='dry-run' confirmation='':
	./hosts/jonquil/scripts/setup-mimijob-backup.sh {{mode}} {{confirmation}}

mimijob-backup-now confirmation:
	./hosts/jonquil/services/mimijob/backup/backup-now.sh {{confirmation}}

mimijob-restore-smoke mode='dry-run' confirmation='':
	./hosts/jonquil/services/mimijob/backup/restore-smoke.sh {{mode}} {{confirmation}}

mimijob-backup-timer-activate confirmation:
	./hosts/jonquil/services/mimijob/backup/activate-timer.sh {{confirmation}}

mimijob-backup-check require_timer_active='1':
	MIMIJOB_REQUIRE_TIMER_ACTIVE={{require_timer_active}} ./hosts/jonquil/services/mimijob/backup/check.sh

mimijob-backup-test:
	./tests/inventory/test-mimijob-backup.sh

mimimacro-runtime-check:
	just host-check petunia

mimimacro-publication-check:
	./hosts/petunia/services/mimimacro/check-publication.sh

mimimacro-continuity-check mode='dry-run' confirmation='':
	./hosts/petunia/services/mimimacro/run-continuity-check.sh {{mode}} {{confirmation}}

mimimacro-backup-check:
	./hosts/petunia/services/mimimacro/backup/check.sh

mimimacro-infra-test:
	./tests/inventory/test-petunia-mimimacro-host.sh

mimihome-clover-credential mode='dry-run' confirmation='':
	./hosts/heather/services/mimihome/install-clover-credential.sh {{mode}} {{confirmation}}

mimihome-auto-session-credentials mode='dry-run' confirmation='':
	./hosts/heather/services/mimihome/install-auto-session-credentials.sh {{mode}} {{confirmation}}

mimihome-runtime-apply mode='dry-run':
	./hosts/heather/services/mimihome/deploy-live.sh {{mode}}

mimihome-runtime-check:
	tailscale ssh root@heather 'test -x /opt/infra/mimihome/check-runtime.sh && /opt/infra/mimihome/check-runtime.sh'

mimihome-mimimacro-migrate mode='dry-run' confirmation='':
	./hosts/heather/services/mimihome/migrate-mimimacro-imports.sh {{mode}} {{confirmation}}

mimihome-runtime-smoke:
	./hosts/heather/services/mimihome/smoke.sh

mimihome-hmr-smoke:
	./hosts/heather/services/mimihome/smoke-hmr.sh

mimihome-publication-apply mode='dry-run' confirmation='':
	./hosts/heather/services/mimihome/publish-private.sh {{mode}} {{confirmation}}

mimihome-publication-check:
	./hosts/heather/services/mimihome/check-publication.sh

mimihome-data-import mode='dry-run' confirmation='':
	./hosts/heather/services/mimihome/import-data.sh {{mode}} {{confirmation}}

mimihome-backup-setup mode='dry-run' confirmation='':
	./hosts/heather/scripts/setup-mimihome-backup.sh {{mode}} {{confirmation}}

mimihome-backup-now confirmation='':
	./hosts/heather/services/mimihome/backup/backup-now.sh {{confirmation}}

mimihome-restore-smoke mode='dry-run' confirmation='':
	./hosts/heather/services/mimihome/backup/restore-smoke.sh {{mode}} {{confirmation}}

mimihome-backup-timer-activate confirmation='':
	./hosts/heather/services/mimihome/backup/activate-timer.sh {{confirmation}}

mimihome-backup-check:
	./hosts/heather/services/mimihome/backup/check.sh

mimihome-backup-test:
	./tests/inventory/test-mimihome-backup.sh

mimihome-runtime-test:
	./tests/inventory/test-mimihome-live.sh

oss-live-prepare mode='dry-run':
	./hosts/cosmos/scripts/prepare-live.sh {{mode}}

oss-pre-cutover-snapshot mode='dry-run' confirmation='':
	./hosts/cosmos/scripts/pre-cutover-snapshot.sh {{mode}} {{confirmation}}

oss-restic-restore-smoke mode='dry-run' confirmation='':
	./hosts/cosmos/scripts/restic-restore-smoke.sh {{mode}} {{confirmation}}

oss-sync-validate:
	./ops/mutagen/live-mirror/profile.py validate hosts/marigold/services/oss-sync/live-mirror.json --repo-root "$PWD"

oss-sync-apply mode='dry-run':
	./ops/mutagen/live-mirror/apply.sh hosts/marigold/services/oss-sync/live-mirror.json {{mode}}

oss-sync-start:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/oss-sync/live-mirror.json start

oss-sync-status:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/oss-sync/live-mirror.json status

oss-sync-monitor:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/oss-sync/live-mirror.json monitor

oss-sync-flush:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/oss-sync/live-mirror.json flush

oss-sync-pause:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/oss-sync/live-mirror.json pause

oss-sync-resume:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/oss-sync/live-mirror.json resume

oss-sync-smoke:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/oss-sync/live-mirror.json smoke

oss-sync-check:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/oss-sync/live-mirror.json check

oss-sync-stop:
	./ops/mutagen/live-mirror/live-mirror.sh hosts/marigold/services/oss-sync/live-mirror.json stop

oss-sync-launchd-check:
	./ops/mutagen/live-mirror/launchd.sh hosts/marigold/services/oss-sync/live-mirror.json check

oss-sync-test:
	./tests/inventory/test-oss-live.sh

oss-live-status:
	./hosts/cosmos/scripts/runtime.sh status

oss-live-logs:
	./hosts/cosmos/scripts/runtime.sh logs

oss-live-restart:
	./hosts/cosmos/scripts/runtime.sh restart

oss-live-check:
	./hosts/cosmos/scripts/runtime.sh check

oss-live-smoke:
	./hosts/cosmos/scripts/runtime.sh smoke

oss-live-test:
	./tests/inventory/test-oss-live.sh

content-workspace-plan:
	./hosts/bluebell/scripts/content-workspace.sh dry-run

content-workspace-check:
	./hosts/bluebell/scripts/content-workspace.sh check

# Provisions only the credential-free Git workspace; requires explicit runtime approval.
content-workspace-apply:
	./hosts/bluebell/scripts/content-workspace.sh apply

content-runtime-status:
	./hosts/bluebell/scripts/runtime.sh status

content-runtime-logs:
	./hosts/bluebell/scripts/runtime.sh logs

content-runtime-check:
	./hosts/bluebell/scripts/runtime.sh check

content-runtime-smoke:
	./hosts/bluebell/scripts/runtime.sh smoke

content-runtime-readonly:
	./hosts/bluebell/scripts/runtime.sh readonly

content-runtime-restart:
	./hosts/bluebell/scripts/runtime.sh restart

content-runtime-test:
	./tests/inventory/test-bluebell-content.sh

# Temporary aliases retained until #756 retires the development identity.
content-dev-runtime-status: content-runtime-status
content-dev-runtime-logs: content-runtime-logs
content-dev-runtime-check: content-runtime-check
content-dev-runtime-smoke: content-runtime-smoke
content-dev-runtime-readonly: content-runtime-readonly
content-dev-runtime-restart: content-runtime-restart
content-dev-runtime-test: content-runtime-test

lavender-build source profile='mimifit-test' artifact_mode='pull':
	./hosts/lavender/scripts/build.sh --artifact-mode "{{artifact_mode}}" "{{source}}" "{{profile}}"

lavender-matrix output='':
	MATRIX_OUTPUT_DIR="{{output}}" ./hosts/lavender/scripts/multi-framework-matrix.sh

lavender-matrix-test:
	./tests/inventory/test-lavender-multi-framework-matrix.sh

lavender-failure-test:
	./tests/inventory/test-lavender-failure-boundaries.sh

calendula-backup-test:
	./tests/backups/test-calendula-backup.sh

calendula-mimiremind-deploy mode='plan' confirmation='':
	./hosts/calendula/scripts/deploy-mimiremind.sh {{mode}} {{confirmation}}

calendula-mimiremind-deploy-test:
	./tests/inventory/test-calendula-mimiremind-deployment.sh

calendula-mimiremind-dashboard mode='plan' confirmation='':
	./hosts/calendula/scripts/configure-mimiremind-dashboard.sh {{mode}} {{confirmation}}

calendula-backup-now confirmation='':
	@test "{{confirmation}}" = calendula || { echo 'exact confirmation required: just calendula-backup-now calendula' >&2; exit 2; }
	tailscale ssh root@calendula 'systemctl start reminderd-restic-backup.service && test "$(systemctl show reminderd-restic-backup.service -p Result --value)" = success'

calendula-backup-setup mode='dry-run' confirmation='':
	./hosts/calendula/scripts/setup-backup.sh {{mode}} {{confirmation}}

calendula-backup-restore-smoke mode='dry-run' confirmation='':
	./hosts/calendula/scripts/restore-smoke.sh {{mode}} {{confirmation}}

clover-backup-test:
	./tests/backups/test-clover-backup.sh

clover-backup-setup mode='dry-run' confirmation='':
	./hosts/clover/scripts/setup-backup.sh {{mode}} {{confirmation}}

clover-backup-restore-smoke mode='dry-run' confirmation='':
	./hosts/clover/scripts/restore-smoke.sh {{mode}} {{confirmation}}

bellflower-backup-test:
	./tests/backups/test-bellflower-backup.sh

bellflower-backup-setup mode='dry-run' confirmation='':
	./hosts/bellflower/scripts/setup-backup.sh {{mode}} {{confirmation}}

bellflower-backup-restore-smoke mode='dry-run' confirmation='':
	./hosts/bellflower/scripts/restore-smoke.sh {{mode}} {{confirmation}}

fuchsia-backup-test:
	./tests/backups/test-fuchsia-backup.sh

fuchsia-backup-setup mode='dry-run' confirmation='':
	./hosts/fuchsia/scripts/setup-backup.sh {{mode}} {{confirmation}}

fuchsia-backup-restore-smoke mode='dry-run' confirmation='':
	./hosts/fuchsia/scripts/restore-smoke.sh {{mode}} {{confirmation}}

carnation-backup-test:
	./tests/backups/test-carnation-backup.sh

carnation-backup-setup mode='dry-run' confirmation='':
	./hosts/carnation/scripts/setup-backup.sh {{mode}} {{confirmation}}

carnation-backup-restore-smoke mode='dry-run' confirmation='':
	./hosts/carnation/scripts/restore-smoke.sh {{mode}} {{confirmation}}

larkspur-backup-test:
	./tests/backups/test-larkspur-backup.sh

larkspur-backup-setup mode='dry-run' confirmation='':
	./hosts/larkspur/scripts/setup-backup.sh {{mode}} {{confirmation}}

larkspur-backup-restore-smoke mode='dry-run' confirmation='':
	./hosts/larkspur/scripts/restore-smoke.sh {{mode}} {{confirmation}}

primrose-backup-test:
	./tests/backups/test-primrose-backup.sh

crocus-backup-metrics-test:
	./tests/backups/test-crocus-backup-status-metrics.sh

daisy-restic-progress-test:
	./tests/backups/test-daisy-restic-progress.sh

daisy-restic-fleet-rollout action='plan' host='' workload='' confirmation='':
	@if [ "{{action}}" = plan ]; then ./hosts/daisy/scripts/app-restic-fleet-rollout.sh plan; elif [ "{{action}}" = audit ]; then ./hosts/daisy/scripts/app-restic-fleet-rollout.sh audit "{{host}}"; else ./hosts/daisy/scripts/app-restic-fleet-rollout.sh apply "{{host}}" "{{workload}}" "{{confirmation}}"; fi

daisy-restic-fleet-rollout-test:
	./tests/backups/test-daisy-restic-fleet-rollout.sh

daisy-backup-metrics-test:
	./tests/backups/test-daisy-backup-status-metrics.sh

daisy-backup-alerting-test:
	./tests/backups/test-daisy-backup-alerting.sh

daisy-backup-metrics-deploy mode='dry-run' confirmation='':
	./hosts/daisy/scripts/deploy-backup-status-metrics.sh "{{mode}}" "{{confirmation}}"

crocus-backup-metrics-install mode='dry-run':
	./hosts/crocus/scripts/install-backup-status-metrics.sh {{mode}}

build-iso:
	cd iso && ./build-iso.sh

packer-acacia-render-vars secrets_file='hosts/acacia/secrets/acacia.yaml':
	./hosts/acacia/packer/scripts/render-pkrvars-from-sops.sh {{secrets_file}} hosts/acacia/packer/acacia.pkrvars.hcl

packer-acacia-init:
	cd hosts/acacia/packer && packer init .

packer-acacia-validate:
	cd hosts/acacia/packer && packer validate -var-file=acacia.pkrvars.hcl .

packer-acacia-build:
	cd hosts/acacia/packer && packer build -var-file=acacia.pkrvars.hcl .

packer-acacia-build-from-sops secrets_file='hosts/acacia/secrets/acacia.yaml':
	@just packer-acacia-render-vars {{secrets_file}}
	@just packer-acacia-init
	@just packer-acacia-validate
	@just packer-acacia-build

# Build fail-fast from crocus so preseed HTTP server is always reachable by the VM
packer-acacia-build-on-crocus secrets_file='hosts/acacia/secrets/acacia.yaml':
	@just packer-acacia-render-vars {{secrets_file}}
	rsync -az --delete --exclude '.git' --exclude 'result*' --exclude '.DS_Store' ./ crocus:/root/c/infra/
	ssh crocus 'set -euo pipefail; export PATH="/root/.local/bin:$PATH"; qm stop 9100 >/dev/null 2>&1 || true; qm destroy 9100 --purge >/dev/null 2>&1 || true; \
	  command -v packer >/dev/null 2>&1 || { mkdir -p /root/.local/bin; cd /tmp; rm -f packer.zip; curl -fsSLo packer.zip https://releases.hashicorp.com/packer/1.15.1/packer_1.15.1_linux_amd64.zip; python3 -c "import zipfile; zipfile.ZipFile(\"/tmp/packer.zip\").extractall(\"/root/.local/bin\")"; chmod +x /root/.local/bin/packer; }; \
	  cd /root/c/infra/hosts/acacia/packer; packer init .; packer validate -var-file=acacia.pkrvars.hcl .; timeout 600 packer build -timestamp-ui -var-file=acacia.pkrvars.hcl .'

# Build debug with detailed logs + immediate triage output (no blind waiting)
packer-acacia-build-debug-on-crocus secrets_file='hosts/acacia/secrets/acacia.yaml':
	@just packer-acacia-render-vars {{secrets_file}}
	rsync -az --delete --exclude '.git' --exclude 'result*' --exclude '.DS_Store' ./ crocus:/root/c/infra/
	ssh crocus 'set -euo pipefail; export PATH="/root/.local/bin:$PATH"; qm stop 9100 >/dev/null 2>&1 || true; qm destroy 9100 --purge >/dev/null 2>&1 || true; \
	  command -v packer >/dev/null 2>&1 || { mkdir -p /root/.local/bin; cd /tmp; rm -f packer.zip; curl -fsSLo packer.zip https://releases.hashicorp.com/packer/1.15.1/packer_1.15.1_linux_amd64.zip; python3 -c "import zipfile; zipfile.ZipFile(\"/tmp/packer.zip\").extractall(\"/root/.local/bin\")"; chmod +x /root/.local/bin/packer; }; \
	  cd /root/c/infra/hosts/acacia/packer; packer init .; packer validate -var-file=acacia.pkrvars.hcl .; \
	  export PACKER_LOG=1 PACKER_LOG_PATH=/tmp/acacia-packer.log; \
	  (timeout 600 packer build -timestamp-ui -var-file=acacia.pkrvars.hcl . || true); \
	  echo "--- PACKER LOG TAIL ---"; tail -n 200 /tmp/acacia-packer.log || true; \
	  echo "--- VM 9100 STATUS ---"; qm status 9100 || true; qm config 9100 | sed -n "1,120p" || true; \
	  echo "--- HTTP/PRESEED HINTS ---"; grep -Ei "preseed|http server|boot command|ssh|error|timeout" /tmp/acacia-packer.log | tail -n 120 || true'

# Deterministic non-packer Acacia provisioning (Ubuntu cloud seed template)
acacia-build-template vmid='131':
	SSH_PUBLIC_KEY_FILE="${SSH_PUBLIC_KEY_FILE:-$HOME/c/dotfiles/ssh/public/id_ed25519_jeremie_mac.pub}" ./hosts/acacia/scripts/provision/build-template-seed.sh {{vmid}}

acacia-create vmid='120' name='acacia':
	SSH_PUBLIC_KEY_FILE="${SSH_PUBLIC_KEY_FILE:-$HOME/c/dotfiles/ssh/public/id_ed25519_jeremie_mac.pub}" ./hosts/acacia/scripts/provision/create-acacia.sh {{vmid}} {{name}}

acacia-validate vmid='120':
	SSH_PUBLIC_KEY_FILE="${SSH_PUBLIC_KEY_FILE:-$HOME/c/dotfiles/ssh/public/id_ed25519_jeremie_mac.pub}" ./hosts/acacia/scripts/provision/validate-acacia.sh {{vmid}}

poppy-verify-drive:
	ssh root@poppy 'bash -s' < hosts/poppy/scripts/verify-drive-target.sh

poppy-test-drive-write:
	ssh root@poppy 'bash -s' < hosts/poppy/scripts/test-drive-write.sh

poppy-tail-sync-log:
	ssh root@poppy 'tail -n 80 /var/log/rclone-sync.log'

poppy-dry-run:
	./scripts/poppy/apply-from-magnolia.sh dry-run

poppy-apply:
	./scripts/poppy/apply-from-magnolia.sh apply

poppy-check:
	./scripts/poppy/check.sh

ts-policy-sync *args='':
	./scripts/tailscale/ts-policy-sync.py {{args}}

ts-policy-test:
	python3 ./tests/inventory/test-ts-policy-sync.py
	python3 ./tests/inventory/test-ts-allow-all-migration.py
	python3 ./tests/inventory/test-ts-service-remove.py
	./tests/inventory/test-ts-allow-all-migration-cutover.sh
	./tests/inventory/test-mimiremind-service-declaration.sh

mimiremind-consumer-registry-validate:
	./scripts/mimiremind/consumer-registry.py validate

mimiremind-consumer-registry-render:
	./scripts/mimiremind/consumer-registry.py render

mimiremind-consumer-registry-check:
	./scripts/mimiremind/consumer-registry.py check

mimiremind-consumer-registry-test:
	python3 ./tests/inventory/test-mimiremind-consumer-registry.py

calendula-mimiremind-consumers mode='plan' confirmation='':
	./hosts/calendula/scripts/configure-mimiremind-consumers.sh {{mode}} {{confirmation}}

# Emit a consumer manifest template to stdout; never writes into Git.
mimiremind-consumer-new consumer display_name host kind environment sdk scopes='all':
	./scripts/mimiremind/consumer-workflow.py new --consumer {{quote(consumer)}} --display-name {{quote(display_name)}} --host {{quote(host)}} --kind {{quote(kind)}} --environment {{quote(environment)}} --sdk {{quote(sdk)}} --scopes {{quote(scopes)}}

# Create a private deterministic onboarding plan outside the repository.
mimiremind-consumer-plan consumer tailscale_source credential_path output:
	./scripts/mimiremind/consumer-workflow.py plan --consumer {{quote(consumer)}} --tailscale-source {{quote(tailscale_source)}} --credential-path {{quote(credential_path)}} --output {{quote(output)}}

# Apply one separately approved phase from a reviewed plan.
mimiremind-consumer-apply plan phase confirmation:
	./scripts/mimiremind/consumer-workflow.py apply --plan {{quote(plan)}} --phase {{quote(phase)}} --confirm {{quote(confirmation)}}

# Run the controlled future create/list/attribution/cancel certification.
mimiremind-consumer-check plan confirmation:
	./scripts/mimiremind/consumer-workflow.py check --plan {{quote(plan)}} --confirm {{quote(confirmation)}}

# Revoke one issued key and remove its delivered credential, preserving history.
mimiremind-consumer-revoke plan confirmation:
	./scripts/mimiremind/consumer-workflow.py revoke --plan {{quote(plan)}} --confirm {{quote(confirmation)}}

# List repository-declared consumers without live access.
mimiremind-consumer-list format='human':
	./scripts/mimiremind/consumer-workflow.py list $([ {{quote(format)}} = json ] && printf '%s' --json)

mimiremind-consumer-workflow-test:
	python3 ./tests/inventory/test-mimiremind-consumer-workflow.py

mimiremind-consumers-test:
	./tests/inventory/test-mimiremind-consumers.sh
	python3 ./tests/inventory/test-mimiremind-consumer-registry.py

mimiremind-consumers-live-check:
	./scripts/mimiremind/check-consumers-live.sh

ts-allow-all-migration-plan output:
	./scripts/tailscale/ts-allow-all-migration.py plan --output {{output}}

ts-allow-all-migration-apply plan confirmation:
	./scripts/tailscale/ts-allow-all-migration.py apply --plan {{plan}} --confirm {{confirmation}}

ts-allow-all-migration-rollback plan confirmation:
	./scripts/tailscale/ts-allow-all-migration.py rollback --plan {{plan}} --confirm {{confirmation}}

ts-allow-all-migration-smoke:
	./scripts/tailscale/ts-allow-all-migration-smoke.sh

ts-allow-all-migration-cutover plan confirmation:
	./scripts/tailscale/ts-allow-all-migration-cutover.sh {{plan}} {{confirmation}}

ts-serve host service port mode='http':
	./scripts/tailscale/ts-serve-on-host.sh {{host}} {{service}} {{port}} {{mode}}

ts-service-ensure service port:
	./scripts/tailscale/ts-service-ensure.py {{service}} {{port}}

ts-service-remove service *args='':
	./scripts/tailscale/ts-service-remove.py {{service}} {{args}}

ts-service-smoke host url expectation='allow' transport='tailscale-ssh':
	./scripts/tailscale/ts-service-smoke-from-host.sh {{host}} {{url}} {{expectation}} {{transport}}

ts-service-add service host port tag='tag:newmachine' mode='http' transport='ssh':
	./scripts/tailscale/ts-service-add.py {{service}} {{host}} {{port}} --tag {{tag}} --mode {{mode}} --transport {{transport}}

ts-service-drain service host mode='dry-run' transport='':
	./scripts/tailscale/ts-service-drain-on-host.sh {{host}} {{service}} {{mode}} {{transport}}

# Proxmox crocus over Tailscale Serve (machine hostname, no svc:* VIP)
crocus-proxmox-serve:
	ssh crocus 'tailscale serve --yes --bg --https=443 https+insecure://127.0.0.1:8006'

crocus-proxmox-serve-status:
	ssh crocus 'tailscale serve status --json'

crocus-proxmox-serve-off:
	ssh crocus 'tailscale serve --https=443 off'

# ── daisy: Proxmox application node ────────────────────────────────
daisy-check:
	./hosts/daisy/scripts/check.sh

daisy-guest-index format='json':
	./scripts/inventory/derive-daisy-guest-index.py --format "{{format}}"

daisy-bootstrap-monitoring:
	./hosts/daisy/scripts/bootstrap-monitoring.sh

daisy-anemone-health-metrics mode='dry-run' confirmation='':
	./hosts/daisy/scripts/deploy-anemone-health-metrics.sh "{{mode}}" "{{confirmation}}"

daisy-anemone-oom-kernel mode='dry-run' confirmation='':
	./hosts/daisy/scripts/stage-anemone-oom-kernel.sh "{{mode}}" "{{confirmation}}"

daisy-anemone-oom-kernel-check:
	./hosts/daisy/scripts/check-anemone-oom-kernel.sh

daisy-app-new app port host='' ctid='' mode='dry-run':
	./hosts/daisy/scripts/app-new.sh "{{app}}" "{{port}}" "{{host}}" "{{ctid}}" "{{mode}}"

daisy-app-check app ct_host='':
	./hosts/daisy/scripts/app-check.sh "{{app}}" "{{ct_host}}"

# Anemone / MimiFit first-class host. Historical Daisy names remain aliases.
anemone-provision mode='dry-run':
	./hosts/anemone/scripts/provision.sh "{{mode}}"

anemone-apply mode='dry-run':
	./hosts/anemone/scripts/apply.sh "{{mode}}"

anemone-assistant-check:
	./hosts/anemone/services/mimifit/assistant-check.sh

anemone-pi-web-stage mode='dry-run':
	./hosts/anemone/scripts/apply-pi-web.sh "{{mode}}"

anemone-pi-web-build:
	MIMIFIT_PI_WEB_BUILD_ONLY=1 ./hosts/anemone/scripts/apply-pi-web.sh stage

anemone-pi-web-apply mode='dry-run' confirmation='':
	./hosts/anemone/scripts/apply-pi-web.sh "{{mode}}" "{{confirmation}}"

anemone-pi-web-check:
	./hosts/anemone/services/mimifit/pi-web/check.sh

anemone-pi-web-smoke mode='dry-run' confirmation='':
	./hosts/anemone/scripts/smoke-pi-web.sh "{{mode}}" "{{confirmation}}"

anemone-pi-telegram-secrets mode='dry-run' confirmation='':
	./hosts/anemone/scripts/sync-pi-telegram-secrets.sh "{{mode}}" "{{confirmation}}"

anemone-tailscale-dns mode='dry-run' confirmation='':
	./hosts/anemone/scripts/configure-tailscale-dns.sh "{{mode}}" "{{confirmation}}"

anemone-tailscale-service-host mode='dry-run' confirmation='':
	./hosts/anemone/scripts/configure-tailscale-service-host.sh "{{mode}}" "{{confirmation}}"

anemone-pi-telegram-stage mode='dry-run':
	./hosts/anemone/scripts/apply-pi-telegram-channel.sh "{{mode}}"

anemone-pi-telegram-prepare mode='dry-run' confirmation='':
	./hosts/anemone/scripts/prepare-pi-telegram-update.sh "{{mode}}" "{{confirmation}}"

anemone-pi-telegram-cutover mode='dry-run' confirmation='':
	./hosts/anemone/scripts/cutover-pi-telegram-channel.sh "{{mode}}" "{{confirmation}}"

anemone-pi-telegram-cleanup mode='dry-run' confirmation='':
	./hosts/anemone/scripts/cleanup-pi-telegram-releases.sh "{{mode}}" "{{confirmation}}"

anemone-pi-telegram-check:
	./hosts/anemone/services/pi-telegram-channel/check.sh

anemone-web-apply mode='dry-run':
	./hosts/anemone/scripts/apply-web.sh "{{mode}}"

anemone-web-build:
	MIMIFIT_WEB_BUILD_ONLY=1 ./hosts/anemone/scripts/apply-web.sh apply

anemone-web-check:
	./hosts/anemone/services/mimifit/web-check.sh

anemone-check:
	./hosts/anemone/scripts/check.sh

anemone-backup-setup mode='dry-run' confirmation='':
	./hosts/anemone/scripts/setup-backup.sh "{{mode}}" "{{confirmation}}"

anemone-backup-now confirmation='':
	@test "{{confirmation}}" = anemone || { echo 'exact confirmation required: just anemone-backup-now anemone' >&2; exit 2; }
	tailscale ssh root@anemone 'systemctl start mimifit-restic-backup.service'
	MIMIFIT_REQUIRE_TIMER_ACTIVE=0 ./hosts/anemone/services/mimifit/backup/check.sh

anemone-restore-smoke mode='dry-run' confirmation='':
	./hosts/anemone/scripts/restore-smoke.sh "{{mode}}" "{{confirmation}}"

daisy-mimifit-provision mode='dry-run':
	@just anemone-provision "{{mode}}"

daisy-mimifit-host-check:
	@just anemone-check

daisy-app-apply app ct_host='' mode='dry-run':
	./hosts/daisy/scripts/app-apply.sh "{{app}}" "{{ct_host}}" "{{mode}}"

# Publish one exact validated j12zcontent commit through Azalea's atomic path.
daisy-content-release commit ct_host='azalea':
	@printf '%s\n' "{{commit}}" | grep -Eq '^[0-9a-f]{40}$' || { echo 'full lowercase commit SHA required' >&2; exit 2; }
	tailscale ssh root@{{ct_host}} "/opt/daisy-apps/content/scripts/content-trigger-publish.sh --commit '{{commit}}'"
	just daisy-app-check content "{{ct_host}}"

daisy-native-node-deploy app ct_host mode='dry-run':
	./hosts/daisy/scripts/app-native-node-deploy.sh "{{app}}" "{{ct_host}}" "{{mode}}"

# Canonical OSS Observatory personal-live runtime on Cosmos.
# The default remains a repository-owned dry-run; apply is approval-gated.
oss-deploy mode='dry-run':
	@test "{{mode}}" = dry-run || test "{{mode}}" = apply || { echo 'usage: just oss-deploy [dry-run|apply]' >&2; exit 2; }
	@just host-apply cosmos "{{mode}}"

oss-check:
	@just daisy-app-check oss cosmos

oss-canonical-check:
	./scripts/daisy/check-oss-canonical.sh

daisy-content-native-deploy ct_host mode='dry-run':
	./hosts/daisy/scripts/content-native-kiwifs-deploy.sh "{{ct_host}}" "{{mode}}"

daisy-app-logs app ct_host unit='':
	./hosts/daisy/scripts/app-logs.sh "{{app}}" "{{ct_host}}" "{{unit}}"

daisy-cal-worker-deploy ct_host='primrose' mode='dry-run':
	./hosts/daisy/scripts/cal-worker-deploy.sh "{{ct_host}}" "{{mode}}"

daisy-cal-worker-secrets ct_host='primrose' scenario_enabled='false' reminders_mode='disabled' mode='dry-run':
	./hosts/daisy/scripts/cal-worker-render-secrets.sh "{{ct_host}}" "{{scenario_enabled}}" "{{reminders_mode}}" "{{mode}}"

daisy-app-restic-install app ct_host source repo schedule mode='dry-run':
	./hosts/daisy/scripts/app-restic-install.sh "{{app}}" "{{ct_host}}" "{{source}}" "{{repo}}" "{{schedule}}" "{{mode}}"

daisy-app-restic-status app ct_host repo='':
	./hosts/daisy/scripts/app-restic-status.sh "{{app}}" "{{ct_host}}" "{{repo}}"

daisy-app-restic-locks app ct_host repo='' mode='diagnose' lock_id='' confirmation='':
	./hosts/daisy/scripts/app-restic-locks.sh "{{app}}" "{{ct_host}}" "{{repo}}" "{{mode}}" "{{lock_id}}" "{{confirmation}}"

daisy-restic-rclone target='canary' mode='dry-run':
	./hosts/daisy/scripts/restic-rclone-rollout.sh "{{target}}" "{{mode}}"

daisy-service-add service ct_host port mode='dry-run' serve_mode='http':
	./hosts/daisy/scripts/service-add.sh "{{service}}" "{{ct_host}}" "{{port}}" "{{mode}}" "{{serve_mode}}"

daisy-garage-bootstrap mode='dry-run':
	./hosts/daisy/scripts/garage-bootstrap.sh "{{mode}}"

daisy-garage-render-secrets mode='dry-run':
	./hosts/daisy/scripts/garage-render-secrets.sh "{{mode}}"

daisy-garage-restore mode='dry-run':
	./hosts/daisy/scripts/garage-restore.sh "{{mode}}"

daisy-garage-check:
	./hosts/daisy/scripts/garage-check.sh

daisy-garage-ensure-tts-models:
	./hosts/daisy/scripts/garage-ensure-tts-models.sh

garage-mimifit-pocketbase-lab mode='dry-run' output='':
	DEV_STORAGE_APP=mimifit-pocketbase DEV_STORAGE_BUCKET=mimifit-pocketbase-files-lab DEV_STORAGE_KEY_NAME=mimifit-pocketbase-files-lab-app ./hosts/lotus/services/garage/ensure-inspiration-dev.sh "{{mode}}" "{{output}}"

garage-mimifit-pocketbase-prod mode='dry-run' confirmation='' output='':
	./hosts/lotus/services/garage/ensure-mimifit-pocketbase-prod.sh "{{mode}}" "{{confirmation}}" "{{output}}"

garage-social-media-factory mode='dry-run' confirmation='' output='':
	./hosts/lotus/services/garage/ensure-social-media-factory-assets.sh "{{mode}}" "{{confirmation}}" "{{output}}"

anemone-mimifit-s3-secrets mode='dry-run' confirmation='':
	./hosts/anemone/scripts/sync-pocketbase-s3-secrets.sh "{{mode}}" "{{confirmation}}"

anemone-mimifit-s3-config mode='dry-run' confirmation='':
	./hosts/anemone/scripts/configure-pocketbase-s3.sh "{{mode}}" "{{confirmation}}"

anemone-mimifit-s3-certify mode='dry-run' confirmation='':
	./hosts/anemone/scripts/certify-pocketbase-s3.sh "{{mode}}" "{{confirmation}}"

anemone-mimifit-s3-certify-resume mode='dry-run' confirmation='':
	./hosts/anemone/scripts/resume-pocketbase-s3-certification.sh "{{mode}}" "{{confirmation}}"

garage-inspiration-dev mode='dry-run' output='':
	./hosts/lotus/services/garage/ensure-inspiration-dev.sh "{{mode}}" "{{output}}"

garage-imagia-dev mode='dry-run' output='':
	./hosts/lotus/services/garage/ensure-imagia-dev.sh "{{mode}}" "{{output}}"

# ── jasmine: remote MimiRelation development ───────────────────────
mimirelation mode='attach':
	python3 ./hosts/jasmine/services/mimirelation-dev/manage.py {{mode}}

# Ancienne recette conservée comme alias ; nouveaux accès via mimirelation.
jasmine-pi-dev mode='dry-run':
	python3 ./hosts/jasmine/services/mimirelation-dev/manage.py {{mode}}

mimirelation-workspace phase='dry-run' *args='':
	python3 ./hosts/jasmine/services/mimirelation-dev/harmonize/manage.py {{phase}} {{args}}

# Lightweight hourly fetch for every existing bare mirror under ~/mirrors.
git-mirrors phase='plan':
	python3 ./hosts/marigold/services/git-mirrors/sync.py {{phase}}

# Binaire TUIOS officiel épinglé (ops/tuios/release.json) ; aucun redémarrage de daemon.
tuios phase='plan' host='':
	python3 ./ops/tuios/manage.py {{phase}} {{host}}

# Popups et relais TUIOS épinglés (ops/tuios-tools/release.json).
tuios-tools phase='plan' host='':
	python3 ./ops/tuios-tools/manage.py {{phase}} {{host}}

# Pi global et socle partagé épinglés (ops/pi/release.json, infra#867).
pi phase='plan' target='' *args='':
	python3 ./ops/pi/manage.py {{phase}} {{target}} {{args}}

pi-test:
	python3 ./tests/inventory/test-pi-install.py
	python3 ./tests/inventory/test-observed-convergence.py

# Capacités locales et agents facultatifs ; plan/validation hors ligne par défaut.
capabilities phase='plan' host='' *args='':
	python3 ./ops/remote-workspace/fleet.py {{phase}} {{host}} {{args}}

capabilities-test:
	python3 ./tests/inventory/test-clover-credential.py
	python3 ./tests/inventory/test-clover-profiles.py
	python3 ./tests/inventory/test-host-capabilities.py
	python3 ./tests/inventory/test-agent-tools.py
	python3 ./tests/inventory/test-hyacinth-integrations.py
	python3 ./tests/inventory/test-observed-convergence.py
	python3 ./tests/inventory/test-remote-workspace-agent-contract.py
	python3 ./tests/inventory/test-remote-workspace-runtime.py

# Pilotes Clover explicites ; apply nécessite le plan observé et le Trousseau du contrôleur.
clover-profile phase='plan' profile='' *args='':
	python3 ./ops/remote-workspace/clover.py {{quote(phase)}} {{quote(profile)}} {{args}}

# Un projet explicite ; plan par défaut, activation/backup/attache séparés.
workspace phase='plan' host='' project='' *args='':
	python3 ./ops/remote-workspace/workspace.py {{quote(phase)}} {{quote(host)}} {{quote(project)}} {{args}}

# Relais du Mac qui ouvre les liens des sessions TUIOS distantes.
tuios-open phase='plan':
	python3 ./hosts/marigold/services/tuios-open/manage.py {{phase}}

mimirelation-git-mirror phase='dry-run' *args='':
	python3 ./hosts/marigold/services/mimirelation-git-mirror/manage.py {{phase}} {{args}}

# Bascule #856 : dry-run par défaut, phases explicites et hash du plan pour apply/rollback.
jasmine-git-workspace phase='dry-run' *args='':
	python3 ./hosts/jasmine/services/mimirelation-dev/cutover/manage.py {{phase}} {{args}}

jasmine-git-workspace-test:
	python3 ./tests/inventory/test-workspace-cutover.py

# Profil interactif léger, déclaré sous un workload de l’hôte.
dev-shell host mode='dry-run':
	python3 ./ops/dev-shell/manage.py {{host}} {{mode}}

# ── aster: remote pi worker ────────────────────────────────────────
# Pilote distant MimiRelation : déclaration et opérations explicites séparées.
aster-dev-pilot mode='dry-run':
	python3 ./hosts/aster/services/pi-dev-pilot/manage.py {{mode}}

aster-apply mode='dry-run':
	./hosts/aster/scripts/apply.sh "{{mode}}"

aster-sync:
	./hosts/aster/scripts/sync-pi-runtime.sh

aster-mimiremind-credential-install:
	./hosts/aster/scripts/install-mimiremind-credential.sh

aster-mimiremind-smoke:
	./hosts/aster/scripts/mimiremind-smoke.sh

aster-sync-dry-run:
	./hosts/aster/scripts/sync-pi-runtime.sh --dry-run

aster-check:
	./hosts/aster/scripts/check.sh

aster-github-stars-start batch='10':
	./hosts/aster/scripts/pi-task-run.sh start --project ~/tries/2026-03-10-fetch-github-gold-stars --name github-stars --batch {{batch}}

aster-github-stars-smoke:
	./hosts/aster/scripts/pi-task-run.sh start --project ~/tries/2026-03-10-fetch-github-gold-stars --name github-stars-smoke --batch 1 --max-batches 1 --mock --repo-delay-ms 0 --batch-delay-ms 0 --github-min-remaining 0

aster-github-stars-weekly-install *args='':
	./hosts/aster/scripts/install-github-stars-weekly.sh {{args}}

aster-github-stars-weekly-status:
	./hosts/aster/scripts/install-github-stars-weekly.sh --status

aster-github-stars-weekly-uninstall *args='':
	./hosts/aster/scripts/install-github-stars-weekly.sh --uninstall {{args}}

aster-task-list:
	./hosts/aster/scripts/pi-task-run.sh list

aster-task-status run_id:
	./hosts/aster/scripts/pi-task-run.sh status {{run_id}}

aster-task-logs run_id lines='120':
	./hosts/aster/scripts/pi-task-run.sh logs {{run_id}} --lines {{lines}}

aster-task-refresh run_id:
	./hosts/aster/scripts/pi-task-run.sh refresh {{run_id}}

aster-task-resume run_id:
	./hosts/aster/scripts/pi-task-run.sh resume {{run_id}}

aster-task-models run_id:
	./hosts/aster/scripts/pi-task-run.sh models {{run_id}}

aster-task-model run_id:
	./hosts/aster/scripts/pi-task-run.sh get-model {{run_id}}

aster-task-set-model run_id model:
	./hosts/aster/scripts/pi-task-run.sh set-model {{run_id}} {{model}}

aster-task-review run_id:
	./hosts/aster/scripts/pi-task-run.sh review {{run_id}}

aster-task-collect run_id:
	./hosts/aster/scripts/pi-task-run.sh collect {{run_id}}

aster-task-clean run_id:
	./hosts/aster/scripts/pi-task-run.sh clean {{run_id}}

# ── clover: CLIProxyAPI Codex proxy CT ─────────────────────────────
clover-provision:
	./hosts/clover/scripts/provision.sh

clover-apply:
	./hosts/clover/scripts/apply.sh

clover-check:
	./hosts/clover/scripts/check.sh

# Pinned delivery; apply/finish require explicit confirmation, never automatic replay.
clover-upgrade mode='dry-run' confirmation='':
	./hosts/clover/scripts/upgrade-cliproxyapi.sh {{mode}} {{confirmation}}

clover-upgrade-test:
	PYTHONDONTWRITEBYTECODE=1 python3 ./tests/inventory/test-clover-upgrade.py

# ── crocus LXC fleet validation ────────────────────────────────────
crocus-lxc-check:
	./ops/proxmox/check-crocus-lxc.sh

crocus-lxc-check-deep:
	./ops/proxmox/check-crocus-lxc.sh --host-checks

crocus-lxc-rename-plan:
	./ops/proxmox/rename-crocus-lxc.sh --plan

crocus-lxc-rename-dry-run host:
	./ops/proxmox/rename-crocus-lxc.sh --host {{host}} --dry-run

crocus-lxc-rename-apply host confirm:
	./ops/proxmox/rename-crocus-lxc.sh --host {{host}} --apply --confirm '{{confirm}}'

# ── hyacinth: Hermes gateway runner CT ─────────────────────────────
hyacinth-provision:
	./hosts/hyacinth/scripts/provision.sh

# CLI Notion : stable auto-update avec candidat validé ; aucun restart Hermes.
hyacinth-ntn mode='dry-run' confirmation='':
    bash hosts/hyacinth/scripts/ntn-setup.sh {{mode}} {{confirmation}}

# Hermes .env secrets from 1Password (#902); run inside the op-work tmux session; never restarts
hyacinth-env-secrets mode='dry-run':
	python3 hosts/hyacinth/scripts/hermes-env-secrets.py {{mode}}

# Vérification lecture seule : clé Notion présente et chargée par le gateway (valeur : hyacinth-env-secrets).
hyacinth-notion-check:
    bash hosts/hyacinth/scripts/notion-secrets.sh check

# #906 : liaison A2A Hyacinth → Marigold ; dry-run par défaut, apply avec sauvegardes ; ne redémarre jamais (op-work).
marigold-hermes-a2a mode='dry-run':
	bash hosts/marigold/services/hermes-a2a/apply.sh {{mode}}

# Retire Hermes A2A (#905 closed): plan by default, `apply` removes only recipe-managed keys; never restarts.
marigold-hermes-a2a-teardown mode='dry-run':
	uv --no-config run --no-project --with 'ruamel.yaml==0.18.16' python hosts/marigold/services/hermes-a2a/teardown.py marigold {{ if mode == "apply" { "--apply" } else { "" } }}

hyacinth-apply:
	./hosts/hyacinth/scripts/apply.sh

# plan | verify (lecture seule) | stage (installation isolée, sans basculement)
hyacinth-hermes-release mode='plan':
	./hosts/hyacinth/scripts/install-hermes-release.sh --{{quote(mode)}}

hyacinth-plannotator-install:
	./hosts/hyacinth/scripts/install-plannotator.sh

hyacinth-plannotator-wrapper-install:
	./hosts/hyacinth/scripts/install-plannotator-wrapper.sh

# Move HERMES_HOME to /root/.hermes, the hermes-config checkout (#903): preflight, or prepare|apply|rollback|finalize 903
hyacinth-hermes-home-cutover mode="preflight" confirm="":
	./hosts/hyacinth/scripts/cutover-hermes-home.sh {{mode}} {{confirm}}

# Attach HERMES_HOME (/root/.hermes) to jeremiealcaraz/hermes-config from Gitea (#902, #903)
hyacinth-hermes-config-checkout:
	./hosts/hyacinth/scripts/configure-hermes-config-checkout.sh

# Timer saving Hermes skill edits to hermes-config main and fast-forwarding from Gitea (#902)
hyacinth-hermes-config-sync:
	./hosts/hyacinth/services/hermes-config/install.sh

hyacinth-workspaces-git-access:
	./hosts/hyacinth/scripts/configure-workspaces-git-access.sh

# Routage des modèles Hermes (Codex + Claude via Clover) : dry-run, puis apply <empreinte>. Aucun restart.
hyacinth-models mode='dry-run' fingerprint='':
	bash hosts/hyacinth/scripts/configure-models.sh {{mode}} {{fingerprint}}

hyacinth-models-test:
	uv run -q --no-project --with ruamel.yaml python3 tests/inventory/test-hyacinth-models.py

hyacinth-hermes-settings mode='dry-run' fingerprint='':
	bash hosts/hyacinth/scripts/configure-settings.sh {{mode}} {{fingerprint}}

hyacinth-hermes-settings-test:
	uv run -q --no-project --with ruamel.yaml python3 tests/inventory/test-hyacinth-settings.py

hyacinth-check:
	./hosts/hyacinth/scripts/check.sh

hyacinth-backup-setup-dry-run:
	./hosts/hyacinth/scripts/setup-backup.sh dry-run

hyacinth-backup-setup mode='check':
	./hosts/hyacinth/scripts/setup-backup.sh {{mode}}

hyacinth-restore-smoke-dry-run:
	./hosts/hyacinth/scripts/restore-smoke.sh dry-run

hyacinth-restore-smoke mode='dry-run':
	./hosts/hyacinth/scripts/restore-smoke.sh {{mode}}

# ── camellia: private j12z admin CT ─────────────────────────────────
camellia-provision:
	./hosts/camellia/scripts/provision.sh

camellia-rename-tailscale:
	./hosts/camellia/scripts/rename-tailscale.sh

camellia-apply:
	./hosts/camellia/scripts/apply.sh

camellia-check:
	./hosts/camellia/scripts/check.sh


# ── orchid: Android phone over Tailscale/Termux ────────────────────
orchid-check:
	./hosts/orchid/scripts/check.sh

orchid-smoke *args='':
	./hosts/orchid/scripts/smoke.sh {{args}}

orchid-runtime-check:
	./hosts/orchid/scripts/android-runtime-check.sh

orchid-setup-wizard *args='':
	./hosts/orchid/scripts/setup-wizard.sh {{args}}

orchid-setup-wizard-test:
	./hosts/orchid/tests/setup-wizard-guardrails.sh

orchid-ui-session-on:
	./hosts/orchid/scripts/ui-session.sh on

orchid-ui-session-off:
	./hosts/orchid/scripts/ui-session.sh off

orchid-ui-session-status:
	./hosts/orchid/scripts/ui-session.sh status

orchid-clipboard text='Hello':
	./hosts/orchid/scripts/send-clipboard.sh {{quote(text)}}

orchid-shell *cmd='':
	if [ -z {{quote(cmd)}} ]; then ./hosts/orchid/scripts/shell.sh; else ./hosts/orchid/scripts/shell.sh {{quote(cmd)}}; fi

orchid-tmux session='phone':
	ORCHID_TMUX_SESSION={{quote(session)}} ./hosts/orchid/scripts/phone-tmux.sh

orchid-secrets-render:
	./hosts/orchid/scripts/render-secrets.sh

orchid-unlock:
	./hosts/orchid/scripts/unlock.sh

orchid-termux-recover mode='auto':
	./hosts/orchid/scripts/recover-termux.sh {{quote(mode)}}

orchid-termux-recover-ui:
	./hosts/orchid/scripts/recover-termux.sh ui

orchid-adb-build:
	./hosts/orchid/scripts/adb-auto-enable-build.sh

orchid-adb-install *args='':
	./hosts/orchid/scripts/adb-auto-enable-install.sh {{args}}

orchid-adb-status:
	./hosts/orchid/scripts/adb-auto-enable-trial.sh api-status

orchid-adb-switch:
	./hosts/orchid/scripts/adb-auto-enable-trial.sh switch

orchid-adb-pair port code:
	./hosts/orchid/scripts/adb-auto-enable-trial.sh pair {{quote(port)}} {{quote(code)}}

orchid-adb-smoke:
	./hosts/orchid/scripts/adb-auto-enable-trial.sh smoke

orchid-adb-logs:
	./hosts/orchid/scripts/adb-auto-enable-trial.sh logs

# ── Restic ──────────────────────────────────────────────────────────
poppy-restic-status:
	ssh root@poppy 'RESTIC_PASSWORD="$(grep ^RESTIC_PASSWORD= /root/.config/restic/env | tr -d "\047" | cut -d= -f2)" && export RESTIC_PASSWORD && echo "=== Snapshots ===" && for repo in garage memos inspiration imagia brand oss twenty; do echo "--- $repo ---" && timeout 60 restic snapshots --repo "rclone:gdrive_capsule:$repo" 2>&1 | tail -5; done && echo "" && echo "=== Timers ===" && systemctl list-timers --all | grep restic'

poppy-restic-backup app:
	ssh root@poppy 'RESTIC_PASSWORD="$(grep ^RESTIC_PASSWORD= /root/.config/restic/env | tr -d "\047" | cut -d= -f2)" && export RESTIC_PASSWORD && bash /root/apps/restic/{{app}}-restic-backup.sh'

poppy-restic-restore app='memos':
	ssh -t root@poppy "RESTIC_PASSWORD=\"\$(grep '^RESTIC_PASSWORD=' /root/.config/restic/env | tr -d \"\\047\" | cut -d= -f2)\" && export RESTIC_PASSWORD && bash /root/apps/restic/restic-restore.sh {{app}}"

# Génère les fichiers de secrets depuis 1Password (jamais versionnés)
env:
    #!/usr/bin/env bash
    set -euo pipefail
    # Service account 1Password "agents" (Trousseau) : sans app ni Touch ID ; sinon repli sur l'app
    if t="$(/usr/bin/security find-generic-password -s op-service-account -a agents -w 2>/dev/null)"; then export OP_SERVICE_ACCOUNT_TOKEN="$t"; fi
    gen() { op inject --account my.1password.eu --force -i "$1" -o "$2" >/dev/null && chmod 600 "$2" && echo "✅ $2"; }
    gen hosts/marigold/backups/marigold-essentials/.env.tpl hosts/marigold/backups/marigold-essentials/.env
    gen hosts/marigold/backups/marigold-essentials/.env.password.tpl hosts/marigold/backups/marigold-essentials/.env.password
    gen hosts/orchid/.secrets/android.env.tpl hosts/orchid/.secrets/android.env
