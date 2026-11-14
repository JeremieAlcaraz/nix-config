# Runbook — Mimosa

Mimosa is the NixOS web VM on Iris and owns the J12Z website under `services/j12zdotcom/`.

## Démarrage Proxmox

`spec.qemu.onboot: true` déclare le démarrage automatique. Vérification :
`just guest-onboot mimosa check`. Convergence autorisée :
`just guest-onboot mimosa apply mimosa:103` (aucun redémarrage).

## Read-only checks

```bash
just host-check mimosa
nix flake check --no-build
```

## Deployment

Build the Mimosa closure on Magnolia, then switch on Mimosa using `nixos-rebuild switch --flake .#mimosa` so the closure substitutes from Magnolia's cache. The `j12zdotcom` repository README and `.gitea/workflows/deploy.yml` describe the site deployment; see [the J12Z service documentation](./services/j12zdotcom/README.md) for the declared service.

For authentication behind the public gateway, verify the canonical HTTPS URL, proxy trust configuration, secure cookies and OAuth callbacks. Trust forwarded client addresses only from known proxies, and check that maintenance rules do not inadvertently block authentication routes.

The first deployment of the editorial fast-release boundary also requires the dedicated Cloudflare Cache Purge token and zone ID in the Mimosa SOPS manifest. After that one normal NixOS switch, content-only activation and rollback do not rebuild NixOS or restart Astro, Core or SurrealDB.

## Studio Surrealist privé

### Reprise automatique de la publication

`surrealist-web.nix` déclare `tailscale-serve-j12z-surrealist.service` et son
timer. Le contrôle démarre au boot puis toutes les minutes. Il vérifie le socket
local, la redirection TCP 443 → 8443 et l'annonce du service, puis répare
uniquement ce qui manque. Un échec est réessayé toutes les 15 secondes. Il ne
réinitialise pas Tailscale et ne draine pas les connexions existantes.

Le 27 octobre 2026, le site répondait localement mais l'annonce était absente.
Le contrôleur a été installé immédiatement sous `/etc/systemd/system.attached/`
(chemin de recherche systemd persistant, de priorité inférieure aux unités
NixOS), avec le helper sous `/etc/j12z-surrealist-recovery/reconcile.sh` et les
liens `multi-user.target.wants/` et `timers.target.wants/`. Les modèles de ces
unités sont dans `services/j12zdotcom/systemd/`. Cette installation ciblée évite
une activation globale depuis le checkout Magnolia qui comporte des changements
locaux. Lors d'une prochaine activation NixOS du module corrigé, ses unités
prennent la priorité ; les deux fichiers et leurs liens sous `system.attached`
ainsi que le helper de secours peuvent alors être retirés après vérification.

Pour un arrêt volontaire de la publication, arrêter d'abord le timer **et** le
service avant de drainer, sinon la réconciliation rétablira l'annonce :

```bash
ssh mimosa 'sudo systemctl stop tailscale-serve-j12z-surrealist.timer tailscale-serve-j12z-surrealist.service'
```

Pour reprendre :

```bash
ssh mimosa 'sudo systemctl start tailscale-serve-j12z-surrealist.service tailscale-serve-j12z-surrealist.timer'
```


L'état déclaré ajoute Caddy sur `127.0.0.1:8443`, le certificat ACME DNS-01, le DNS A vers le TailVIP `192.0.2.20` et `svc:j12z-surrealist:443`. Le service existant `svc:j12z-surrealdb:8000` reste inchangé.

Le 27 octobre 2026, le CNAME vers MagicDNS a été remplacé par cet enregistrement
A : Homarr renvoyait `ENOTFOUND` alors que le service était accessible en TCP.
Le helper DNS accepte la migration du seul CNAME Surrealist portant son commentaire
de gestion ; les conflits de types non gérés sont refusés. La configuration
NixOS est corrigée. En attendant son activation, le drop-in persistant
`/etc/systemd/system.attached/j12z-surrealist-cloudflare-dns.service.d/tailvip.conf`
applique le modèle `systemd/surrealist-dns-tailvip.conf`. Le helper est sous
`/etc/j12z-surrealist-recovery/` et l'interpréteur Python existant est conservé par
`/nix/var/nix/gcroots/j12z-surrealist-dns-python`. Retirer ce drop-in, cette copie
du helper et la racine GC après activation et vérification du module NixOS
corrigé. Si le service Tailscale est recréé, vérifier son TailVIP et modifier
`tailscaleServiceIPv4` ainsi que le drop-in s'il est encore présent.

