# gentian

`gentian` is the LXC host for the static sites `atlas` and `journey-map`.

## Identity

- Hypervisor: `daisy`
- CTID: `167`
- Runtime: Debian 12 LXC
- Workload sources: `services/atlas/`, `services/journey-map/`

## Safe commands

```bash
just host-provision gentian
just host-apply gentian
just host-check gentian
```

Provision and apply default to dry-run. Their generated scripts deliberately refuse mutation until the host-specific implementation is completed and reviewed.

`secrets/gentian.yaml.example` is a plaintext schema with placeholders only. If secrets become required, create `secrets/gentian.yaml` explicitly with SOPS and then reference `repo://hosts/gentian/secrets/gentian.yaml` from the inventory.

See [`runbook.md`](./runbook.md).
