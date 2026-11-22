# Anemone MimiFit operations

## Services

- PocketBase: `mimifit-pocketbase.service`, `127.0.0.1:8090`, `svc:mimifit-pocketbase`.
- Pi Web assistant: `mimifit-pi-web.service`, `127.0.0.1:8093`, `svc:mimifit-assistant`.
- Static Web: `caddy.service`, `127.0.0.1:8092`, `svc:mimifit-web`.
- Telegram: `pi-telegram-channel.service`, one poller plus one isolated MimiFit worker.

Public tailnet URLs:

- `https://host.tailnet.example/`
- `https://host.tailnet.example/`
- `https://host.tailnet.example/`

All application listeners remain loopback-only. Never use `tailscale serve reset` or `tailscale up --reset`.

## Deployment

Review dry-runs:

```bash
just anemone-apply
just anemone-pi-web-stage
just anemone-pi-web-apply
just anemone-web-apply
```

PocketBase deployment and migration remain behind the existing fresh encrypted backup gate. Pi Web staging builds one exact MimiFit commit, locked dependencies and checksum-pinned Node runtime while the current service stays active. Stage/apply/rollback share one host lock and refuse to overwrite armed recovery evidence. The confirmation-gated apply atomically switches the release and configuration, preserves Web Pi session state in place, validates local and public health, and restores the previous release on failure. PocketBase, Caddy and Telegram PIDs must remain unchanged.

If an operator process is interrupted while `/opt/mimifit-pi-web/.update-rollback` remains armed, do not stage another candidate. Restore explicitly with `just anemone-pi-web-apply rollback MIMIFIT-PI-WEB-PRODUCTION-UPDATE`; if restoration fails, keep the evidence and inspect the service before any further mutation.

The Web deploy builds one exact source commit with production PocketBase and assistant URLs, atomically switches `/opt/mimifit-web/current`, validates Caddy and rolls back that symlink on failure.

## Verification

```bash
just anemone-pi-web-check
just anemone-pi-web-smoke apply MIMIFIT-PI-WEB-LIVE-SMOKE
just anemone-pi-telegram-check
just anemone-web-check
just anemone-check
```

Expected assistant health:

```json
{"status":"ok","runtime":"pi","canonicalWritesAllowed":false}
```

The live smoke has no confirmation route. It authenticates one owner, queries bounded data, creates a temporary proposal, proves zero canonical writes, rejects it in a separate turn and verifies idempotent replay.

## Diagnostics

```bash
tailscale ssh root@anemone 'systemctl status mimifit-pi-web.service --no-pager'
tailscale ssh root@anemone 'journalctl -u mimifit-pi-web.service -n 100 --no-pager'
tailscale ssh root@anemone 'systemctl status pi-telegram-channel.service --no-pager'
tailscale ssh root@anemone 'tailscale serve get-config --all'
```

Never print credential files or environment values. Operator diagnostics must remain bounded and sanitized.

## PID 1 memory and Telegram restart incident