Validation hors ligne :

```bash
just inventory-guardrails-host mimosa
# Sur Magnolia uniquement :
nix build .#nixosConfigurations.mimosa.config.system.build.toplevel
```

Après approbation explicite des mutations DNS, Tailscale et NixOS :

```bash
# 1. préconstruire sur Magnolia, puis switcher sur Mimosa selon le flux ra/da habituel
# 2. appliquer policy, TailVIP et publication TCP brut
just ts-service-add j12z-surrealist mimosa 8443 tag:newmachine tcp

ssh mimosa 'tailscale serve status --json'
curl -fsSI https://surrealist.jeremiealcaraz.com/
curl -fsS https://surrealist.jeremiealcaraz.com/health
curl -fsS https://surrealist.jeremiealcaraz.com/version
```

Rollback : drainer d'abord uniquement le service Surrealist avec `just ts-service-drain j12z-surrealist mimosa apply`, puis réactiver la génération NixOS précédente sur Mimosa. L'enregistrement A privé restant ne publie aucun backend après le drain ; sa suppression Cloudflare éventuelle reste une mutation explicite séparée. Ne jamais réinitialiser l'identité Tailscale de Mimosa.

L'identité navigateur est réconciliée par `j12zdotcom-surrealist-editor.service`. Contrôles non destructifs :

```bash
./hosts/mimosa/services/j12zdotcom/scripts/surrealist-endpoint-smoke.sh
ssh mimosa 'systemctl status j12zdotcom-surrealist-editor.service --no-pager'
ssh mimosa 'journalctl -u j12zdotcom-surrealist-editor.service -n 50 --no-pager'
ssh mimosa 'ss -ltn | grep -E "127.0.0.1:(8000|8443)"'
```

Le journal doit uniquement indiquer `user=surrealist_editor scope=prod/j12z role=EDITOR`, jamais le mot de passe. Pour une rotation, modifier `j12zdotcom_surrealist_editor/password` avec SOPS puis déployer Mimosa ; vérifier ensuite que l'ancien secret est refusé. Pour une révocation permanente, désactiver d'abord le reconciler dans Nix, déployer, puis supprimer l'utilisateur au niveau database. Voir `services/j12zdotcom/README.md` pour la commande de copie presse-papiers et les champs de connexion.

Limitations attendues : GraphQL n'est pas configuré ; l'import production est refusé à `EDITOR` ; Functions et Parameters sont vides. Un export opérateur doit toujours utiliser `--only`, une liste explicite de tables et `--records false` sauf besoin approuvé. Ne jamais exporter des tables contenant de la PII dans le dépôt, les logs ou un artefact CI.

Fallback Surrealist Desktop :

```text
Protocol: ws
Hostname: host.tailnet.example:8000
Namespace: prod
Database: j12z
Auth level: Database
Username: surrealist_editor
```

Vérifier d'abord `curl -fsS http://host.tailnet.example:8000/health`. Le fallback utilise la même identité database-level et n'autorise pas root.

### Rollback du studio

Le package SPA ne possède aucun état serveur. Un rollback du studio ne restaure donc jamais la base : la restauration SurrealDB reste la procédure Restic séparée décrite plus bas.

1. Pour couper immédiatement l'accès navigateur, drainer uniquement `j12z-surrealist` avec le workflow déclaré `just ts-service-drain j12z-surrealist mimosa apply`. Cette mutation nécessite une approbation explicite.
2. Identifier la génération courante et une génération candidate :

   ```bash
   ssh mimosa 'readlink -f /run/current-system; sudo nix-env --list-generations -p /nix/var/nix/profiles/system'
   ```

