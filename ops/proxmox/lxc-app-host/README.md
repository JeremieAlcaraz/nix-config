# Reusable LXC application host tooling

This directory is the repository-neutral home for scaffolding and moving dedicated application LXC declarations.

It replaces Daisy-specific templates as the canonical source while keeping the historical Daisy entrypoints compatible during migration. Agents should follow `~/code/agents/skills/infra-host-inventory/SKILL.md` rather than inventing another flow.

## Safety contract

- All commands default to dry-run or local checks.
- `scaffold.sh --mode apply` only creates local repository files.
- `migrate-daisy-app.sh --mode apply` only moves local repository files.
- No command here connects to Proxmox, Tailscale, SSH, systemd or an application service.
- Generated provision/apply scripts refuse mutation until their host-specific implementation is reviewed.
- Generated runtime checks fail until a real read-only check is implemented.
- Destruction is intentionally absent.

## Scaffold a new first-class host

Plan only:

```bash
just lxc-host-scaffold anemone mimifit 132 daisy 8090
```

Create local files explicitly:

```bash
just lxc-host-scaffold anemone mimifit 132 daisy 8090 apply
```

The target layout is:

```text
hosts/anemone/
├── inventory.yaml
├── README.md
├── runbook.md
├── scripts/
│   ├── provision.sh
│   ├── apply.sh
│   └── check.sh
├── secrets/
│   └── anemone.yaml.example
└── services/
    └── mimifit/
```

For migration of an existing Daisy app, use service mode `empty` so the move can populate `services/<app>`:

```bash
just lxc-host-scaffold anemone mimifit 132 daisy 8090 apply empty
```

## Move an existing Daisy declaration

Plan only:

```bash
just lxc-host-migrate-daisy-app anemone mimifit
```

Apply the local `git mv` explicitly:

```bash
just lxc-host-migrate-daisy-app anemone mimifit apply
```

The move helper refuses to overwrite a target and refuses known runtime secret filenames. It does not rewrite references automatically; path changes remain visible review work.

## Check a scaffold

Local shape and schema:

```bash
just lxc-host-layout-check anemone
```

Include full repository relationships:

```bash
just lxc-host-layout-check anemone full
```

## Generic host entrypoints

Generated inventories use stable targets:

```bash
just host-provision <host>
just host-apply <host>
just host-check <host>
```

Provision and apply scripts receive `dry-run` by default. Apply must be passed explicitly after the generated safe placeholders are replaced.

The scaffold creates only a safe host-local `.yaml.example`. Create the real encrypted manifest with SOPS under `hosts/<host>/secrets/` and update the inventory only when secrets become required.

## Shared runtime helpers

`shared/wait-tailscale-dns.sh` is the canonical source for the CT-local DNS preflight helper. Existing Daisy packaging scripts sync this canonical directory to `/opt/daisy-apps/_shared/` so current service unit paths remain unchanged.
