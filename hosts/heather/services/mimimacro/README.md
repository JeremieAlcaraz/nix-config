# MimiMacro Hub POC on Heather

This is a temporary, logically isolated deployment used only to validate the complete browser-extension workflow before MimiMacro receives its own LXC.

```text
Chrome extension
  -> https://host.tailnet.example
  -> mimimacro.service on 127.0.0.1:7331
  -> https://host.tailnet.example/api/mimimacro/imports
```

Boundaries:

- dedicated `mimimacro` Unix user;
- immutable binary under `/opt/mimimacro`;
- durable state under `/var/lib/mimimacro`;
- root-only API token under `/etc/mimimacro/api-token` exposed through a systemd credential;
- no Playwright process and no AI provider;
- loopback listener published only through `svc:mimimacro`;
- MimiHome remains an external destination and owns review/canonical records.

Repository-only plans:

```bash
just mimimacro-token
just mimimacro-runtime
just mimimacro-publication
just mimimacro-infra-test
```

After the relevant separate approvals:

```bash
just mimimacro-token apply MIMIMACRO-TOKEN-HEATHER
just mimimacro-runtime apply MIMIMACRO-RUNTIME-HEATHER
just mimihome-runtime-apply apply
just mimimacro-publication apply MIMIMACRO-TAILSCALE-HEATHER
just mimimacro-runtime-check
just mimimacro-publication-check
```

The MimiHome runtime apply installs the exact HTTPS callback allowlist required by PKCE. It does not migrate PocketBase data.

If the product direction is accepted, create a first-class dedicated LXC, move `/var/lib/mimimacro` and the systemd credential through a reviewed snapshot, switch the stable Tailscale service, validate it, and remove every MimiMacro file and process from Heather.