3. Conserver le chemin courant, activer temporairement la candidate avec son `switch-to-configuration test`, puis exécuter le smoke endpoint. Cette activation runtime nécessite une approbation explicite :

   ```bash
   current=/nix/store/...-nixos-system-mimosa-...
   candidate=/nix/var/nix/profiles/system-<generation>-link
   sudo "$candidate/bin/switch-to-configuration" test
   # smoke Surrealist
   sudo "$current/bin/switch-to-configuration" test
   ```

4. Pour rendre le rollback permanent, rétablir le commit infrastructure retenu, préconstruire Mimosa sur Magnolia, puis switcher Mimosa selon le flux cache-first habituel.
5. Après retour : vérifier SPA, `/health`, `/version`, deux upgrades `/rpc`, l'identité `EDITOR`, le fallback Desktop et l'absence d'unités en échec.

Ne jamais utiliser un rollback du studio comme substitut à une restauration de données. Ne jamais réinitialiser Tailscale ou élargir le proxy pendant un incident.

## Editorial static releases

The full validation, upload, activation, status and rollback procedure is documented in [`services/j12zdotcom/README.md`](./services/j12zdotcom/README.md).

Read-only status:

```bash
ssh mimosa 'sudo j12z-content-release status --root /var/lib/j12zdotcom-content-releases'
```

Activation and rollback are explicit runtime mutations and must use the declared systemd units; never replace `current` manually.

## Renouvellement mensuel des tickets roses J12Z

Le renouvellement métier est mensuel et idempotent. Un timer de sécurité l'appelle chaque jour à 06:05 Europe/Paris afin qu'une indisponibilité temporaire le premier du mois se corrige automatiquement dès le prochain passage.

Contrôles non destructifs :

```bash
ssh mimosa 'systemctl list-timers j12zdotcom-monthly-rose-tickets.timer --all --no-pager'
ssh mimosa 'systemctl status j12zdotcom-monthly-rose-tickets.timer --no-pager'
ssh mimosa 'journalctl -u j12zdotcom-monthly-rose-tickets.service -n 50 --no-pager'
```

Rattrapage manuel déclaré :

```bash
ssh mimosa 'sudo systemctl start j12zdotcom-monthly-rose-tickets.service'
ssh mimosa 'sudo systemctl status j12zdotcom-monthly-rose-tickets.service --no-pager'
```

Une première exécution réussie dans le mois indique `status=credited`. Les exécutions suivantes doivent indiquer `status=already-current` avec `updated=0`. Toute erreur HTTP, réponse invalide ou absence de secret fait échouer l'unité ; systemd réessaie toutes les 15 minutes et Promtail collecte le journal d'erreur.

Le renouvellement remet le solde à au moins la quantité de campagne sans diminuer un crédit rose exceptionnel supérieur.

## Backup et restauration SurrealDB

La base `j12zdotcom` reste colocalisée sur Mimosa et n'écoute que sur `127.0.0.1:8000`. Un export logique cohérent est sauvegardé chaque jour par Restic dans `rclone:gdrive_crocus:mimosa-j12zdotcom-surrealdb`.

Contrôles non destructifs :

```bash
ssh mimosa 'systemctl list-timers "j12zdotcom-surrealdb-restic-*" --all --no-pager'
ssh mimosa 'sudo journalctl -u j12zdotcom-surrealdb-restic-backup.service -n 100 --no-pager'
ssh mimosa 'sudo systemctl start j12zdotcom-surrealdb-restic-check.service'
ssh mimosa 'sudo j12zdotcom-surrealdb-restic-restore-smoke'
```

Le smoke test restaure le dernier snapshot dans un répertoire temporaire, démarre une instance SurrealDB en mémoire sur `127.0.0.1:8099`, importe l'export et vérifie les tables. Il ne modifie jamais la base de production.

Rétention : 7 snapshots quotidiens, 4 hebdomadaires et 6 mensuels. Voir [`../../docs/reference/restore-strategy.md`](../../docs/reference/restore-strategy.md) pour la procédure de reprise.

## Recovery

Bootstrap with `.#mimosa-bootstrap` only when required, deploy the full Mimosa closure, restore secrets through SOPS, restore the latest coherent SurrealDB export before starting the application when production data is lost, then verify the web endpoints. VM creation, boot, destructive data restoration and DNS changes require separate approval.
