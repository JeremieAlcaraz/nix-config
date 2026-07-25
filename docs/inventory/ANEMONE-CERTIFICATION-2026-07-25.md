# Anemone reconstruction certification — 2026-07-25

Issue: #627

Result: **PASS-NO-RESTORE**

Anemone is currently stateless for fleet-certification purposes: its declared MimiFit workload does not yet exist and `backup.required` is false. This row therefore certifies reconstruction, placement, guest identity, a genuine Tailscale join, production immutability and complete cleanup; there is no application dataset to restore.

## Certified path

The adapter reproduced the repository's declared Anemone provisioning path without mutating production CT132:

1. validated stopped Seedling template CT106 on Crocus;
2. full-cloned it to disposable CT9132, hostname `anemone-cert`, on Crocus `local-zfs`;
3. migrated CT9132 from Crocus to Daisy;
4. explicitly started the initially-stopped clone on Daisy;
5. proved the guest was executable and had hostname `anemone-cert`;
6. proved `tailscale status --json` reported `BackendState: Running`, `Self.Online: true` and assigned IPv4/IPv6 addresses;
7. resolved and recorded the joined Tailscale device by stable ID;
8. gracefully shut down and destroyed CT9132;
9. deleted only the recorded Tailscale device after independently re-checking its hostname;
10. independently verified that the CT, its volumes and its Tailscale identity were absent.

Production Anemone CT132 remained running throughout. Its normalized configuration before and after the test was byte-identical.

## First approved attempt: safe failure and cleanup

Commit: `7264dd843c30bd8ee0dc56fd54e118409ff39ac1`

Confirmation: `certify:anemone:6a7c3c4d073bcf36`

The first approved attempt passed preflight, clone and migration, then failed with:

```text
clone did not become executable on daisy
```

The migration itself completed successfully. The adapter had incorrectly assumed `pct migrate --restart 1` would start an initially-stopped clone. Proxmox only restarts a CT that was already running; this clone was stopped. The cleanup trap destroyed CT9132, and no Tailscale device had been created. Independent cleanup verification archived the ledger as `CLEAN`:

```text
~/.local/state/infra/fleet-certification/history/2026-07-25T142857+0000-anemone.json
```

The correction (`ed0f4cc1`) adds the explicit `pct start` already present in `hosts/anemone/scripts/provision.sh` and changes the offline fixture so migration leaves the clone stopped. Full offline guardrails passed before retry authorization.

## Successful approved attempt

Commit: `ed0f4cc10d4439cecf7e25a9441f50a3b020a5ca`

Confirmation: `certify:anemone:c83c22355043a81b`

Ledger:

```text
~/.local/state/infra/fleet-certification/history/2026-07-25T144003+0000-anemone.json
```

All recorded phases passed:

- `preflight`;
- `clone`;
- `migrate`;
- `start`;
- `boot`;
- `guest_identity`;
- `tailscale_join`;
- `shutdown`;
- `production_immutable`.

The disposable guest joined as `host.tailnet.example`, obtained both Tailscale IPv4 and IPv6 addresses, and was resolved to the stable device ID recorded in the ledger. Cleanup deleted that exact device only after hostname verification.

## Independent cleanup proof

After the successful run:

- the active ledger was absent;
- CTID 9132 was available again cluster-wide;
- no `subvol-9132-*` volume existed on Crocus or Daisy;
- no Tailscale peer named `anemone-cert` existed;
- Seedling CT106 remained stopped and unchanged as a template;
- production Anemone CT132 remained running with its original config digest;
- the cleanup gate archived the ledger with `status: CLEAN`.

No Nix command, production restore, Notion mutation, Poppy Tailscale mutation or unrelated infrastructure mutation was performed.
