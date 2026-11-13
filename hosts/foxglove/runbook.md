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
ssh crocus 'pvesm list local-zfs --content rootdir'
tailscale status
```

Inspect the complete storage listing for `subvol-109-disk` and `basevol-109-disk`, and the Tailscale status for the historical identity. Confirm that each command succeeded before interpreting absence as a successful check. These checks are read-only.

## Historical context

The former workload was a SurrealDB proof of concept on port 8000, with a historical data path `/var/lib/surrealdb/data.db`. No runtime object or storage remains from which that data could be restored.

See `RETIREMENT.md` for the evidence captured at final retirement.
