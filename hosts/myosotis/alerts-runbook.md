# Runbook des alertes de Myosotis

Guide operationnel : que faire quand une alerte Grafana se declenche.

---

## Acces rapide

- **Grafana** : https://host.tailnet.example (admin / mot de passe sops)
- **Alertes actives** : Grafana > Alerting > Alert rules
- **Silencer une alerte** : Grafana > Alerting > Silences > New silence

---

## Architecture de reference

```
magnolia (builder)  ─┐
hawthorn (gateway)  ─┤
mimosa (web)        ─┤── Node Exporter :9100 ──► VictoriaMetrics (myosotis:8428)
dandelion (gitea)   ─┤── Promtail ──────────────► Loki (myosotis:3100)
muscari (proxmox)   ─┤── Node Exporter :9100 (binaire statique)
crocus (proxmox)    ─┘
```

**Notifications** : severity=critical → email + Telegram (+ Slack fallback) | severity=warning/info → Slack uniquement
**Repeat interval** : rappel toutes les 24h tant que l'alerte est active

---

## Commandes utiles (a connaitre)

### Connexion aux hosts

```bash
# NixOS VMs (depuis magnolia ou Mac)
ssh magnolia / hawthorn / mimosa / dandelion / myosotis

# Proxmox nodes (SSH en root)
ssh root@muscari
ssh root@crocus
```

### Verification rapide d'un host

```bash
# CPU / RAM / disque en temps reel
htop

# Espace disque
df -h

# Services en erreur
systemctl --failed

# Logs d'un service specifique
journalctl -u <service> --since "1 hour ago"

# Logs systeme recents
journalctl --since "30 min ago" --priority err
```

### Commandes monitoring

```bash
# Verifier que Node Exporter repond
curl -s http://<host>:9100/metrics | head -5

# Verifier que VictoriaMetrics repond
curl -s http://myosotis:8428/health

# Verifier que Loki repond
curl -s http://myosotis:3100/ready

# Verifier que Grafana repond
curl -s http://myosotis:3000/api/health

# Redemarrer VictoriaMetrics (apres changement scrape config)
ssh myosotis 'sudo systemctl restart victoriametrics'

# Redemarrer Grafana
ssh myosotis 'sudo systemctl restart grafana'
```

### Deploiement

```bash
# Deployer un host NixOS specifique (depuis magnolia)
ssh <host> 'sudo bash -c "cd /etc/nixos && git fetch origin && git reset --hard origin/main && nixos-rebuild switch --flake .#<host>"'

# Deployer tous les hosts NixOS
cd /etc/nixos && ./scripts/deploy-all.sh

# Déployer Node Exporter selon le runbook du node concerné
just daisy-bootstrap-monitoring
# Crocus possède aussi ses scripts host-specific sous hosts/crocus/scripts/.
```

---

## Alerte 1 : Disk usage > 80%

| | |
|---|---|
| **Severite** | critical (email + Telegram) |
| **Seuil** | > 80% pendant 5 minutes, sauf `dandelion` |
| **PromQL** | `100 - (node_filesystem_avail_bytes{mountpoint="/",fstype!~"tmpfs|overlay",host!="dandelion"} / node_filesystem_size_bytes{mountpoint="/",fstype!~"tmpfs|overlay",host!="dandelion"}) * 100` |

### Cas particulier : Dandelion pendant le backup Gitea

`dandelion` est exclu de l'alerte generique `Disk usage > 80%` car le backup
Gitea quotidien demarre a 02:00 et cree un pic temporaire attendu sur `/`. Les
mails Grafana observés montraient un passage court autour de 90% vers 02:10,
puis un retour sous le seuil quelques minutes plus tard apres upload/nettoyage.

Une alerte dediee couvre ce cas :

| | |
|---|---|
| **Alerte** | `Disk usage > 80% dandelion sustained` |
| **Severite** | critical (email + Telegram) |
| **Seuil** | > 80% pendant 30 minutes |
| **Intention** | Ignorer le pic nominal du backup, alerter si le disque reste durablement au-dessus du seuil standard |

### Symptomes

- Alerte : "Disque > 80% sur {host}"
- Les services peuvent ralentir ou planter si le disque se remplit completement
- PostgreSQL peut refuser d'ecrire (PANIC) si 0% libre

### Diagnostic

```bash
# 1. Se connecter au host concerne
ssh <host>

# 2. Voir l'espace disque global
df -h

# 3. Trouver les plus gros repertoires
sudo du -sh /* 2>/dev/null | sort -rh | head -10

# 4. Chercher dans les suspects habituels
sudo du -sh /nix/store      # Paquets Nix (souvent le plus gros)
sudo du -sh /var/log         # Logs systeme
sudo du -sh /var/lib         # Donnees applicatives
sudo du -sh /tmp             # Fichiers temporaires
```

### Causes frequentes et resolution

#### Nix store trop volumineux

```bash
# Voir la taille du store
du -sh /nix/store

# Lancer le garbage collector (supprime les anciennes generations)
sudo nix-collect-garbage -d

# Verifier l'espace recupere
df -h
```

