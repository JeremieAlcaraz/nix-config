# Wisteria

`wisteria` is the retired Daisy LXC that hosted the experimental **iii observability stack** and a Pi worker running inside a nested microVM.

## Historical purpose

The proof of concept explored:

- collection of Pi execution events and traces through the `iii` engine;
- token-usage drill-downs, alerts and a trace-summary dashboard;
- remote Pi turns executed by an `iii-worker` microVM;
- dedicated model credentials isolated from the local Pi workstation.

It was a sandbox experiment, not a KiwiFS or production dependency.

## Final state

- Historical hypervisor: `daisy`
- Historical CTID: `154`
- Lifecycle: `retired`
- Proxmox CT: absent
- Tailscale identity: absent
- Active workloads, access, backups and secrets declared by inventory: none
- Reconstruction: forbidden unless a separate reviewed decision explicitly revives the experiment

The former scripts and workload files are isolated under `archive/` solely as historical implementation evidence. They are no longer reachable through the host management contract and must not be applied to another machine.

See [`RETIREMENT.md`](./RETIREMENT.md) for the retirement decision and runtime evidence.
