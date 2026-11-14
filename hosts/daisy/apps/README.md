# Daisy apps

This directory now contains compatibility helpers and templates only. Every named Daisy guest owns its declaration under `hosts/<flower>/services/<app>/`.

The canonical scaffold and shared helpers live under `ops/proxmox/lxc-app-host/`; the commands below remain compatibility entrypoints. Their app→host ownership is derived from first-class inventories by `scripts/inventory/derive-daisy-guest-index.py`.

## Policy

- One important app/service = one dedicated LXC CT.
- Do not run app workloads directly on the `daisy` PVE host.
- Prefer `process-compose` inside the CT when possible.
- Use Podman or nerdctl only when already declared or technically required.
- Keep accepted containerized exceptions documented in `docs/reference/containerized-runtime-exceptions.md`.
- Publish Tailscale services only through the repo golden path.

## Fail-closed ownership

```bash
just daisy-guest-index
```

The resolver only indexes active `proxmox-lxc` inventories whose hypervisor is Daisy. A wrong explicit host, missing workload, absent source path, or duplicate workload owner is rejected before any SSH, SCP, rsync, secret decryption, or runtime mutation.

## Commands

Create or plan a first-class local host scaffold through the compatibility alias:

```bash
just daisy-app-new <app> <port> <host> <ctid>
just daisy-app-new <app> <port> <host> <ctid> apply
```

The historical two-argument form now prints migration guidance and never creates `hosts/daisy/apps/<app>`.

## Compatibility window

The `daisy-app-new`, `daisy-app-check`, `daisy-app-apply`, `daisy-app-logs`, `daisy-app-restic-install` and `daisy-app-restic-status` aliases remain supported through **2026-10-31**. Their contract is covered by `just inventory-guardrails`.

Removal requires a separate issue proving there is no active caller, canonical host commands are documented, two consecutive audits need no fallback, and rollback is reviewed. This directory must continue to contain only `README.md`, `_shared/` and `_template/`; no named guest declaration may return here.

Check a declaration or remote CT:

```bash
just daisy-app-check <app>
just daisy-app-check <app> <ct-host>
```

Dry-run/apply app files to an already-created CT:

```bash
just daisy-app-apply <app>
just daisy-app-apply <app> <ct-host> apply
```

Dry-run/apply a Tailscale service:

```bash
just daisy-service-add <service> <ct-host> <port>
just daisy-service-add <service> <ct-host> <port> apply
```

## Restored apps

| App | CT | Public service | Status |
| --- | --- | --- | --- |
| Garage | `lotus` | `svc:s3` / `https://host.tailnet.example/` | promoted to `hosts/lotus/` |
| Memos | `violet` | `svc:memos` / `https://host.tailnet.example/` | promoted to `hosts/violet/` |
| Inspiration | `zinnia` | `svc:inspiration` / `https://host.tailnet.example/` | promoted to `hosts/zinnia/` |
| Imagia | `dahlia` | `svc:imagia` / `https://host.tailnet.example/` | promoted to `hosts/dahlia/` |
| Brand | `peony` | `svc:brand` / `https://host.tailnet.example/` | promoted to `hosts/peony/` |
| Dashboard | `freesia` | `svc:dashboard` / `https://host.tailnet.example/` | promoted to `hosts/freesia/` |
| Twenty | `gardenia` | `svc:twenty` / `https://host.tailnet.example/` | promoted to `hosts/gardenia/`; intentionally paused |
| OSS Observatory | `cosmos` | `svc:oss` / `https://host.tailnet.example/` | promoted to `hosts/cosmos/` |
| Content | `azalea` | `svc:content` / `https://host.tailnet.example/` | promoted to `hosts/azalea/` |
| Documents | `lily` | `svc:documents` / `https://host.tailnet.example/` | promoted to `hosts/lily/` |
| cal-worker | `primrose` | none — outbound Calendar worker | promoted to `hosts/primrose/` |
| MimiFit | `anemone` | none — private PocketBase host not deployed yet | promoted to `hosts/anemone/` |

Anemone was the first host-centric migration pilot. All named Daisy application guests are now canonical under their own `hosts/<flower>/` directory, including the stateful/containerized exceptions Lotus, Freesia, and Gardenia. This Daisy index keeps only the operational overview and compatibility commands.

## Template

`_template/` is a compatibility path pointing to the canonical service template under `ops/proxmox/lxc-app-host/templates/service/`.