**Prevention** : ajouter un GC automatique dans la config NixOS :
```nix
nix.gc = {
  automatic = true;
  dates = "weekly";
  options = "--delete-older-than 30d";
};
```

Note pour `mimosa` : la partition racine est petite (~31G). Les assets Astro
hashes sont copies et servis depuis `/var/lib/j12zdotcom/astro-assets` avec une
retention dediee dans `hosts/mimosa/services/j12zdotcom/webserver.nix`; les generations Nix peuvent
donc avoir une retention plus courte que le defaut general :

```nix
nix.gc.options = "--delete-older-than 7d";
nix.optimise.automatic = true;
nix.settings.min-free = 6442450944; # 6 GiB, proche du seuil d'alerte 80%
nix.settings.max-free = 8589934592; # 8 GiB, marge apres GC automatique
```

Apres correction, verifier que `/` repasse sous 75% et que le site repond
toujours avant de considerer l'alerte resolue.

#### Logs trop volumineux

```bash
# Voir la taille des journaux systemd
journalctl --disk-usage

# Nettoyer les vieux journaux (garder 7 jours)
sudo journalctl --vacuum-time=7d

# Verifier les logs applicatifs
sudo du -sh /var/log/caddy/     # hawthorn
sudo du -sh /var/log/journal/   # tous les hosts
```

**Prevention** : les journaux systemd ont une limite configurable :
```nix
services.journald.extraConfig = "SystemMaxUse=500M";
```

#### Backup Gitea sur Dandelion

Si l'alerte concerne `dandelion` autour de 03:00-03:15, verifier d'abord le
backup Restic Gitea quotidien avant de traiter l'alerte comme une fuite disque :

```bash
ssh dandelion 'systemctl status gitea-restic-backup.timer gitea-restic-backup.service --no-pager'
ssh dandelion 'journalctl -u gitea-restic-backup.service -n 120 --no-pager'
ssh dandelion 'df -h / /var/backups/gitea-restic 2>/dev/null || df -h /'
ssh dandelion 'sudo du -sh /var/backups/gitea-restic /var/lib/gitea 2>/dev/null'
```

Un pic court pendant le dump PostgreSQL et la création du snapshot est attendu.
Agir si :

- `/` reste au-dessus de 80% plus de 30 minutes ;
- `gitea-restic-backup.service` termine en échec ;
- `/var/backups/gitea-restic/current` subsiste après le run ;
- l'alerte apparait hors de la fenêtre de backup.

#### Donnees applicatives

| Host | Repertoire a verifier | Quoi |
|---|---|---|
| myosotis | `/var/lib/victoriametrics` | Metriques 12 mois |
| myosotis | `/var/lib/loki` | Logs 30 jours |
| myosotis | `/var/lib/grafana` | Base Grafana |
| dandelion | `/var/lib/gitea` | Repos Git + base |
| dandelion | `/var/backups/gitea` | Archives temporaires du backup Gitea |

#### Fichiers temporaires

```bash
# Nettoyer /tmp
sudo rm -rf /tmp/*

# Nettoyer les caches
sudo rm -rf /var/cache/*
```

### Si le disque est a 100%

**URGENCE** : les services peuvent crasher (surtout PostgreSQL).

```bash
# 1. Liberer immediatement de l'espace
sudo journalctl --vacuum-size=100M
sudo nix-collect-garbage

# 2. Si PostgreSQL a crash
sudo systemctl restart postgresql
sudo systemctl restart gitea      # dandelion

# 3. Verifier que les services sont repartis
systemctl --failed
```

---

## Alerte 2 : RAM usage > 90%

| | |
|---|---|
| **Severite** | warning (slack) |
| **Seuil** | > 90% pendant 5 minutes |
| **PromQL** | `(1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes) * 100` |

### Symptomes

- Alerte : "RAM > 90% sur {host}"
- Le systeme peut devenir lent (swap)
- OOM killer peut tuer des processus si 100%

### Diagnostic

```bash
# 1. Se connecter au host
ssh <host>

# 2. Voir la memoire globale
free -h

# 3. Top processus par memoire
ps aux --sort=-%mem | head -10

# 4. Monitoring en temps reel
htop   # Trier par MEM% avec Shift+M
```

### Causes frequentes et resolution

#### Processus qui fuit (memory leak)

```bash
# Identifier le processus gourmand
ps aux --sort=-%mem | head -5

# Si c'est un service NixOS, le redemarrer
sudo systemctl restart <service>
```

#### Pas assez de RAM pour la VM

Les VMs ont 2 Go de RAM par defaut. Certains services sont gourmands :

| Host | Service | RAM typique |
|---|---|---|
| myosotis | VictoriaMetrics + Loki + Grafana | ~800 Mo |
| dandelion | Gitea + PostgreSQL + Runner | ~600 Mo |
| magnolia | Nix builds | Variable (peut exploser pendant un build) |

**Resolution** : augmenter la RAM de la VM dans Proxmox :
1. Arreter la VM dans Proxmox
2. Hardware > Memory > augmenter (4 Go recommande pour myosotis)
3. Redemarrer la VM

