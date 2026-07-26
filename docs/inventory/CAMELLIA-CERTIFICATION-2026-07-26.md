# Camellia reconstruction certification — 2026-07-26

Issue: #627

Result: **PASS-NO-RESTORE**

Camellia is certified as a stateless Caddy/static frontend and API proxy. The disposable proof did not read production secret values, mutate Cloudflare DNS, request a public certificate or contact the production API through the test runtime.

## Certified path

1. validated stopped Seedling template CT106 and running production Camellia CT114;
2. full-cloned Seedling to disposable CT9114, hostname `camellia-cert`, on Crocus with Camellia's declared CPU, memory and swap shape;
3. started the clone, proved a genuine Tailscale join and recorded the device by stable API ID;
4. structurally validated that the encrypted Camellia manifest declares `cloudflare_env`, `cert_alert_env` and SOPS metadata without decrypting any secret value;
5. installed stock Caddy, Python and curl in the isolated clone;
6. deployed bootstrap static content, a localhost-only synthetic API and the tracked certification Caddyfile;
7. validated the Caddy configuration and proved `/` returned 200, `/api/health` returned 200, `/api/me/wallet` returned the expected 401, security headers were present and `/assets/` served immutable content;
8. proved production CT114's config, status and Caddy PID/state remained identical;
9. proved Seedling CT106 remained stopped and unchanged;
10. gracefully shut down and destroyed CT9114, deleted only its recorded Tailscale device and independently proved cleanup empty.

The production reconstruction defect discovered before the run was fixed in commit `e7c6d305`: `apply.sh` now sources Caddy and certificate-alert files from `services/j12z-admin/`, and xcaddy is pinned to `v0.4.6` rather than `@latest`.

## Successful approved attempt

Commit: `612e98e52c488586a8721fbe12cd73c5f213d023`

Confirmation:

```text
certify:camellia:7625b6704c0b7928
```

Ledger:

```text
~/.local/state/infra/fleet-certification/history/2026-07-26T174809+0000-camellia.json
```

All phases passed:

- `preflight`;
- `synthetic_secrets`;
- `clone`;
- `start`;
- `boot`;
- `tailscale_join`;
- `runtime_apply`;
- `health`;
- `production_immutable`;
- `source_immutable`;
- `shutdown`.

## Independent cleanup proof

After the successful run:

- the active ledger was absent;
- CTID 9114 was available cluster-wide;
- no Tailscale peer named `camellia-cert` existed;
- production CT114 remained running with digest `dde10ee53b055cdbfd1b2fcd714bf31eb396939a`;
- Seedling CT106 remained stopped with digest `2650483d1711dde2b7f8810c06ce6b94239ac6d0`;
- synthetic static content, API service, Caddy configuration and local work artifacts were absent;
- the cleanup gate archived the ledger with `status: CLEAN`.

No production restore, secret decryption, Cloudflare mutation, certificate issuance, production write, Nix command, Notion mutation, Poppy Tailscale mutation or unrelated infrastructure mutation was performed.
