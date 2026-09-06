# Runbook — Bluebell

## Rôle

Bluebell exécute KiwiFS depuis le miroir de code Mutagen et sert le contenu depuis un checkout Git durable distinct. Marigold pilote les opérations déclaratives ; Gitea reste l’autorité durable.

```text
code    /srv/j12zcontent/repo/apps/kiwifs   Mutagen one-way, reconstructible
legacy  /srv/j12zcontent/repo/content       figé, read-only, rollback
content /var/lib/content/repo/content       Git durable, hors Mutagen
runtime /var/lib/content/runtime            état KiwiFS reconstructible
```

## Préflight sans mutation

```bash
cd ~/code/infra
just lxc-host-layout-check bluebell full
just inventory-validate --strict
just content-workspace-plan
just content-sync-migrate
just host-apply bluebell
```

Les trois dernières commandes ne contactent aucun host dans leur mode par défaut.

## Reconstruction initiale du host

Après commit/push et approbation explicite du provisioning :

```bash
LXC_TAILSCALE_AUTHKEY_FILE=/chemin/local/key \
  just host-provision bluebell apply
just host-apply bluebell prerequisites
```

Le mode `prerequisites` installe les runtimes épinglés et crée les racines vides. Il ne clone aucun contenu, ne configure aucun credential et ne démarre pas KiwiFS.

## Frontières de mutation #761

Chaque étape suivante exige une approbation distincte. Ne jamais les chaîner dans un `all apply`.

### 1. Initialiser le workspace Git durable

```bash
just content-workspace-plan
# approbation exacte de la création de /var/lib/content/repo
just content-workspace-apply
just content-workspace-check
```

L’apply crée localement un `git bundle` de `refs/heads/main`, puis l’envoie via Tailscale SSH. Seuls les objets déjà commités sont inclus : les modifications et fichiers non suivis du checkout Marigold ne peuvent pas entrer dans le bundle.

Bluebell clone atomiquement ce bundle vers `/var/lib/content/repo`, configure l’URL Gitea sans credential, impose `contentdev:contentdev`, vérifie la branche `main`, l’absence de dépôt `content/.git`, la propreté du checkout et la frontière de staging `content/**`. Un workspace existant inattendu n’est jamais écrasé.

### 2. Remplacer le miroir par la session code-only

Mutagen verrouille les ignores lors de la création d’une session. Ajouter `/content` nécessite donc une nouvelle session ; l’ancienne est pausée et préservée, jamais reset ni terminée.

```bash
just content-sync-migrate
# approbation exacte de la mutation LaunchAgent + Mutagen
just content-sync-migrate apply content-code-only
just content-sync-check
```

La nouvelle session `j12z-content-code-bluebell` utilise un state directory distinct et ignore `/content`. Selon le contrat Mutagen, un chemin ignoré n’est ni scanné, ni propagé, ni supprimé : l’ancien `/srv/j12zcontent/repo/content` reste donc disponible comme rollback read-only.

Rollback Mutagen séparé :

```bash
just content-sync-migrate rollback restore-legacy
```

Ce rollback pause la nouvelle session et reprend l’ancienne sans supprimer les états ni le contenu Beta.

### 3. Pointer le runtime vers le workspace durable

```bash
just host-apply bluebell
# approbation exacte du restart systemd
just host-apply bluebell apply
```

L’apply refuse de démarrer sans marqueur Git, checkout propre et session Mutagen conforme. Le code continue de s’exécuter depuis `/srv/j12zcontent/repo/apps/kiwifs`, tandis que `KIWIFS_CONTENT_ROOT` vise `/var/lib/content/repo/content`.

À la fin de #761 :

- `KIWIFS_VERSIONING=none` ;
- le workspace durable est monté read-only pour le service ;
- les créations, modifications et suppressions via l’API échouent ;
- l’ancien contenu Mutagen reste lui aussi read-only ;
- les listeners restent `127.0.0.1:3333` et `127.0.0.1:5174`.

Le credential Gitea, `KIWIFS_VERSIONING=git` et les droits d’écriture ne sont activés qu’au cutover #763.

## Vérification

```bash
just content-workspace-check
just content-sync-check
just host-check bluebell
just content-runtime-readonly
just content-runtime-smoke
```

Les checks vérifient les deux racines, l’ownership, le remote sans secret, la propreté Git, la frontière `content/**`, l’exclusion Mutagen `/content`, systemd, Air/Vite, les healthchecks, les listeners loopback, `svc:content` et l’absence de Funnel.

## Exploitation

```bash
just content-runtime-status
just content-runtime-logs
just content-runtime-check
just content-runtime-smoke
just content-runtime-restart
```

URL privée : `https://host.tailnet.example`.

## Pannes et rollback

### Workspace absent ou invalide

Ne pas démarrer le runtime et ne pas créer manuellement un dépôt imbriqué. Examiner `/var/lib/content`, puis rejouer seulement `content-workspace-apply` après approbation. Le script refuse tout écrasement.

### Session Mutagen déconnectée

```bash
just content-sync-status
just content-sync-resume
just content-sync-flush
```

Ne jamais éditer le miroir Beta et ne jamais utiliser une synchronisation bidirectionnelle.

### Régression après bascule runtime

Utiliser `hosts/bluebell/scripts/rollback-runtime.sh` après approbation. Le rollback arrête `content.service` et reprend l’unité historique contre la copie Mutagen préservée.

## Limites

- aucune mutation Tailscale dans ce runbook ;
- aucun Funnel ou accès public ;
- aucun secret dans Git, le bundle ou systemd ;
- aucun stash, reset, rebase, commit ou push automatique ;
- aucune suppression automatique d’un workspace, d’une session Mutagen ou de son state directory ;
- aucune modification d’Azalea, Acacia ou des dotfiles.