#### Cache filesystem (normal)

Linux utilise la RAM libre comme cache disque. C'est **normal et souhaitable**.
La metrique `MemAvailable` tient deja compte du cache recuperable.
Si l'alerte fire, c'est que la RAM **reellement utilisee** depasse 90%.

#### Magnolia pendant un build

Les builds Nix peuvent consommer beaucoup de RAM temporairement.
Si l'alerte fire sur magnolia pendant un `nixos-rebuild`, c'est normal.
Elle se resoudra d'elle-meme une fois le build termine.

**Prevention** : le swapfile de 8 Go sur magnolia aide a absorber les pics.

### Alertes Anemone PID 1 et Telegram

Daisy publie les métriques de CT 132 via son collecteur textfile. Quatre alertes dédiées complètent l'alerte RAM générique :

- `Anemone systemd PID 1 memory high` : RSS du PID 1 supérieure à 256 Mio pendant cinq minutes, critique ;
- `Anemone Telegram restart storm` : plus de deux redémarrages réels en trente minutes, warning ;
- `Anemone health collector unavailable` : inspection échouée pendant cinq minutes ou métriques vieilles de plus de dix minutes, critique ;
- `Anemone Telegram unavailable` : service Telegram inactif pendant dix minutes, critique.

Le collecteur conserve le dernier compteur `anemone_pi_telegram_restarts_total` observé lorsque le CT n'est pas inspectable. Ne jamais remplacer temporairement ce compteur par zéro : le retour à la valeur cumulative serait interprété par `increase()` comme une fausse rafale. Les champs mémoire systemd non définis pendant le backoff sont publiés à zéro sans invalider l'état du service. Le délai Telegram de dix minutes laisse passer le backoff systemd maximal de cinq minutes tout en alertant une panne durable.

Diagnostic :

```bash
ssh root@daisy 'cat /var/lib/prometheus/node-exporter/anemone_health.prom'
tailscale ssh root@anemone 'grep -E "^(Name|VmRSS|RssAnon):" /proc/1/status'
tailscale ssh root@anemone 'systemctl show pi-telegram-channel.service -p ActiveState -p Result -p NRestarts -p MemoryCurrent -p MemoryPeak'
tailscale ssh root@anemone 'journalctl -u pi-telegram-channel.service --since "30 minutes ago" --no-pager'
```

Ne pas augmenter la RAM du CT ni exécuter périodiquement `daemon-reexec` pour masquer la fuite. Suivre `hosts/anemone/runbook.md` pour le service et `hosts/daisy/runbook.md` pour la maintenance du noyau corrigé.

---

## Alerte 3 : CPU usage > 90%

| | |
|---|---|
| **Severite** | warning (slack) |
| **Seuil** | > 90% pendant 5 minutes |
| **PromQL** | `100 - (avg by(host) (rate(node_cpu_seconds_total{mode="idle"}[5m])) * 100)` |

### Symptomes

- Alerte : "CPU > 90% sur {host}"
- Le host repond lentement
- Les services mettent plus de temps a repondre

### Diagnostic

```bash
# 1. Se connecter au host
ssh <host>

# 2. Voir les processus les plus gourmands
htop   # Trier par CPU% avec Shift+P

# 3. Load average
uptime
# Valeurs normales : < nombre de vCPU (2 pour la plupart des VMs)

# 4. Processus en cours
ps aux --sort=-%cpu | head -10
```

### Causes frequentes et resolution

#### Build Nix en cours (magnolia)

```bash
# Verifier si un build tourne
ps aux | grep nix-build

# Si c'est un build attendu, attendre qu'il finisse
# L'alerte se resoudra d'elle-meme
```

C'est la cause la plus frequente sur magnolia. **Pas d'action necessaire**.

#### Gitea Actions runner (dandelion)

```bash
# Verifier si un workflow CI tourne
sudo podman ps

# Si un container consomme trop
sudo podman stats
```

Les CI/CD jobs sont temporaires. Attendre la fin du job.

#### Boucle applicative / bug

```bash
# Identifier le processus
ps aux --sort=-%cpu | head -3

# Si c'est un service NixOS
sudo systemctl restart <service>

# Verifier les logs pour comprendre la cause
journalctl -u <service> --since "10 min ago"
```

#### Proxmox (muscari / crocus)

```bash
# Se connecter en root
ssh root@muscari

# Verifier les VMs actives
qm list

# Verifier la charge globale
htop

# Une VM peut consommer beaucoup si elle fait un build
# Verifier quelle VM consomme : Proxmox UI > Node > Summary
```

---

## Alerte 4 : Host unreachable

| | |
|---|---|
| **Severite** | critical (email + Telegram) |
| **Seuil** | aucune metrique recue pendant 5 minutes |
| **PromQL** | `up{job="node",host=~"<hosts surveilles>"} < 1` |
| **noDataState** | Alerting (pas de donnee = alerte) |

