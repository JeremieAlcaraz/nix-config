# foxglove

`foxglove` is CT `109` on `crocus`; its legacy name was `surrealdb-poc`.

## Why it exists

It was created as a SurrealDB proof of concept. The user wants to test SurrealDB later, but not now, so the CT is intentionally kept as a stopped archive candidate instead of being deleted or made production-like.

## Current decision

- Lifecycle: `archived-poc`.
- State: stopped.
- Data: retained in place for a future explicit test task.
- Service: not declarativized, not enabled, not started from this repo.

## Guardrails

Do not start CT `109` or `surrealdb.service` casually. Before any future test, create a dedicated task that defines:

- temporary credentials replacing the historical weak `root/root` setup;
- network exposure policy, preferably local-only until hardened;
- backup/export plan for `/var/lib/surrealdb/data.db`;
- teardown or promotion criteria after the test.

## Scope

This directory records identity, archive status, known runtime paths and safety constraints. It does not rebuild, start, expose or operate SurrealDB.

## Safe commands

```bash
ssh crocus 'pct status 109; pct config 109 | grep -E "^(hostname|rootfs|parent|net0):"'
just crocus-lxc-check
```
