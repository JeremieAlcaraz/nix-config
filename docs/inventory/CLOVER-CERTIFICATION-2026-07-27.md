# Clover reconstruction certification — 2026-07-27

Issue: #627

Result: **PASS**

Clover is certified with a real isolated Restic restore and a separate synthetic CLIProxyAPI runtime bound to a fixture API key. Restored production config and provider auth state were validated offline but never loaded by the synthetic instance.

## Certified path

1. validated stopped Seedling template CT106 and running production Clover CT115;
2. full-cloned Seedling to disposable CT9115, hostname `clover-cert`, on Crocus, matching Clover's declared full-clone placement, cores and memory;
3. started the clone, proved a genuine Tailscale join and recorded the device by stable API ID;
4. downloaded the official CLIProxyAPI `v7.1.19` linux/amd64 release and verified its published SHA-256 `5f31fd131f582322013965348392799c3aa25947e8d8eea602df1643b29150a6` before installing the extracted binary into the clone;
5. read production Restic/rclone credentials once, staged them only inside CT9115, listed the real `clover-cliproxyapi` repository and restored the latest snapshot into an isolated path;
6. validated the restored state offline: manifest hashes, one valid JSON auth document, `auth/logs` absence, and a structurally valid `config.yaml` with `auth-dir` and `api-keys`;
7. never loaded the restored production API key or provider auth state into any running process; ran the verified binary under a distinct synthetic config bound to `127.0.0.1:19768` with a fixture API key and an empty auth directory;
8. proved the synthetic instance became healthy: the service was active and its `/v1/models` endpoint responded to the fixture bearer key, while the restored production auth file was proved absent from the synthetic auth directory;
9. proved production CT115's config, status and `cliproxyapi-codex.service` PID/state remained identical throughout;
10. proved Seedling CT106 remained stopped and unchanged;
11. removed the synthetic service/config, restored data, credentials and the downloaded release artifact, gracefully shut down and destroyed CT9115, deleted only its recorded Tailscale device, and independently proved every cleanup category absent.

## Confirmation handling

The token was generated once and applied on the first live attempt without failure.

## Successful approved attempt

Commit: `ccfd1af6f68986d6400480719956f7344a048de7`

Confirmation:

```text
certify:clover:374b14f3f60314ae
```

Ledger:

```text
~/.local/state/infra/fleet-certification/history/2026-07-27T074347+0000-clover.json
```

All phases passed:

- `preflight`;
- `download`;
- `clone`;
- `start`;
- `boot`;
- `tailscale_join`;
- `binary_installed`;
- `restore_credentials_staged`;
- `restore`;
- `synthetic_runtime`;
- `health`;
- `production_immutable`;
- `source_immutable`;
- `shutdown`.

## Independent cleanup proof

After the successful run:

- the active ledger was absent;
- CTID 9115 was available cluster-wide;
- no Tailscale peer named `clover-cert` existed;
- production CT115 remained running with digest `a348c4e294c57e93f0b9284c7df6a5f427db7f98`;
- Seedling CT106 remained stopped with digest `2650483d1711dde2b7f8810c06ce6b94239ac6d0`;
- restored data, backup credentials, the downloaded release archive, the synthetic service/config and local artifacts were absent;
- the cleanup gate archived the ledger with `status: CLEAN`.

No restored production API key or provider auth state was loaded by any running process. No production restore, production write, Nix command, Notion mutation, Poppy Tailscale mutation or unrelated infrastructure mutation was performed.
