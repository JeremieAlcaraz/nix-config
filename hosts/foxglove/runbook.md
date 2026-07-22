# Runbook — foxglove

Foxglove is a retired SurrealDB proof of concept. Historical Crocus CTID `109` is absent and must not be recreated by routine automation.

## Expected negative contract

- lifecycle: `retired`;
- Proxmox CT configuration: absent;
- Proxmox root volume for CTID 109: absent;
- Tailscale identity containing `foxglove`: absent;
- workload: none;
- reconstruction: forbidden without a new issue and explicit user decision.

## Safe verification

```bash
ssh crocus 'test ! -e /etc/pve/lxc/109.conf'
ssh crocus 'pvesm list local-zfs --content rootdir | grep -qvE "(subvol|basevol)-109-disk"'
tailscale status --json | jq '... verify no foxglove identity ...'
```

These checks are read-only. An absent object is success for this retired host.

## Historical context

The former workload was a SurrealDB proof of concept on port 8000, with a historical data path `/var/lib/surrealdb/data.db`. No runtime object or storage remains from which that data could be restored.

See `RETIREMENT.md` for the evidence captured at final retirement.
