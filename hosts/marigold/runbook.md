# Runbook — Marigold

Marigold is the physical macOS development workstation managed by nix-darwin. It is the controller for this infrastructure repository.

## Read-only checks

```bash
just host-check marigold
nix flake check --no-build
```

## Apply

```bash
darwin-rebuild switch --flake .#marigold
```

A Darwin switch changes the local workstation and must be intentionally invoked outside repository-only migrations.

## Google Drive mount

Le montage `~/gdrive` est déclaré par `nix/home/marigold-rclone-gdrive.nix` et servi par le LaunchAgent `com.jeremie.rclone-gdrive`.

Vérification sans mutation :

```bash
~/.local/bin/gdrive-status
rclone lsd gdrive_root: --max-depth 1
```

Le client OAuth et le jeton ne doivent jamais entrer dans le Nix store. Si Google renvoie `invalid_grant` ou annonce que le projet OAuth a été supprimé, utiliser le flux reproductible suivant, qui sauvegarde la configuration avant mutation et n'affiche jamais les valeurs déchiffrées :

```bash
hosts/marigold/scripts/converge-rclone-oauth.sh dry-run
hosts/marigold/scripts/converge-rclone-oauth.sh apply
```

Le script converge les remotes depuis le client OAuth dédié chiffré dans `hosts/marigold/secrets/marigold.yaml`, teste `gdrive_root:` et `gdrive_backup:`, puis relance le LaunchAgent.

## Montages NFS autofs optionnels

Les montages NFS temporaires ne doivent pas rester actifs quand leur serveur disparaît. La recette générique et reproductible se trouve dans `ops/macos/autofs-nfs-mount/`.

L'ancien partage `poppy:/srv/storage` sous `~/poppy-storage` doit rester absent de l'état live. Pour retirer une activation héritée :

```bash
sudo ops/macos/autofs-nfs-mount/remove.sh nfs_vm ~/poppy-storage
```

Sa configuration historique reste documentée dans le helper pour pouvoir reconstruire un montage similaire vers un futur serveur.

## Bluebell MimiContent development mirror

Repository-only review:

```bash
just content-sync-apply
just content-sync-launchd-check
just content-sync-test
```

After commit/push and explicit runtime approval, only the canonical MimiContent profile may be operated:

```bash
just content-sync-apply apply
just content-sync-smoke
just content-sync-check
```

Operational commands use the `content-sync-*` recipes. The historical J12Z profiles are archived under `services/content-sync/legacy/`; they remain paused and expose no normal start, resume or apply recipe. Reset, termination, deletion or exceptional recovery of historical state requires separate approval and the #800 recovery procedure.

## Jasmine MimiRelation live mirror

Revue repository-only :

```bash
just mimirelation-sync-validate
just mimirelation-sync-apply
just mimirelation-sync-test
```

Après vérification de la frontière Jasmine et approbation runtime distincte :

```bash
just mimirelation-sync-apply apply
just mimirelation-sync-smoke
just mimirelation-sync-check
```

Le profil crée `mimirelation-jasmine` depuis `~/code/mimirelation` vers `/srv/mimirelation/repo`. Son état, ses logs, son `known_hosts` et son LaunchAgent sont isolés des autres miroirs. Il ne touche jamais `/var/lib/mimirelation/pb_data`, Process Compose ou Tailscale Serve.

## Buttercup Mimibook live mirror

Repository-only review:

```bash
just mimibook-live-prepare
just mimibook-sync-apply
just mimibook-sync-test
```

Après provisioning de Buttercup et approbations runtime distinctes :

```bash
just mimibook-live-prepare apply
just mimibook-sync-apply apply
just mimibook-sync-smoke
just mimibook-sync-check
```

Le premier apply distant crée uniquement l’utilisateur `mimibook` et les chemins `/srv/mimibook/repo`, `/var/cache/mimibook` et `/var/lib/mimibook`. Le second installe le Mutagen épinglé sous `~/.local/libexec/mimibook-sync`, active `com.jeremiealcaraz.mimibook-sync` et crée/reprend `mimibook-buttercup`.

Commandes d’exploitation :

```bash
just mimibook-sync-status
just mimibook-sync-monitor
just mimibook-sync-flush
just mimibook-sync-pause
just mimibook-sync-resume
just mimibook-sync-stop
```

`stop` met en pause sans supprimer la session. Les commandes destructives reset/terminate ne sont pas exposées. Le miroir n’est pas un backup et ne modifie jamais Git.

## Crocus Proxmox auto-login (Chromium)

Runbook détaillé : [`browser/crocus-autologin/runbook.md`](./browser/crocus-autologin/runbook.md).
Extension locale qui clique « Login » avec le realm `tailscale` sur Crocus ;
secours `https://host.tailnet.example/?manuel` puis `root@pam`.

## Recovery

Restore access to the repository and SOPS age material, install Nix and nix-darwin, then apply `.#marigold`. Keep machine-specific secrets out of Git.
