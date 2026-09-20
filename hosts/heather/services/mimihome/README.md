# Mimihome sur Heather

## Rôle

Héberger le workspace live privé canonique de recherche de logement avec une boucle HMR rapide, sans transformer Heather en checkout éditable.

```text
Marigold ~/code/mimihome
  -> Mutagen one-way-replica
  -> Heather /srv/mimihome/repo
  -> systemd -> Process Compose
       -> PocketBase 127.0.0.1:8090
       -> assistant  127.0.0.1:8091
       -> Vite HMR  127.0.0.1:5173
            -> Tailscale svc:mimihome HTTPS 443
```

## Frontières des issues

- infra #779 : identité, inventaire et provisioning du LXC uniquement ;
- infra #780 : miroir Mutagen et marqueur root-owned ;
- infra #781 : versions épinglées, systemd, Process Compose, checks et récupération ;
- infra #782 : snapshot, migration, backup et restore PocketBase ;
- infra #783 : `svc:mimihome`, Tailscale Serve et fiche Notion Machines.

#780 déclare le profil `hosts/marigold/services/mimihome-sync/live-mirror.json`, le bootstrap minimal et le marqueur `.MIMIHOME_MUTAGEN_MIRROR`. Le miroir reste du code reconstructible : il ne démarre rien et n’écrit jamais dans Git.

#781 déclare un service systemd unique qui supervise `process-compose.yaml` depuis le miroir. Les versions Node, pnpm, Process Compose et PocketBase sont épinglées avec checksums officiels. Les dépendances restent sous `/var/cache/mimihome`; un bind mount privé systemd les superpose sur le placeholder `node_modules` du miroir, dont le reste demeure en lecture seule.

L’assistant utilise Clover via un credential systemd. La source de vérité est la clé runtime existante de CLIProxyAPI sur Clover (CT 115), couverte par son backup Restic chiffré ; seule une copie root-owned `0600` existe dans `/etc/mimihome/model-api-key`. La valeur n’est jamais affichée ni committée. `models.json` lit uniquement `/run/credentials/mimihome.service/model-api-key`. Aucun `auth.json` persistant n’est autorisé : le SDK utilise seulement un fichier vide et éphémère sous `/run/mimihome`, recréé à chaque démarrage.

L’URL privée utilise une session PocketBase transparente : le navigateur appelle `/api/dev-session`, l’assistant lit l’email et le mot de passe du propriétaire depuis deux credentials systemd, puis renvoie un token PocketBase normal. Le formulaire de connexion disparaît sans ouvrir les règles des collections ni contourner l’owner scope. Les copies durables restent dans 1Password et les fichiers runtime root-owned `0600`.

Cette auto-session a été certifiée le 16 septembre 2026 : `/api/dev-session` répond `200`, l’annonce importée est visible sans formulaire, aucun secret n’apparaît dans le navigateur, le runtime/backup/publication reste sain, Mutagen a convergé bit à bit et le HMR WSS a reçu deux mises à jour CSS sans restart.

## Chemins prévus

- miroir reconstructible : `/srv/mimihome/repo` ;
- état durable : `/var/lib/mimihome` ;
- base PocketBase : `/var/lib/mimihome/pocketbase` ;
- état agent Pi : `/var/lib/mimihome/agent` ;
- caches et dépendances : `/var/cache/mimihome` et chemins exclus du miroir.

## Sécurité

- tous les listeners applicatifs resteront sur loopback ;
- aucune migration ne sera exécutée au démarrage ou au HMR ;
- `auth.json`, `.env*`, secrets, `pb_data`, `node_modules`, caches et builds seront exclus du miroir ;
- les secrets durables et leurs copies de récupération resteront dans 1Password ;
- aucune valeur secrète ni credential dérivé n’est déclaré dans Git.

## Commandes

Repository-only :

```bash
just mimihome-clover-credential
just mimihome-auto-session-credentials
just mimihome-runtime-apply
just mimihome-runtime-test
```

Après commit/push et approbations exactes séparées :

```bash
just mimihome-clover-credential apply MIMIHOME-CLOVER-HEATHER
just mimihome-runtime-apply apply
just mimihome-runtime-check
just mimihome-runtime-smoke
just mimihome-hmr-smoke
```

L’apply crée une frontière PocketBase vide avec `--automigrate=false` et `/var/lib/mimihome/runtime-migrations`, un répertoire volontairement vide distinct de `pb_migrations`. Migration, restauration, backup, Serve et Notion restent hors scope de l’apply runtime.

### Migration explicite MimiMacro

L’Inbox MimiMacro dépend des collections `mimimacro_clients` et `listing_imports`. Leur migration ne fait pas partie du hot reload. Le workflow vérifie les checksums des deux migrations, arrête le writer, crée une archive locale checksummée, applique uniquement les migrations PocketBase en attente, contrôle SQLite puis redémarre le runtime :

```bash
just mimihome-mimimacro-migrate
just mimihome-mimimacro-migrate apply MIMIHOME-MIMIMACRO-MIGRATIONS-HEATHER
just mimihome-runtime-check
```

## Données et backup #782

L’import atomique du snapshot local, le staging cohérent writer-stopped, le dépôt Restic `rclone:gdrive_capsule:mimihome`, le restore isolé et l’activation conditionnelle du timer sont déclarés dans [`backup/README.md`](./backup/README.md). La certification live #782 est réussie et `backup.configured` est vrai.

## Publication privée #783

`svc:mimihome` termine HTTPS sur le port 443 avant de relayer uniquement vers Vite sur `http://127.0.0.1:5173`. Vite conserve `/api` en same-origin vers PocketBase et l’assistant ; les ports 8090 et 8091 ne sont jamais publiés directement. Le plan sans mutation est `just mimihome-publication-apply`. L’apply exige commit, push et confirmation exacte `MIMIHOME-TAILSCALE-HEATHER`, puis `just mimihome-publication-check` vérifie la configuration Serve, le service-host, HTTPS, la route SPA, l’API et les listeners loopback.

La publication Tailscale a été certifiée le 15 septembre 2026 : auto-approbation convergée, endpoint HTTPS exact, API same-origin, route SPA, listeners loopback et HMR WSS réel validés depuis un navigateur (`[vite] connected` puis mises à jour de `/src/index.css` sans restart).

La fiche Notion Machines reste une mutation séparée et bornée par `just inventory-notion-sync plan "" heather`, puis par le hash exact du plan. Le vrai `page_id` est écrit dans `hosts/heather/inventory.yaml`; il ne doit jamais être inventé.
