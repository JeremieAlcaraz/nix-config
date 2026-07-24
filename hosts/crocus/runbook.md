# Crocus — runbook Proxmox HTTPS via Tailscale Serve

`crocus` est un node Proxmox accessible sur le tailnet. L'UI Proxmox écoute localement en HTTPS sur `127.0.0.1:8006` avec le certificat Proxmox autosigné. Pour éviter les alertes navigateur, Tailscale Serve publie l'UI sur le hostname MagicDNS de la machine avec un certificat valide.

## URL canonique

```text
https://host.tailnet.example/
```

Fallback direct Proxmox, utile en cas de rollback ou diagnostic :

```text
https://host.tailnet.example:8006
```

Le fallback peut encore afficher une alerte de certificat autosigné; c'est attendu.

## Configuration active

```bash
tailscale serve --yes --bg --https=443 https+insecure://127.0.0.1:8006
```

Flux :

```text
Navigateur
  -> https://host.tailnet.example/
  -> Tailscale Serve :443 avec certificat Tailscale/Let's Encrypt valide
  -> backend local Proxmox https://127.0.0.1:8006
```

`https+insecure` ne concerne que la connexion locale entre Tailscale Serve et Proxmox: Tailscale ignore le certificat autosigné du backend local. Côté navigateur, le certificat présenté est valide.

Cette configuration reste privée au tailnet. Ne pas utiliser Tailscale Funnel pour cette UI d'administration.

## Commandes depuis le repo

Depuis `~/code/infra` :

```bash
just crocus-proxmox-serve
just crocus-proxmox-serve-status
```

Rollback :

```bash
just crocus-proxmox-serve-off
```

## Commandes manuelles équivalentes

Activer / réappliquer :

```bash
ssh crocus 'tailscale serve --yes --bg --https=443 https+insecure://127.0.0.1:8006'
```

Vérifier :

```bash
ssh crocus 'tailscale serve status --json'
curl -s -o /dev/null -w 'http=%{http_code} verify=%{ssl_verify_result}\n' https://host.tailnet.example/
```

Vérifier le certificat :

```bash
echo | openssl s_client -servername host.tailnet.example -connect host.tailnet.example:443 2>/dev/null \
  | openssl x509 -noout -issuer -subject -dates
```

Désactiver :

```bash
ssh crocus 'tailscale serve --https=443 off'
```

## Validation attendue

- `https://host.tailnet.example/` retourne HTTP 200.
- Le certificat est valide pour `host.tailnet.example`.
- Le navigateur n'affiche pas d'alerte "Not secure".
- Le login Proxmox fonctionne.
- L'accès fallback `:8006` reste disponible.
- `tailscale serve status --json` montre `/ -> https+insecure://127.0.0.1:8006` sur `host.tailnet.example:443`.

## État validé

Le 2026-05-09 :

- `tailscale serve status --json` OK sur `crocus`.
- `curl https://host.tailnet.example/` retourne HTTP 200 avec vérification TLS OK.
- Certificat Let's Encrypt valide pour `CN=host.tailnet.example`.

## Monitoring backups des CT Crocus

Le collecteur `crocus-backup-status-metrics` publie l'état des six backups workload (Calendula, Clover, Bellflower, Fuchsia, Larkspur, Carnation) dans le textfile Node Exporter du node, scrapé par VictoriaMetrics sur Myosotis.

- inventaire dérivé : `hosts/crocus/generated/backup-inventory.tsv`, installé sur `/etc/crocus/backup-inventory.tsv` ;
- collecteur : `/usr/local/sbin/crocus-backup-status-metrics`, cadencé toutes les 5 minutes ;
- métriques : `crocus_backup_timer_active`, `crocus_backup_service_failed`, `crocus_backup_timer_last_trigger_seconds`, `crocus_backup_check_success`, `crocus_backup_status_collector_last_run_seconds` ;
- lecture seule : le collecteur n'exécute que `pct status` et `pct exec ... systemctl show/is-active/is-failed`.

Depuis le repo :

```bash
just crocus-backup-metrics-test
just crocus-backup-metrics-install dry-run
just crocus-backup-metrics-install apply
```

Vérifier :

```bash
ssh crocus 'systemctl status crocus-backup-status-metrics.timer --no-pager'
ssh crocus 'curl -fsS http://127.0.0.1:9100/metrics | grep -c "^crocus_backup_timer_active"'
```

Les alertes Grafana `crocus-backup-noncompliant`, `crocus-backup-stale` et `crocus-backup-collector-stale` (Myosotis) couvrent l'échec, la staleness >36h et le silence du collecteur; le rapport hebdomadaire inclut une section « Backups récents — Crocus ».
