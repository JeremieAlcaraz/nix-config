# Notion Machines reconciliation — 2026-07-22

Issue: #594

## Boundary

Git remains the source of truth for the 41 first-class hosts. Notion Machines is now a one-way, human-readable projection keyed by stable page IDs stored under `spec.notion.page_id`.

The operation queried and updated only the Notion Machines data source `1a845368-aa31-80b3-b5bc-000bfbde5938` and the corresponding inventory bindings. It did not change Proxmox, Tailscale, host identities, applications, services, data, secrets, backups or Nix state.

No Notion page was deleted, archived, moved to trash, re-parented or reused for a different machine.

## Initial state

- Git hosts: 41
- Notion Machines pages: 41
- Inventories with stable page IDs: 11
- Inventories without stable page IDs: 30
- Existing pages matched safely by canonical title: 28
- Missing canonical pages: Snowdrop and Tulip
- Legacy template pages already pinned by stable ID: Edelweiss and Verbena
- Orphan pages: `iphone-12` and `rhizanthella`

The bootstrap matcher strips presentation emoji only while finding an unbound exact canonical title. Once an inventory has a page ID, title matching is never used as identity again.

## Managed projection

The synchronizer owns only these Notion properties:

- `name`
- `description`
- `environment`
- `status`
- `type`
- `nature`
- `architecture`
- `size_disk`
- `vmid`
- `tags`
- `parent`

IP addresses, Tailscale observations, application/service relations, roles, folders, SOPs, packages, checkpoints and page content remain unmanaged and untouched.

Lifecycle and kind mappings are versioned in `scripts/inventory/notion-machines-config.json`. Important corrections include:

- Bellflower VMID 116;
- Carnation VMID 119;
- all production LXC pages typed `container:lxc`;
- Seedling typed `container:lxc-template`;
- Edelweiss and Verbena typed `vm:template`, renamed from the two `nixos-minimal-iso` pages and bound to VMIDs 101 and 104;
- canonical bare host titles without status emoji;
- Git-owned parent relations and lifecycle status.

## Safety workflow

```bash
just inventory-notion-check
just inventory-notion-sync
just inventory-notion-sync apply 'Machines:<plan-hash>'
```

`check` and the default sync mode are read-only. Apply recomputes the live plan and refuses a stale confirmation hash. It records mode-0600 evidence under `~/.local/state/infra/notion-machines/` before any write.

The implementation has no delete/archive/trash operation. Orphans are report-only and do not make `check` fail.

## Rollback

Every update evidence records the previous values of the managed properties. A rollback is a reviewed PATCH of only those recorded properties followed by `inventory-notion-check`; it never deletes the newly created Snowdrop or Tulip pages. Because page IDs are now stable Git identity, reverting repository bindings or repurposing a page is not implicit and requires a separate reviewed decision.

For ordinary future drift, the preferred recovery is to fix the Git inventory and rerun the one-way synchronizer rather than editing Notion as an alternative source of truth.

## Pilot

Bellflower was used as the single-page pilot:

- plan hash: `92d7dda3c378bfab`;
- evidence SHA-256: `ab0b1c4118142c3736a2a4d89f8e3332c944b2dcc5e3d1d04490f09fb3c13d3f`;
- VMID corrected to 116;
- page bound to `39845368-aa31-81dd-8f11-d5b31c50bd5c`;
- unmanaged `services` and relation properties preserved;
- immediate second check reported zero Bellflower operations.

## Fleet apply

After the pilot, the reviewed full plan was:

- plan hash: `db7dfaaf30c1ca0e`;
- inventory bindings: 29 remaining;
- pages created: 2;
- existing pages updated: 38;
- orphans reported: 2;
- evidence SHA-256: `868beaa411257a183e4dbd71341b07252e9944b7f0fac8b836e9c91b3ed71347`.

Created stable pages:

| Host | Page ID |
| --- | --- |
| Snowdrop | `3a545368-aa31-818f-b38c-f7c3605328f4` |
| Tulip | `3a545368-aa31-81f7-94e6-f06a6f0acc9e` |

The Machines data source applies presentation emoji asynchronously to newly created pages. A second reviewed plan corrected only the two generated titles back to their canonical bare names:

- plan hash: `a3d55270ac87b55d`;
- evidence SHA-256: `6dbac3e626b194694147aeb567dd90f75e79b00f68109fdb668e5b0f879bd361`.

## Orphans preserved

| Page | Page ID | Result |
| --- | --- | --- |
| `iphone-12 🔴` | `1f045368-aa31-8014-bbac-f75d55055214` | reported, unchanged |
| `rhizanthella 🟢` | `2f145368-aa31-8012-86a9-ec701d3a3e98` | reported, unchanged |

Their `last_edited_time` values remained identical before and after the fleet apply. Both remain outside trash and unarchived. Any future archival decision requires a separate explicit issue.

## Final state

- Git hosts: 41
- Canonical Notion host pages: 41
- Stable inventory bindings: 41
- Report-only orphan pages: 2
- Total Machines pages: 43
- Pages in trash: 0
- Pending creates: 0
- Pending updates: 0
- Pending bindings: 0

The second full `inventory-notion-check` passed with plan hash `77e757cc8dce1173`; only the two unchanged orphans remain in the report.
