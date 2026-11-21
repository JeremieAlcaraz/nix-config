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

## Pilote de connexion Tailscale à Proxmox (#910)

**En préparation, non activé.** Crocus utilise déjà Tailscale Serve sur 443 ;
ne pas changer ce routage. L'objectif est une connexion en un clic quand la
session Proxmox a expiré, sans mot de passe, et non une connexion sans clic.

### Mise en place

1. Héberger le [workload tsidp](../campion/services/tsidp/README.md) dans
   `campion`, un LXC dédié sur Daisy, et non sur l'hyperviseur Crocus ou sur
   le serveur de builds Magnolia. Valider l'enrôlement et la récupération
   avant de configurer le realm. `tsidp` reste expérimental.
2. Vérifier l'issuer HTTPS depuis Crocus et depuis l'appareil de l'utilisateur.
   Pas de Funnel, pas de STS ni d'inscription dynamique des clients pour ce
   pilote. Limiter l'administration de `tsidp` au propriétaire ; limiter la
   connectivité au navigateur autorisé et aux nœuds Proxmox qui doivent joindre
   l'issuer. Vérifier les règles existantes : un grant restrictif n'annule pas un
   autre grant plus large. Ne pas modifier les droits de l'ensemble du tailnet
   pour compenser.
3. Enregistrer un seul client OIDC, avec le retour HTTPS exact utilisé par
   l'interface de Crocus (sans le fragment de navigation ; vérifier la valeur
   réelle). Conserver les secrets durables dans 1Password et la copie nécessaire
   au runtime sous permissions strictes. Ne pas journaliser les codes, jetons,
   secrets ni l'état de connexion.
4. Depuis une session `root@pam` conservée pour le secours, ajouter un realm
   OIDC distinct **au niveau du cluster** sans en faire le défaut. Confirmer le
   claim stable et sa valeur pour l'identité attendue ; créer uniquement le
   compte correspondant. Désactiver la création automatique et ne pas mapper de
   groupes. Décision du propriétaire (#910) : le compte
   `you@example.com@tailscale` reçoit `Administrator` sur `/`
   (équivalent pratique de `root@pam` dans l'interface), sur tout le cluster.
   `root@pam` reste le compte de secours et n'est pas lié à l'OIDC : Proxmox
   ne permet pas d'associer une identité OIDC à un compte PAM.

   État appliqué : realm `tailscale` (`openid`, issuer
   `https://host.tailnet.example`, claim `email`, scopes
   `openid email profile`, `autocreate 0`, `default 0`), client tsidp
   `proxmox-crocus`, secret dans 1Password `crocus-proxmox-tsidp-oidc-client`.

### Recette et retour arrière

- Dans Chromium sur le tailnet, ouvrir l'URL de Crocus avec une session Proxmox
  neuve. Depuis le sélecteur de realm, lancer la connexion Tailscale ; vérifier
  l'identité et les droits effectifs, sans opération destructive.
- Vérifier qu'une seconde identité Tailscale, non préautorisée dans Proxmox,
  n'obtient ni session ni compte via ce realm. Si cette identité de test n'est
  pas disponible, signaler que le test dynamique n'a pas été effectué.
- Vérifier `root@pam` avec une session distincte, puis refaire ce contrôle avec
  l'IdP du pilote arrêté de façon coordonnée. Ne modifier le choix par défaut
  qu'après ces validations.
- En cas d'échec, conserver l'accès PAM et revenir au choix de realm d'origine
  s'il a changé. Retirer uniquement les ACL et le compte créés pour le pilote,
  puis retirer son realm et son client OIDC. Si le service n'a pas d'autre
  consommateur, arrêter `tsidp` et retirer les seuls grants ajoutés pour lui.
  Ne pas restaurer en bloc la configuration du cluster ou du tailnet.

Références : [Tailscale tsidp](https://tailscale.com/docs/features/tsidp),
[guide Proxmox](https://github.com/tailscale/tsidp/blob/main/docs/proxmox/README.md).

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
