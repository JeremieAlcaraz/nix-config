# Daisy apps

This directory contains the legacy nested declarations for applications currently running on `daisy` in dedicated lightweight LXC CTs.

New hosts use `hosts/<flower>/services/<app>/`. The canonical scaffold and shared helpers live under `ops/proxmox/lxc-app-host/`; the commands below remain compatible until the staged migrations are complete.

## Policy

- One important app/service = one dedicated LXC CT.
- Do not run app workloads directly on the `daisy` PVE host.
- Prefer `process-compose` inside the CT when possible.
- Use Podman or nerdctl only when already declared or technically required.
- Keep accepted containerized exceptions documented in `docs/daisy/containerized-runtime-exceptions.md`.
- Publish Tailscale services only through the repo golden path.

## Commands

Create a local scaffold:

```bash
just daisy-app-new <app> <port>
```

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
| Garage | `lotus` | `svc:s3` / `https://host.tailnet.example/` | running |
| Memos | `violet` | `svc:memos` / `https://host.tailnet.example/` | promoted to `hosts/violet/` |
| Inspiration | `zinnia` | `svc:inspiration` / `https://host.tailnet.example/` | promoted to `hosts/zinnia/` |
| Imagia | `dahlia` | `svc:imagia` / `https://host.tailnet.example/` | promoted to `hosts/dahlia/` |
| Brand | `peony` | `svc:brand` / `https://host.tailnet.example/` | promoted to `hosts/peony/` |
| Dashboard | `freesia` | `svc:dashboard` / `https://host.tailnet.example/` | running |
| Twenty | `gardenia` | `svc:twenty` / `https://host.tailnet.example/` | running |
| OSS Observatory | `cosmos` | `svc:oss` / `https://host.tailnet.example/` | promoted to `hosts/cosmos/` |
| Content | `azalea` | `svc:content` / `https://host.tailnet.example/` | promoted to `hosts/azalea/` |
| Documents | `lily` | `svc:documents` / `https://host.tailnet.example/` | promoted to `hosts/lily/` |
| cal-worker | `primrose` | none — outbound Calendar worker | promoted to `hosts/primrose/` |
| MimiFit | `anemone` | none — private PocketBase host not deployed yet | promoted to `hosts/anemone/` |

Anemone was the first host-centric migration pilot. The simple Daisy CT wave is now canonical under `hosts/violet/`, `hosts/zinnia/`, `hosts/dahlia/`, `hosts/peony/`, `hosts/cosmos/`, `hosts/azalea/`, `hosts/lily/`, `hosts/primrose/`, and `hosts/tulip/`. This legacy Daisy index keeps only the operational overview until the remaining stateful exceptions are promoted.

## Template

`_template/` is a compatibility path pointing to the canonical service template under `ops/proxmox/lxc-app-host/templates/service/`.