Le delai de 5 minutes filtre les trous de scrape courts observes sur plusieurs
hosts en meme temps, tout en gardant une alerte rapide pour une vraie
indisponibilite prolongee.

### Symptomes

- Alerte : "Host {host} injoignable"
- Le host ne repond plus aux scrapes de VictoriaMetrics depuis au moins 5 minutes
- Potentiellement inaccessible en SSH aussi
- Si plusieurs hosts alertent puis se resolvent ensemble en quelques minutes, suspecter d'abord un trou de scrape / reseau / monitoring

### Diagnostic

```bash
# 1. Tester le ping (depuis magnolia ou Mac)
ping <host>

# 2. Tester SSH
ssh <host>

# 3. Si le ping echoue, tester via Tailscale
tailscale ping <host>

# 4. Verifier le statut dans la console Tailscale
# https://login.tailscale.com/admin/machines
# Le host apparait-il comme "Connected" ?

# 5. Si c'est une VM, verifier dans Proxmox
ssh root@muscari   # ou root@crocus
qm list            # La VM est-elle running ?
```

### Causes frequentes et resolution

#### VM arretee / crashee

```bash
# 1. Se connecter au node Proxmox hebergeant la VM
ssh root@muscari
ssh root@crocus    # myosotis

# 2. Lister les VMs et leur statut
qm list

# 3. Demarrer la VM si elle est arretee
qm start <VMID>

# 4. Si la VM est bloquee, forcer l'arret puis redemarrer
qm stop <VMID>
qm start <VMID>
```

**VMIDs** (a adapter selon ta config Proxmox) :
Verifier avec `qm list` sur chaque node.

#### Tailscale deconnecte

```bash
# 1. Si SSH fonctionne via IP LAN mais pas via hostname Tailscale
# Le probleme est Tailscale, pas la VM

# 2. Sur le host concerne
sudo systemctl status tailscaled
sudo systemctl restart tailscaled

# 3. Verifier la connexion
tailscale status
```

#### Node Exporter arrete ou absent

```bash
# Le host repond en SSH mais VictoriaMetrics ne recoit pas de metriques

# 1. Verifier le service sur une VM/NixOS
ssh <host> 'systemctl status prometheus-node-exporter'

# 2. Tester l'endpoint depuis le poste ou depuis myosotis
curl http://<host>:9100/metrics
ssh myosotis 'curl -fsS http://<host>:9100/metrics | head'

# 3. Redemarrer si necessaire sur une VM/NixOS
ssh <host> 'sudo systemctl restart prometheus-node-exporter'
```

Pour les nodes Proxmox Debian, le déploiement appartient au host concerné et non au flake Nix global. Utiliser le script ou le runbook sous `hosts/<node>/`; lorsque le host ne possède pas encore de script dédié, appliquer une réparation ciblée et la déclarer ensuite sous ce host.

Exemple reproductible pour Daisy :

```bash
just daisy-bootstrap-monitoring
```

Pour Crocus, les unités et scripts de métriques vivent sous `hosts/crocus/`. Une réparation ciblée équivalente pour `iris` est :

```bash
ssh root@iris 'apt-get update && apt-get install -y prometheus-node-exporter'
ssh root@iris 'systemctl enable --now prometheus-node-exporter'
ssh root@iris 'systemctl is-active prometheus-node-exporter'
curl http://iris:9100/metrics
```

Validation cote VictoriaMetrics :

```bash
ssh myosotis 'curl -fsG --data-urlencode "query=up{host=\"iris\",job=\"node\"}" http://127.0.0.1:8428/api/v1/query | jq -c .data.result'
ssh myosotis 'curl -fsS http://127.0.0.1:8428/api/v1/targets | jq -c '\'' .data.activeTargets[] | select(.labels.host=="iris") | {scrapeUrl,health,lastError} '\'''
```

#### Node Proxmox injoignable

**CRITIQUE** : si muscari ou crocus est down, toutes les VMs hebergees sont aussi down.

```
muscari heberge notamment : magnolia, dandelion
crocus heberge notamment  : hawthorn, myosotis
```

```bash
# 1. Tester depuis le Mac
ping muscari
ssh root@muscari

# 2. Si pas de reponse : probleme reseau ou machine physique
# - Verifier le reseau physique (cable, switch)
# - Verifier l'alimentation du serveur
# - Acceder a la console IPMI/iDRAC si disponible
# - En dernier recours : redemarrer physiquement le serveur
```

---

## Alerte 5 : Host reboot detected

| | |
|---|---|
| **Severite** | info (slack) |
| **Seuil** | uptime < 5 minutes |
| **PromQL** | `node_time_seconds - node_boot_time_seconds < 300` |
| **for** | 0s (notification immediate) |

### Symptomes

- Alerte : "Reboot detecte sur {host}"
- Le host vient de redemarrer
- L'alerte se resout automatiquement apres 5 minutes

### Diagnostic

