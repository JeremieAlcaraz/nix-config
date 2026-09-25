# Browser Host private publication certification — 2026-09-25

Infra issue: #810

## Published services

| Service | TailVIP | Result |
| --- | --- | --- |
| `svc:browser` | `192.0.2.20` | valid tailnet TLS, KasmVNC returns authenticated `401` challenge |
| `svc:browser-broker` | `192.0.2.20` | valid tailnet TLS, `/health` returns `200` |

Both services are advertised by Browallia. No Funnel is configured.

## Layered authorization proofs

- Marigold (`192.0.2.20`) reaches the Broker service.
- Petunia (`192.0.2.20`) reaches `/health` with `200`.
- Jonquil (`192.0.2.20`) times out at the Broker TailVIP as required by the ACL.
- `/v1/` without a bearer token returns `401`.
- `/v1/` with the root-owned Marigold token returns `200` and advertises zero active capabilities.
- The GUI requires its independent KasmVNC Basic credential.

## Browser boundary

- KasmVNC: `127.0.0.1:8443` only.
- Browser Broker: `127.0.0.1:7333` only.
- Chrome DevTools: `127.0.0.1:9222` only.
- Direct TCP access to Browallia Tailnet IP port 9222 fails.
- Serve exposes only HTTPS port 443 for the two declared service VIPs.

## Reboot and visual proof

A graceful VM reboot restored the GUI, Browser Broker and both Tailscale service advertisements. All base, GUI, Broker and publication checks passed afterward.

A fresh 1920×1080 capture of display `:0` was reviewed after reboot. It shows the persistent maximized, non-kiosk Chrome window and contains no authenticated content:

```text
/tmp/browallia-browser-publication.png
sha256: 48b0aaf40e8b0fd4636148f398bb416729dd4e81744f4636c12a4fad33de0975
```

## Recovery observation

The first service advertisements briefly reported pending approval while the new auto-approver policy propagated. A bounded `drain → advertise → serve` recovery, documented by the repository golden path, converged both services to `Available within your tailnet`.
