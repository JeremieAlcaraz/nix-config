# Runbook — seedling

`seedling` is CT `106`, the stopped Debian LXC template on `crocus` used for Tailscale-ready clone-and-boot containers.

## Read-only inspection

Safe inspection commands:

```bash
ssh crocus 'pct status 106; pct config 106'
```

Expected high-level output:

- `status: stopped`
- `template: 1`
- `hostname: debian-ct-template-tailscale-ready` until the future rename task runs
- `rootfs: local-zfs:basevol-106-disk-0,size=100G`
- `/dev/net/tun` bind mount present
- `features: nesting=1`

Do not mount and inspect sensitive files unless the task explicitly requires it. Never display `/etc/tailscale-template/authkey`.

## Create a clone manually

Prefer the `/skill:pve-ct-provider` flow for normal provisioning. Manual commands are here only to explain the underlying Proxmox operation.

Linked clone example:

```bash
ssh crocus
NEWID=$(pvesh get /cluster/nextid)
pct clone 106 "$NEWID" --hostname <flower-name> --full 0
pct start "$NEWID"
```

Full clone example:

```bash
ssh crocus
NEWID=$(pvesh get /cluster/nextid)
pct clone 106 "$NEWID" --hostname <flower-name> --full 1 --storage local-zfs
pct start "$NEWID"
```

Use linked clones for quick disposable/test hosts. Prefer full clones for hosts intended to become durable services.

## Validate a clone

After boot:

```bash
ssh crocus 'pct exec <ctid> -- hostname; pct exec <ctid> -- tailscale status --self; pct exec <ctid> -- tailscale ip -4'
```

Then verify from the tailnet:

```bash
tailscale ssh root@<tailscale-ip-or-magicdns-name>
```

Validation checklist:

- hostname matches the target flower name;
- Tailscale self identity is the clone, not the template;
- Tailscale SSH works;
- no duplicate unexpected node remains in the tailnet;
- `/etc/machine-id` and SSH host keys are clone-specific.

## Refresh or modify the template

Only do this in a dedicated task/maintenance window.

Checklist before changing CT `106`:

1. Confirm no unrelated work depends on the current template snapshot.
2. Confirm whether existing linked clones depend on `local-zfs:basevol-106-disk-0` and its base snapshot.
3. Keep CT `106` stopped except for the shortest possible maintenance window.
4. Do not run `tailscale up --reset` or destructive Tailscale commands without an explicit plan.
5. After changes, clean transient identities before converting/refreshing the template state.
6. Validate at least one fresh clone before declaring the template healthy.

## Rotate the embedded Tailscale auth key

Rotation must avoid exposing the key value.

High-level procedure:

1. Generate a new reusable tagged auth key from the Tailscale admin flow.
2. Open a secure shell on `crocus` / CT `106` for the maintenance window.
3. Replace `/etc/tailscale-template/authkey` without printing it to terminal history or logs.
4. Ensure ownership and permissions remain restrictive, typically root-only.
5. Refresh the template/base snapshot according to the Proxmox/ZFS procedure.
6. Create a fresh test clone and validate auto-join.
7. Revoke the old auth key once the new clone path is confirmed.

Never commit the key, place it in `.env.example`, paste it into Gitea, or include it in command output.

## Safety rules

- Keep CT `106` stopped and marked as a Proxmox template unless intentionally refreshing it.
- Do not print, copy or commit `/etc/tailscale-template/authkey`.
- Do not rename/reset/re-auth Tailscale from this task; use a dedicated rename/rotation task.
- Treat template changes as high impact because linked clones may depend on the base volume/snapshot.

## Troubleshooting notes

If normal SSH is rejected with a tailnet policy error, use Tailscale SSH:

```bash
tailscale ssh root@<tailscale-ip-or-magicdns-name>
```

If a clone does not auto-join Tailscale, inspect service status without printing secrets:

```bash
ssh crocus 'pct exec <ctid> -- systemctl status tailscale-template-autojoin --no-pager; pct exec <ctid> -- journalctl -u tailscale-template-autojoin --no-pager -n 80'
```