```bash
# 1. Verifier depuis quand le host est up
ssh <host> 'uptime'

# 2. Verifier pourquoi il a reboot
# Derniers messages avant le reboot
journalctl --boot=-1 --since "$(journalctl --boot=-1 -o short-iso | tail -1 | cut -d' ' -f1)" | tail -30

# Plus simple : derniers logs du boot precedent
journalctl -b -1 -n 50

# 3. Verifier si c'etait un reboot planifie (nixos-rebuild, update)
journalctl -b -1 | grep -i "reboot\|shutdown\|switch"
```

### Causes frequentes

#### Reboot attendu (deploiement)

Apres un `nixos-rebuild switch` avec changement de kernel, NixOS peut demander un reboot.
**Pas d'action necessaire.**

#### Reboot automatique Proxmox

Proxmox peut redemarrer les VMs apres une mise a jour du node.
Verifier dans les logs Proxmox :
```bash
ssh root@muscari 'journalctl --since "1 hour ago" | grep -i "vm\|qemu\|reboot"'
```

#### OOM kill suivi d'un reboot

```bash
# Verifier si l'OOM killer s'est active avant le reboot
journalctl -b -1 | grep -i "oom\|out of memory\|killed process"

# Si oui, augmenter la RAM de la VM (voir Alerte 2)
```

#### Reboot inattendu / crash

Si le reboot n'est pas explique par les causes ci-dessus :

```bash
# 1. Verifier les logs kernel du boot precedent
journalctl -b -1 -k | tail -50

# 2. Verifier s'il y a des erreurs hardware
dmesg | grep -i "error\|fail\|hardware"

# 3. Pour les Proxmox : verifier les logs SMART des disques
ssh root@muscari 'smartctl -a /dev/sda | grep -A5 "SMART overall"'
```

**Si les reboots inattendus se repetent** : probleme hardware probable (RAM, disque, alimentation).
Investiguer avec les logs et envisager un remplacement.

---

## Alertes backups : service failed, timer inactive, timer stale, timer missing, snapshots high, scrape failed, collector stale

| | |
|---|---|
| **Severite** | critical (email + Telegram) |
| **Hosts couverts par alertes Grafana** | `dandelion` pour les unités historiques ; CT Daisy pour les backups applicatifs |
| **Backups applicatifs couverts par le rapport hebdo** | Inventaire Daisy dérivé, incluant les 10 workloads au contrat Restic partagé et les implémentations custom/paused sans fausse alerte d'artifact |
| **Mécanisme alertes Grafana** | métriques `node_systemd_*` et `daisy_backup_*` via Node Exporter |
| **Mécanisme rapport CT Daisy** | collecteur `daisy-backup-status-metrics.timer` sur `daisy` → Node Exporter textfile → VictoriaMetrics |
| **Seuil stale** | dernier déclenchement timer > 36h |
| **Poppy** | hôte retiré ; aucun PBS de remplacement n'est attendu et aucune métrique ne doit être scrapée |

Les alertes de métriques manquantes sont corrélées avec `up{job="node"}` quand
c'est possible : si le host est injoignable, traiter d'abord l'alerte `Host
unreachable`. Les alertes backup doivent pointer vers un probleme backup/restic
quand le host expose encore ses métriques.

### Symptomes

- Alerte : "Backup or prune service failed"
- Alerte : "Backup or prune timer inactive"
- Alerte : "Backup or prune timer stale"
- Alerte : "Expected backup timer missing from metrics"
- Alerte : "Restic snapshots count too high"
- Alerte : "Restic snapshots scrape failed"
- Alerte : "Restic snapshots collector stale"
- Alerte P0 immédiate : "P0 Dandelion Gitea backup failed"
- Alerte P0 de fraîcheur : "P0 Dandelion Gitea backup stale" (> 26 h sans snapshot cohérent)
- Alerte : "Daisy workload backup noncompliant"
- Alerte : "Daisy backup collector stale"
- Alerte : "Daisy backup snapshot failed"
- Alerte : "Daisy snapshot succeeded but prune failed"
- Alerte : "Daisy Restic repository lock stale"
- Alerte : "Daisy Restic cache noncompliant"
- Alerte : "Daisy backup status artifact stale"
- Un backup quotidien ou un prune Restic n'est plus exécuté correctement.
- Si l'alerte se résout avec une alerte `Host unreachable`, suspecter un trou de scrape plutôt qu'un défaut backup.

### Diagnostic rapide

```bash
# Voir l'état systemd du service/timer concerné
ssh <host> 'systemctl status <unit> --no-pager'

# Derniers logs du backup/prune
ssh <host> 'journalctl -u <unit> -n 120 --no-pager'

# Timers backup/restic attendus
ssh <host> 'systemctl list-timers --all | grep -E "backup|restic"'
```

### Checks par host

```bash
# dandelion / Gitea
ssh dandelion 'systemctl status gitea-restic-backup.timer gitea-restic-backup.service --no-pager'
ssh dandelion 'systemctl status gitea-restic-prune.timer gitea-restic-check.timer --no-pager'
ssh dandelion 'journalctl -u gitea-restic-backup.service -n 120 --no-pager'

