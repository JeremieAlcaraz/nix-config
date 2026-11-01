# Jasmine bounded delivery v1

Native only, NEVER execute its transport via bash/SSH/Proxmox bypass. Fixed Jasmine CT157 and existing service/profile/key; JSON plans cannot provide code/commands/hosts/secret paths. No install/migration/credential/business probes. Same stopped snapshot + isolated restore boundary, immutable new hooks stage, exact feature flags, explicit owner HTTPS finish. Rollback previous config, NEVER live DB restore.

Runner SHA256: `49ea54bcd72e0248d2d9288e83006b92bedd3b01e68bb0b10c67a48881e2c34a`

Preserves immutable helper #98 SHA `dc152f55145273d9ab6f9e956cec1cde0aae403cef62c66bbfe82d6411260113`, original60 manifest, #99 baseline72 manifest and all historical jobs/receipts. New root-owned journal under `/var/lib/mimirelation-delivery/<plan-digest>`; fixed `delivery.env` and `85-reviewed-delivery.conf`. Service receives traversal/read only on staged hooks, no journal/archive access.

`main(payload)` is the ONLY native entry. The optional host argument is offline test injection, inaccessible through the payload; extra `host`/`adapter`/shell fields refuse. Native transport calls the pinned entry with one JSON argument. Readonly preflight/status return before creating workspace/locks or reaching mutation operations. Safe step/type/static-coordinate diagnostics never print exceptions, private data or command output.

Offline tests: `python3 delivery-runner-v1.test.py` — 17 passed, including full readonly preflight with real source/stage/SQLite fixture; apply/stop/snapshot/stage/rollback/finish ordering, unknown journal, lost final receipt. Host/provider/snapshot operations are MOCKS, not real acceptance/restore certification.

Current state: LOCAL only. No execution on Jasmine, #100 remains OFF and actual original preflight fault unknown. Native initial load requires explicit user request. First prepared plan and workflow details: `~/code/agents/harness/pi/extensions/pi-mimirelation-rollout/delivery.md`.

Do not edit/repin a runner version after native execution. A supported correction needs a separately reviewed immutable runner version/pin with unchanged bounded capability; never replay an uncertain operation.
