# Browallia graphical browser session

This module installs and supervises the persistent graphical Chrome session used by the shared browser platform.

## Runtime contract

- Xfce 4.18 on KasmVNC display `:0`;
- KasmVNC `1.5.0` pinned by SHA-256;
- Google Chrome Stable from Google's signed APT repository;
- KasmVNC HTTPS bound only to `127.0.0.1:8443`;
- Chrome DevTools bound only to `127.0.0.1:9222`;
- persistent Chrome data at `/var/lib/browser-platform/profiles/scraping`;
- viewer disconnects do not stop Chrome or the desktop;
- no Tailscale Serve, ACL, Funnel or public publication in this module.

The desktop runs as the locked Linux account `browser`. The future Browser Broker remains a separate service account and reaches CDP over loopback.

## Commands

```bash
./apply.sh dry-run
BROWALLIA_CONFIRM=apply-browallia-gui ./apply.sh apply
./check.sh
```

The apply path is idempotent. It installs a systemd service named `browser-gui.service`, disables LightDM, and leaves the VM on `multi-user.target` so KasmVNC owns the only graphical display.

## Viewer credentials

KasmVNC Basic authentication is mandatory even though the listener is loopback-only. The initial random credential is generated inside Browallia and never enters Git or agent output.

An administrator can retrieve it directly when opening the private tunnel:

```bash
tailscale ssh jeremie@browallia \
  'sudo cat /etc/browser-platform/kasmvnc-viewer.env'
```

The password file is `/var/lib/browser-platform/.kasmpasswd`. Re-running apply does not rotate either credential.

## Private pre-publication access

Before infra #810 publishes the canonical Tailscale service, use an administrative tunnel:

```bash
ssh -N -L 18443:127.0.0.1:8443 jeremie@browallia
open https://127.0.0.1:18443
```

The snakeoil certificate warning is expected only for this temporary tunnel. Infra #810 owns the canonical URL, TLS publication and minimal ACLs.

## Clipboard policy

Client-to-server and server-to-client clipboard exchange are enabled for login and operator workflows, capped at 1 MiB per transaction. Primary-selection sharing and image MIME types are disabled. Clients cannot override these server settings. Clipboard content logging is disabled.

## Secret and persistence boundaries

Runtime-only secrets:

```text
/etc/browser-platform/kasmvnc-viewer.env
/etc/browser-platform/keyring-password
/var/lib/browser-platform/.kasmpasswd
```

Persistent browser state:

```text
/var/lib/browser-platform/profiles/scraping
/var/lib/browser-platform/.local/share/keyrings
```

Issue #813 will define encrypted backup and restore. No profile from Marigold is copied during this GUI delivery.