# Daisy / CT applicatifs
ssh root@lotus 'systemctl status garage-restic-backup.timer garage-restic-backup.service --no-pager'
ssh root@violet 'systemctl status memos-restic-backup.timer memos-restic-backup.service --no-pager'
ssh root@zinnia 'systemctl status inspiration-restic-backup.timer inspiration-restic-backup.service --no-pager'
ssh root@dahlia 'systemctl status imagia-restic-backup.timer imagia-restic-backup.service --no-pager'
ssh root@peony 'systemctl status brand-restic-backup.timer brand-restic-backup.service --no-pager'
ssh root@freesia 'systemctl status dashboard-restic-backup.timer dashboard-restic-backup.service --no-pager'
ssh root@gardenia 'systemctl status twenty-restic-backup.timer twenty-restic-backup.service --no-pager'
ssh root@cosmos 'systemctl status oss-restic-backup.timer oss-restic-backup.service --no-pager'
ssh root@azalea 'systemctl status content-restic-backup.timer content-restic-backup.service --no-pager'
ssh root@lily 'systemctl status documents-restic-backup.timer documents-restic-backup.service --no-pager'
ssh root@primrose 'systemctl status cal-worker-restic-backup.timer cal-worker-restic-backup.service --no-pager'
```

### Résultats, locks et cache Daisy

Le collecteur distingue désormais :

- `daisy_backup_outcome{outcome="failed"}` : aucun snapshot valide ;
- `daisy_backup_partial_failure=1` : snapshot réussi mais prune échoué ;
- `daisy_backup_repository_lock_count` et `daisy_backup_oldest_lock_age_seconds` : diagnostic retenu, sans interroger Drive toutes les cinq minutes ;
- conformité et taille de `/root/.cache/restic` ;
- présence et ancienneté des artifacts mode `0600`.

Le seuil d'investigation du cache est **1 GiB**. Ce seuil déclenche une alerte warning mais aucun nettoyage automatique. Diagnostiquer d'abord avec `du`, `restic cache` et le runbook du workload.

Pour un échec de prune ou un lock ancien :

```bash
just daisy-app-restic-status <app> <ct-host>
just daisy-app-restic-locks <app> <ct-host>
```

Ne jamais exécuter automatiquement `restic unlock`. Utiliser uniquement le workflow gardé avec l'ensemble exact des IDs et le token émis par le diagnostic.

### Retries automatiques Daisy

Les services `*-restic-backup.service` des CT Daisy actifs réessaient automatiquement trois fois après un échec de snapshot, avec un délai de 15 minutes. Le code `4` (`snapshot_succeeded_prune_failed`) est explicitement exclu des retries afin de ne pas créer un snapshot dupliqué. Pendant l'attente systemd `auto-restart`, le collecteur garde `daisy_backup_service_failed=1` afin que le rapport ne repasse pas prématurément au vert.

Contrôler l'état et le compteur avec :

```bash
just daisy-app-restic-status <app> <ct-host>
ssh root@<ct-host> 'systemctl show <app>-restic-backup.service -p ActiveState -p SubState -p Result -p NRestarts'
```

Après épuisement des retries, corriger la cause puis utiliser le déclencheur borné, qui réinitialise la limite uniquement avant une nouvelle invocation et suit un job déjà actif :

```bash
./hosts/daisy/scripts/app-restic-run.sh <app> <ct-host> 1800
```

Un timeout laisse le backup continuer dans systemd. Sans intervention, le timer quotidien suivant pourra de nouveau lancer le service une fois la fenêtre de deux heures expirée.

### Causes frequentes

- Secret ou remote Drive/rclone indisponible.
- Lock Restic stale.
- Timer désactivé ou unité legacy cassée.
- Host offline pendant la fenêtre quotidienne.
- Trou de scrape Node Exporter/systemd : verifier d'abord `Host unreachable` si plusieurs alertes se résolvent ensemble.
- Quota/rate-limit Drive.

### Resolution

1. Lire les logs de l'unité en alerte.
2. Corriger la cause racine.
3. Relancer uniquement le service nécessaire si c'est sûr. Pour un service Daisy, utiliser `app-restic-run.sh` afin d'éviter un blocage ou un doublon.
4. Si l'alerte concerne `restic_snapshots_count`, vérifier le prune central puis le nombre de snapshots par repo.
5. Si l'alerte concerne `restic_snapshots_scrape_success` ou `restic_snapshots_metrics_last_run_seconds`, vérifier `restic-snapshots-metrics.service` et les erreurs rclone/restic dans `/var/log/restic-snapshots-metrics.log`.
6. Poppy est hors du runtime backup actif ; ne pas réintroduire ses anciens chemins.
7. Vérifier que le timer redevient actif, que l'artifact final est récent, que snapshot/prune sont conformes, que les locks sont à zéro et que l'alerte se résout.

---

## Rapport hebdomadaire backup

| | |
|---|---|
| **Service** | `backup-weekly-report.service` |
| **Timer** | `backup-weekly-report.timer` |
| **Fréquence** | dimanche 09:00, délai aléatoire 15 min |
| **Canaux** | email + Telegram |
| **Host** | `myosotis` |

Le rapport est généré depuis les métriques VictoriaMetrics et l'API Grafana locale. Les états des CT applicatifs Daisy sont produits par `daisy-backup-status-metrics.timer` sur `daisy`, exposés via le textfile collector Node Exporter, puis lus par `myosotis` dans VictoriaMetrics.

Le mail est envoyé en `multipart/alternative` avec :

- une version HTML lisible dans Gmail, structurée autour d'un statut global, d'un résumé court et de tableaux ;
- une version texte concise utilisée aussi pour Telegram et `backup-weekly-report --stdout`.

Il résume :

- statut global `OK`, `À surveiller` ou `Action requise` ;
- alertes backup firing/actionables ;
- services backup historiques en `failed` ;
- timers backup historiques actifs ;
- état des timers restic Daisy/CT et âge du dernier déclenchement ;
- backups Daisy volontairement en pause, affichés comme conformes et non comme incidents ;
- notes opérationnelles, dont Poppy hors monitoring tant que #486 n'est pas traité.

### Ajouter un backup applicatif Daisy au rapport

1. Créer/installer le timer dans le CT avec le helper Daisy, par exemple :
   ```bash
   just daisy-app-restic-install <app> <ct-host> <source> rclone:gdrive_capsule:<repo> '<schedule>' apply
   ```
2. Vérifier manuellement :
   ```bash
   just daisy-app-restic-status <app> <ct-host>
   ssh root@<ct-host> 'systemctl status <app>-restic-backup.timer <app>-restic-backup.service --no-pager'
   ```
3. Mettre à jour la table `hosts/daisy/runbook.md` si le backup est nouveau.
4. Vérifier que l'inventaire du host déclare `spec.backup.configured: true`, son `configuration`, et le bon `spec.lxc.expected_state`. Le collecteur installe `/etc/daisy/backup-inventory.tsv` depuis l'artefact versionné `hosts/daisy/generated/backup-inventory.tsv`, généré depuis les inventaires first-class et les `backup/config.yaml` ; le test `just daisy-guest-index-test` refuse un artefact périmé. Ne pas ajouter de table statique dans le script.
   - `expected_state: running` produit un backup `active` ;
   - `expected_state: stopped` produit un backup `paused` sans alerte de CT arrêté.
5. Appliquer le collecteur sur `daisy` :
   ```bash
   ssh root@daisy 'cd /etc/nixos && ./hosts/daisy/scripts/install-backup-status-metrics.sh apply'
   ```
6. Vérifier les métriques :
   ```bash
   ssh root@daisy 'grep -E "^daisy_backup_" /var/lib/prometheus/node-exporter/daisy_backup_status.prom | head'
   ssh myosotis 'curl -fsS -G http://127.0.0.1:8428/api/v1/query --data-urlencode "query=daisy_backup_timer_active{host=\"daisy\"}" | jq .data.result'
   ```
7. Tester le rapport avec `backup-weekly-report --stdout` sur `myosotis` avant déploiement email/Telegram.

### Lancer un test sans envoyer

```bash
ssh myosotis 'backup-weekly-report --stdout'
```

### Envoyer manuellement le rapport

```bash
ssh myosotis 'sudo systemctl start backup-weekly-report.service'
ssh myosotis 'sudo journalctl -u backup-weekly-report.service -n 80 --no-pager'
```

### Diagnostiquer un échec d'envoi

```bash
ssh myosotis 'systemctl status backup-weekly-report.service --no-pager'
ssh myosotis 'sudo journalctl -u backup-weekly-report.service -n 120 --no-pager'
ssh myosotis 'systemctl list-timers backup-weekly-report.timer --all --no-pager'
```

Vérifier ensuite les secrets SOPS côté `myosotis` si l'erreur concerne SMTP ou Telegram :

```bash
ssh myosotis 'sudo test -r /run/secrets/gmail/from && sudo test -r /run/secrets/telegram/bot_token && echo ok'
```

---

## Operations courantes

### Silencer une alerte temporairement

1. Grafana > Alerting > Silences
2. Click "New silence"
3. Ajouter un matcher (ex: `host = <nom-du-host>` ou `alertname = Host unreachable`)
4. Choisir la duree
5. Ajouter un commentaire expliquant pourquoi
6. "Submit"

### Voir l'historique des alertes

1. Grafana > Alerting > Alert rules
2. Cliquer sur une regle
3. L'onglet "History" montre les transitions (Normal → Firing → Resolved)

### Ajouter un nouveau host au monitoring

1. **NixOS** : ajouter les imports dans `hosts/<host>/configuration.nix` :
   ```nix
   ../../nix/modules/monitoring/node-exporter.nix
   ../../nix/modules/monitoring/promtail.nix
   ```
2. Vérifier que le host possède un `hosts/<host>/inventory.yaml` v1.
3. Ajouter le hostname dans `hosts/myosotis/monitoring-targets.nix`.
4. Déployer le host puis Myosotis depuis Magnolia.
5. `ssh myosotis 'sudo systemctl restart victoriametrics'`

Pour un node Proxmox Debian, installer Node Exporter via son script/runbook host-specific avant l’inscription dans `monitoring-targets.nix`. Ne pas recréer de table globale des nodes dans Nix.

### Ajouter une nouvelle regle d'alerte

Editer `hosts/myosotis/configuration.nix`, section `provision.alerting.rules.settings`.
Chaque regle suit le pattern :
1. **Query (A)** : requete PromQL vers VictoriaMetrics
2. **Reduce (B)** : prend la derniere valeur
3. **Threshold (C)** : compare au seuil

Labels de severite :
- `critical` → email + Telegram (+ Slack fallback)
- `warning` → Slack
- `info` → Slack

### Vérifier le rendu des alertes Telegram

Le groupe de modèles `infra-telegram` est réservé au contact Grafana `telegram`.
Le bot de ce contact est `@j12z_infra_ops_bot` : au 22 novembre 2026, la
configuration active et l’API Telegram indiquent une conversation **privée**,
sans topic. `infra-ops` ne désigne donc pas un fil pour ce contact. Le rapport
hebdomadaire est indépendant et ne passe pas par ce modèle.

Le modèle `infra.telegram.message` place la machine et l’état en tête. Il
n’affiche la gravité que pour les alertes en cours et ne compte les alertes que
pour les groupes. Chaque entrée propose « Voir la règle » quand le lien précis
est disponible. « Ouvrir Grafana » n’apparaît qu’une fois, en secours si un
lien manque ou si le message ne détaille pas tout le groupe.
L’alerte disque générique utilise
la valeur de l’expression `B`, arrondie à une décimale, si elle est disponible.
Pour respecter la limite Telegram sans couper le HTML, le message détaille
jusqu’à quatre alertes (dont au moins une résolue si le groupe est mixte), borne
les textes longs et signale explicitement le surplus à consulter dans Grafana.

1. Depuis la racine du dépôt, lancer `(cd tests/monitoring && GO111MODULE=off go test -v)`.
2. Dans l’aperçu des modèles de Grafana, vérifier le résultat nommé
   `infra.telegram.message` avec une Anemone active et un disque Magnolia
   résolu (`B = 80.80862891269676`). Attendus : deux états distincts, `80,8 %`,
   caractères spéciaux lisibles et lien de règle sans URL brute. Les autres
   définitions du groupe sont des sous-modèles, pas des messages autonomes.
3. Après un déploiement autorisé via Magnolia, tester **uniquement** le contact
   `telegram` avec un résumé synthétique préfixé `[TEST #915]`, sans déclencher
   de règle, puis vérifier la réception dans la conversation et le rendu sur
   mobile (gras, caractères spéciaux, lien). Ne pas utiliser les contacts email
   ou Slack pour ce test. Un aperçu seul ne prouve pas la livraison Telegram.
4. En cas d’échec imputable au rendu, revenir à la configuration déclarative
   précédente du contact Telegram (`default.message`) via Magnolia. Le groupe
   de modèles inutilisé ne change pas le routage.

### Explorer les metriques manuellement

1. Grafana > Explore
2. Choisir la datasource (VictoriaMetrics ou Loki)
3. Passer en mode "Code"
4. Exemples de requetes utiles :

```promql
# CPU par host
100 - (avg by(host) (rate(node_cpu_seconds_total{mode="idle"}[5m])) * 100)

# RAM par host
(1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes) * 100

# Espace disque par host
100 - (node_filesystem_avail_bytes{mountpoint="/"} / node_filesystem_size_bytes{mountpoint="/"}) * 100

# Requetes HTTP Caddy par seconde
rate(caddy_http_requests_total[5m])

# Sante des backends Caddy
caddy_reverse_proxy_upstreams_healthy

# Taille des bases PostgreSQL
pg_database_size_bytes

# Nombre de connexions PostgreSQL
pg_stat_database_numbackends
```

### Explorer les logs manuellement

1. Grafana > Explore > Loki
2. Exemples de requetes LogQL :

```logql
# Logs d'un host specifique
{host="dandelion"}

# Logs d'un service specifique
{host="dandelion", unit="gitea.service"}

# Erreurs uniquement
{host="dandelion"} |= "error"

# Logs SSH (connexions)
{unit="sshd.service"}

# Logs de deploiement
{unit="nixos-rebuild.service"}
```

---

## Contacts et escalade

| Niveau | Action | Delai |
|---|---|---|
| Info (slack) | Lire, pas d'action immediate | Quand disponible |
| Warning (slack) | Investiguer dans les heures qui suivent | < 4h |
| Critical (email + Telegram) | Investiguer rapidement | < 1h |
| Node Proxmox down | Intervention physique possible | ASAP |

---

## Checklist post-incident

Apres avoir resolu un incident :

- [ ] L'alerte est passee en "Resolved" dans Grafana
- [ ] La cause racine est identifiee
- [ ] Une action preventive est mise en place si necessaire (ex: GC automatique, plus de RAM)
- [ ] Ce runbook est mis a jour si la procedure etait manquante ou incorrecte
