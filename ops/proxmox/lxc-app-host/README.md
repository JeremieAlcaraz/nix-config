# Reusable LXC application host tooling

This directory is the repository-neutral home for scaffolding and moving dedicated application LXC declarations.

It replaces Daisy-specific templates as the canonical source while keeping the historical Daisy entrypoints compatible during migration. Agents should follow `~/code/agents/skills/infra-host-inventory/SKILL.md` rather than inventing another flow.

## Safety contract

- All commands default to dry-run or local checks.
- `scaffold.sh --mode apply` only creates local repository files.
- `migrate-daisy-app.sh --mode apply` only moves local repository files.
- Generated provision/apply scripts refuse mutation until their host-specific implementation is reviewed.
- `provision-host.sh`, `runtime-file.sh` and `restic-setup.sh` are explicit runtime entrypoints: their dry-runs open no remote connection, while `apply` may mutate only the named CT after the operator reviews the plan.
- Generated runtime checks fail until a real read-only check is implemented.
- Destruction is intentionally absent.

## Plan a new durable host

Use the read-only planner before scaffolding. Daisy is the default durable target; pass another hypervisor only when the user explicitly requests it.

```bash
just lxc-host-new amaryllis example-api 8080
```

The planner checks Git, Proxmox and Tailscale for name/CTID collisions, verifies the pinned OS template on the target node, and prints three separate phases: repository dry-run, repository apply, and the runtime command that remains blocked until the declaration is committed and explicitly approved. Notion is queried separately through the `notion-cli` workflow; a machine title snapshot can be supplied to the planner with `--notion-file`.

The planner never creates a CT, writes Git files, authenticates Tailscale, mutates Notion or deploys an application. Temporary/ephemeral CTs use the global `create-temp-lxc` skill with the existing provider in OS-template mode and a single-use Tailscale auth key, without relying on the old CT-template key. The durable project skill lives at `.pi/skills/infra-create-lxc-host/SKILL.md` and is discovered when Pi starts at the infra repository root. The technical provider and runtime entrypoints remain unchanged.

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
├── capabilities.yaml   # choix incomplet ; aucune installation implicite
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

Le scaffold ne crée aucun dossier `agents/`. Choisir les capacités locales ou un accompagnement partagé dans `capabilities.yaml`, puis utiliser le [contrat capacités/agents](../../remote-workspace/README.md). Un workload `code_source: remote` ne sélectionne pas implicitement un moteur d'agent.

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

## Durable creation sequence

1. Run `just lxc-host-new` and review all collision sources.
2. Query Notion Machines read-only and rerun the planner with a title snapshot when available.
3. Run the rendered scaffold dry-run.
4. Apply the repository scaffold locally and replace every generated placeholder with host-specific logic.
5. Validate inventory, skeleton, secrets, backup and read-only checks.
6. Commit and push the declaration.
7. Stop and request explicit runtime approval.
8. Run the rendered `LXC_TAILSCALE_AUTHKEY_FILE=... just host-provision <host> apply` command only after approval.
9. Keep application deployment, restore, Tailscale VIP/publication and Notion mutation separate.

## Generic host entrypoints

Generated inventories use stable targets:

```bash
just host-provision <host>
just host-apply <host>
just host-check <host>
```

Provision and apply scripts receive `dry-run` by default. Apply must be passed explicitly after the generated safe placeholders are replaced.

Implemented Daisy hosts delegate provisioning to `provision-host.sh`. It reads the v1 inventory, offers a remote read-only `check` mode, creates a missing CT from the declared node-local `os_template` through `pve-ct-provider`, verifies immutable boundaries before convergence, and refuses unsafe rootfs/network/unprivileged drift. A missing CT requires `LXC_TAILSCALE_AUTHKEY_FILE`; the key is passed by file and never printed.

Host apply wrappers may use:

- `runtime-file.sh` with `HOST_RUNTIME_ENV_FILE` for atomic, preserve-by-default CT-local environment files;
- `restic-setup.sh` with `HOST_RESTIC_PASSWORD_FILE` to converge the pinned rclone configuration, Restic password, service and timer from `backup/config.yaml`.

The scaffold creates only a safe host-local `.yaml.example`. Create the real encrypted manifest with SOPS under `hosts/<host>/secrets/` and update the inventory only when secrets become required.

## Crocus production lifecycle flags

The reviewed production scope uses a dedicated fail-closed helper for `onboot` and `protection` only:

```bash
just lxc-lifecycle-flags calendula dry-run
just lxc-lifecycle-flags calendula check
just lxc-lifecycle-flags calendula apply calendula
```

Dry-run is offline, check is remote read-only, and apply requires the exact host confirmation. Before mutation, the helper records config/status evidence under `~/.local/state/infra/lxc-lifecycle-flags/`, prints its SHA-256 and emits an exact rollback command. It verifies that no configuration outside the two flags changed and that status/uptime prove no implicit restart.

The scope is restricted to Calendula, Camellia, Clover, Bellflower, Fuchsia, Larkspur and Carnation. Aster, Hyacinth, Seedling and Foxglove cannot be targeted through this helper.

## Shared runtime helpers

`shared/wait-tailscale-dns.sh` is the canonical source for the CT-local DNS preflight helper. Existing Daisy packaging scripts sync this canonical directory to `/opt/daisy-apps/_shared/` so current service unit paths remain unchanged.
