# Browallia GUI certification — 2026-09-24

Infra issue: #804

## Certified runtime

| Component | Result |
| --- | --- |
| Debian | 12 Bookworm |
| Xfce | 4.18 |
| Google Chrome Stable | 154.0.8037.57-1 |
| KasmVNC | 1.5.0-1, Bookworm amd64 package SHA-256 verified |
| Display | `:0`, 1920×1080, 24-bit |
| KasmVNC | HTTPS Basic auth on `127.0.0.1:8443` only |
| CDP | `127.0.0.1:9222` only |
| Chrome profile | `/var/lib/browser-platform/profiles/scraping` |
| Linux identity | locked `browser` account |
| Supervisor | enabled `browser-gui.service` |

## Runtime proofs

- KasmVNC rejects anonymous HTTP with `401` and accepts the root-owned viewer credential with `200`.
- The KasmVNC and CDP listeners are loopback-only; no wildcard listener exists on ports 8443 or 9222.
- Xfce, D-Bus, GNOME keyring, KasmVNC and Chrome run in the same supervised service cgroup.
- GNOME keyring passed a store, lookup and cleanup smoke test through the live desktop D-Bus session.
- Chrome exposes the expected DevTools version endpoint and a maximized graphical window.
- A marker tab survived a complete `browser-gui.service` restart with a changed Chrome PID.
- A graceful VM reboot restored QEMU Guest Agent, Tailscale, KasmVNC, Xfce, keyring, Chrome and CDP automatically.
- No failed systemd units remained after reboot.
- `tailscale serve status --json` returned `{}`; publication remains outside this issue.

## Visual proof

A 1920×1080 screenshot was captured from display `:0` after reboot and reviewed. It shows a maximized, non-kiosk Google Chrome window inside Xfce. The artifact remained outside Git:

```text
/tmp/browallia-chrome-gui-final.png
sha256: 168d5aded4c09407b23be572ca006ae3ea2069d4f93d4534d3cfa602cc27a433
```

No cookies, credentials or authenticated page content appear in the proof.

## Clipboard policy

KasmVNC enforces server-side settings that clients cannot override:

- client-to-server and server-to-client enabled;
- 1 MiB maximum per transaction;
- primary-selection sharing disabled;
- image MIME type excluded;
- clipboard content logging disabled.

## Validation commands

```bash
./hosts/browallia/services/browser-platform/gui/apply.sh dry-run
./hosts/browallia/services/browser-platform/gui/check.sh
shellcheck hosts/browallia/services/browser-platform/gui/{apply,check,remote-apply}.sh \
  hosts/browallia/services/browser-platform/gui/scripts/*.sh
just inventory-validate --strict
just inventory-schema-check
just fleet-index-check
```

The host-profile guardrail still reports the three unrelated, pre-existing undeclared service directories documented by the repository: Azalea `content`, Bluebell `content-dev`, and Marigold `content-dev-sync`. Browallia itself passes its skeleton and strict inventory checks.

## Deferred boundaries

- Canonical `https://host.tailnet.example`, Tailscale Serve and ACLs: infra #810.
- Browser Broker and leases: infra #805 onward.
- Authenticated scraping profile migration: later migration and backup stories.
- Backup and isolated restore proof: infra #813.
