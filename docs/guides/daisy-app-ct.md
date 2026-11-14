# Créer un CT d’application sur Daisy

Issue: [#475](http://host.tailnet.example:3000/jeremiealcaraz/infra/issues/475)

## Goal

`daisy` is the preferred Proxmox VE application node. New and restored services should be modeled as small, dedicated LXC CTs instead of being installed directly on the PVE host.

This keeps the low-overhead spirit of the old `poppy` process-compose setup while adding clearer isolation, backup boundaries, and migration paths.

## Principles

1. One important app/service gets one lightweight LXC CT.
2. Keep the PVE host clean: no application runtimes directly on `daisy`.
3. Prefer `process-compose` inside CTs when it is enough.
4. Use Podman or nerdctl only when already declared or technically needed.
5. Start with small resource limits and raise only after measurement.
6. Tailscale `svc:*` publication must go through the repo golden path, never ad-hoc `tailscale serve` edits.
7. Backups and restore commands must be declared before service cutover.

## Recommended CT defaults

| Class | vCPU | RAM | Disk | Notes |
| --- | ---: | ---: | ---: | --- |
| tiny stateless service | 1 | 512 MiB | 4-8 GiB | resolver, small API, webhook |
| small app | 1 | 1 GiB | 8-16 GiB | dashboard, simple PocketBase app |
| app with local DB/files | 1-2 | 1-2 GiB | 16-32 GiB | Memos, Inspiration, Imagia |
| heavier app | 2-4 | 2-4 GiB | 32+ GiB | Twenty, build runner, search-heavy services |

These are starting points. Measure before increasing.

## Repository layout

The target layout is host-centric:

```text
hosts/<flower>/
├── inventory.yaml
├── README.md
├── runbook.md
├── scripts/
└── services/
    └── <app>/
        ├── README.md
        ├── process-compose.yml
        ├── .env.template
        ├── release.conf
        └── check.sh
```

The canonical templates and local-only migration helpers live under `ops/proxmox/lxc-app-host/`.

All named Daisy guests now own their declarations under `hosts/<flower>/services/<app>/`. Compatibility commands derive ownership from active v1 inventories through `scripts/inventory/derive-daisy-guest-index.py`; there is no hand-maintained app→host map or global directory fallback. `hosts/daisy/apps/_template/` points to the canonical service template and is not a live app.

## Canonical guest index

```bash
just daisy-guest-index
just daisy-guest-index tsv
```

Only active `proxmox-lxc` inventories with `spec.placement.hypervisor: daisy` are indexed. A mismatched explicit app/host pair and ambiguous workload ownership fail before remote access or secret handling.

## Command flow

Plan a first-class host scaffold without writing files:

```bash
just lxc-host-scaffold <host> <app> <ctid> daisy <port>
```

Create the local scaffold explicitly:

```bash
just lxc-host-scaffold <host> <app> <ctid> daisy <port> apply
```

For an existing nested Daisy declaration, create an empty service target and then plan its move:

```bash
just lxc-host-scaffold <host> <app> <ctid> daisy <port> apply empty
just lxc-host-migrate-daisy-app <host> <app>
```

All of these operations are local-only. They do not create a Proxmox CT or contact Tailscale.

The historical command remains as a first-class scaffold alias and never recreates a nested Daisy app:

```bash
just daisy-app-new <app> <port> <host> <ctid>
just daisy-app-new <app> <port> <host> <ctid> apply
```

The old two-argument form only prints guidance.

Dry-run deploy planning for an app:

```bash
just daisy-app-apply <app>
```

Apply to an already-created CT only when explicitly ready:

```bash
just daisy-app-apply <app> <ct-host> apply
```

The apply helper syncs repository declaration files only. It preserves remote `.env`, common persistent data directories such as `appdata/` and `data/`, and restic backup env/exclude files.

For native Node apps, `hosts/<ct-host>/services/<app>/release.conf` can also declare `NATIVE_NODE_RETIRED_SERVICE_UNITS` when a migration intentionally removes old no-op proxy or placeholder units. Use only basename `*.service` values, for example `old-app-proxy.service`, and never list a retired unit in `NATIVE_NODE_SERVICE_UNITS`; the native deploy helper rejects paths, non-service names, and active/retired overlap before it stops, disables, and removes matching unit files from the CT.

Check a local app declaration:

```bash
just daisy-app-check <app>
```

Check an already-created CT:

```bash
just daisy-app-check <app> <ct-host>
```

Prepare a Tailscale service change in dry-run mode:

```bash
just daisy-service-add <service> <ct-host> <port>
```

Apply a Tailscale service change only after the replacement service is live and smoke-tested:

```bash
just daisy-service-add <service> <ct-host> <port> apply
```

## Restore/cutover checklist

For each former `poppy` app:

1. Decide whether the service should be restored, retired, or postponed.
2. Create a dedicated CT and record its hostname.
3. Add the workload under `hosts/<flower>/services/<app>/` using the first-class host scaffold.
4. Restore data to the CT or rebuild from image/source.
5. Run app-local smoke checks on the CT.
6. Configure backup/restore for the CT/app.
7. Only then move the `svc:*` endpoint via `just daisy-service-add ... apply`.
8. Run an external smoke check against the Tailscale URL.
9. Document rollback.

## Explicit non-goals

- This golden path does not create Proxmox CTs automatically yet.
- It does not restore Garage or any application data.
- It does not modify `ops/tailscale/services.json` unless `apply` is explicitly requested on the service helper.
- It does not configure PBS; no temporary PBS is planned and `muscari` remains a PVE node.
