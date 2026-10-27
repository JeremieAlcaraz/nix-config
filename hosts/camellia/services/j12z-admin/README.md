# J12Z admin

## Reprise après démarrage

`systemd/caddy-recovery.conf` est installé par `scripts/apply.sh` sous
`/etc/systemd/system/caddy.service.d/recovery.conf`. Caddy démarre après
`tailscaled.service` et réessaie toutes les 10 secondes en cas d'échec, sans
épuiser une limite de tentatives. L'ordre systemd seul ne garantit pas que
l'adresse Tailscale soit déjà attribuée : la reprise couvre cette course au boot.

Incident du 26 octobre 2026 : Caddy avait échoué sur le bind de
`192.0.2.20:80`, avant disponibilité de l'adresse, puis était resté arrêté
avec `Restart=no`. Le correctif a été installé et Caddy relancé le 27 octobre.

Camellia hosts the J12Z administration surface behind Caddy. This directory owns the Caddyfile, certificate-alert helper and systemd declarations. Host-level apply/check entrypoints remain in `../../scripts/`.
