# Private Browser Host publication

Canonical tailnet-only services:

| URL | Backend | Network policy | Application auth |
| --- | --- | --- | --- |
| `https://host.tailnet.example` | KasmVNC `127.0.0.1:8443` | `autogroup:members` | KasmVNC Basic auth |
| `https://host.tailnet.example` | Broker `127.0.0.1:7333` | Marigold, Petunia and Jasmine | Browser Broker bearer token |

CDP remains reachable only at `127.0.0.1:9222` inside Browallia. Funnel is forbidden.

```bash
./apply.sh dry-run
BROWALLIA_CONFIRM=publish-browallia-browser ./apply.sh apply
./check.sh
```

`check.sh` validates tailnet DNS, TLS, the GUI authentication challenge, Broker health, Broker authentication challenge, exact Serve backends, loopback listeners, inaccessible remote CDP and a denied Broker request from Jonquil.

## Visual access

Open:

```text
https://host.tailnet.example
```

Retrieve the existing viewer credential directly over the administrative channel without copying it into Git or issue comments:

```bash
tailscale ssh jeremie@browallia \
  'sudo cat /etc/browser-platform/kasmvnc-viewer.env'
```

Closing the browser viewer does not stop the remote Chrome session.
