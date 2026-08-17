# Wisteria historical runbook

Wisteria is retired. There is no active operational runbook, provisioning path, restore path or application procedure.

The repository retains the former implementation files as historical evidence only. Do not execute them against another host and do not recreate CTID 154 without a separate reviewed decision that first changes the inventory lifecycle.

Read-only inventory check:

```bash
just host-check wisteria
```

Expected result: the check reports that runtime verification is intentionally external because `lifecycle=retired`.

See [`RETIREMENT.md`](./RETIREMENT.md) for the final contract and absence evidence.