On 2026-09-24, Anemone reached its 2 GiB cgroup limit after systemd PID 1 grew to about 1.75 GiB while `pi-telegram-channel.service` repeatedly restarted with `LoadCredential=`. The OOM killer terminated PID 1 and stopped CT 132. This matches systemd issue [#37939](https://github.com/systemd/systemd/issues/37939), closed after Linux commit [`4a403d7`](https://github.com/torvalds/linux/commit/4a403d7aa9074f527f064ef0806aaab38d14b07c) fixed proc mount iteration.

Read-only diagnosis:

```bash
tailscale ssh root@anemone 'grep -E "^(Name|VmRSS|RssAnon):" /proc/1/status'
tailscale ssh root@anemone 'systemctl show pi-telegram-channel.service -p ActiveState -p Result -p NRestarts -p MemoryCurrent -p MemoryPeak'
tailscale ssh root@anemone 'journalctl -u pi-telegram-channel.service --since "30 minutes ago" --no-pager'
just anemone-pi-telegram-check
```

A healthy rebooted PID 1 was about 11 MiB. The production check fails at 256 MiB, leaving substantial margin before the CT limit. Myosotis also alerts at that threshold. Runtime `8acfbbe30f8a1c9fc7310b107939b255250014df` classifies transient network failures, applies address fallback and exposes `polling.consecutiveFailures`; the watchdog requires three consecutive failures before treating an idle polling loop as stale. Inspect that counter through the local health command without printing environment or credentials. Avec la politique de reprise #912, un échec déclenche une nouvelle tentative après cinq minutes. La limite systemd reste à cinq démarrages sur vingt minutes ; le sixième démarrage automatique ne peut pas arriver avant vingt-cinq minutes, donc une panne API seule ne doit plus bloquer le service. Des démarrages manuels rapprochés comptent aussi dans la limite : ne pas forcer de nouvelles tentatives en boucle. L’alerte Grafana reste prévue pour dix minutes d’indisponibilité. Conserver `LoadCredential=` et la surveillance de PID 1 ; ne pas augmenter la mémoire du CT comme contournement ni automatiser `daemon-reexec`.

If the service reaches its start limit, diagnose Telegram and DNS first, then recover deliberately:

```bash
tailscale ssh root@anemone 'systemctl status pi-telegram-channel.service --no-pager'
tailscale ssh root@anemone 'systemctl reset-failed pi-telegram-channel.service && systemctl start pi-telegram-channel.service'
just anemone-pi-telegram-check
```

Pour revenir en arrière après un changement de cette unité, restaurer la copie contrôlée de l’unité précédente, exécuter `systemctl daemon-reload`, puis vérifier et, si nécessaire, redémarrer uniquement `pi-telegram-channel.service`. Ne pas redéployer les releases ou restaurer les données pour annuler un changement de cadence.

The kernel correction belongs to Daisy and is documented in `hosts/daisy/runbook.md`. Rebooting Daisy always requires a separately approved maintenance window.

## Releases and state

```text
/opt/mimifit/current                 # PocketBase release
/var/lib/mimifit/pb_data             # canonical PocketBase state
/opt/mimifit-pi-web/current          # Pi Web immutable release
/var/lib/mimifit-pi-web/agent        # Web-only Pi sessions/profile
/opt/mimifit-web/current             # static Web release
/opt/pi-telegram-channel/current     # Telegram transport release
/var/lib/pi-telegram-channel         # Telegram-only mutable state
```

Web and Telegram state must never be merged. PocketBase data must never be cleared, reinstalled or migrated by an assistant deployment.

## Backup and restore

```bash
just anemone-backup-setup
just anemone-backup-now
just anemone-backup-check
just anemone-restore-smoke
```

A fresh successful snapshot ID is mandatory before PocketBase upgrades. Assistant and Web releases are stateless relative to canonical data and are reconstructed from pinned Git commits; only PocketBase data belongs to backup/restore.

## Tailscale recovery

If Telegram receives updates but Pi returns a model connectivity error, distinguish public transport DNS from tailnet model DNS:

```bash
tailscale ssh root@anemone 'getent hosts api.telegram.org; getent hosts host.tailnet.example; tailscale dns status'
just anemone-tailscale-dns
```

A regular `/etc/resolv.conf` containing only the LAN router indicates that dhclient or Proxmox replaced MagicDNS ownership. Repair only through the reviewed convergence command:

```bash
just anemone-tailscale-dns apply ANEMONE-TAILSCALE-DNS-CONVERGE
just anemone-pi-telegram-check
```

The command installs Debian `resolvconf`, preserves a root-only copy of the previous resolver, creates Proxmox's documented `/etc/.pve-ignore.resolv.conf` guard, restarts only local `tailscaled`, waits for Tailscale SSH to return, and proves application PID boundaries did not change. Do not hard-code Clover's TailVIP or edit `/etc/resolv.conf` directly.

### Publications Tailscale MimiFit

La configuration Serve et l'annonce au control plane sont deux états distincts. Après un redémarrage de `tailscaled`, `tailscale serve status --json` peut encore montrer les proxies locaux alors que `tailscale serve get-config --all` contient `"advertised": false`. Dans cet état, les backends loopback restent sains mais les VIP n'ont aucun hôte actif et `tailscale ping` répond `no matching peer`.

Le service systemd `anemone-tailscale-service-host.service` réconcilie les trois publications au boot et à chaque redémarrage de `tailscaled`. Sa liste est générée exclusivement depuis `ops/tailscale/services.json`. Il attend Tailscale et les backends locaux, réexécute les commandes ciblées `tailscale serve advertise` puis `tailscale serve --service=...`, et refuse tout état contenant explicitement `advertised == false` (l'état actif par défaut omet ce champ). Il ne draine pas les connexions, ne réinitialise aucune configuration et préserve les autres services Serve.

Préparer et déployer ce garde-fou :

```bash
just anemone-tailscale-service-host
just anemone-tailscale-service-host apply ANEMONE-TAILSCALE-SERVICE-HOST
```

Pour restaurer une annonce absente, utiliser ensuite uniquement le golden path ciblé :

```bash
just ts-service-add mimifit-pocketbase root@anemone 8090 tag:newmachine
just ts-service-add mimifit-assistant root@anemone 8093 tag:newmachine
just ts-service-add mimifit-web root@anemone 8092 tag:newmachine
```

Validation :

```bash
tailscale ping -c 1 host.tailnet.example
tailscale ping -c 1 host.tailnet.example
tailscale ping -c 1 host.tailnet.example
just anemone-check
```

Pour maintenance, drainer uniquement le service nommé via `just ts-service-drain`. Ne jamais exécuter `tailscale serve reset`, réauthentifier Anemone ou modifier ses autres routes pour réparer un VIP.
