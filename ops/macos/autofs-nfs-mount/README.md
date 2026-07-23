# macOS autofs NFS mount helper

Ce helper conserve une recette reproductible pour déclarer ou retirer un montage NFS à la demande sur macOS, sans conserver un partage mort dans l'état live de Marigold.

## Installer un montage

```bash
sudo ./ops/macos/autofs-nfs-mount/install.sh \
  archive \
  ~/archive-storage \
  archive-host:/srv/storage
```

Le script :

- crée `/etc/auto_<name>` ;
- ajoute une entrée directe et marquée dans `/etc/auto_master` ;
- sauvegarde les fichiers système avant modification ;
- recharge autofs avec `automount -vc`.

## Vérifier

```bash
./ops/macos/autofs-nfs-mount/check.sh archive ~/archive-storage
```

L'accès au chemin déclenche le montage à la demande.

## Retirer l'activation live

```bash
sudo ./ops/macos/autofs-nfs-mount/remove.sh \
  archive \
  ~/archive-storage
```

Le retrait supprime uniquement la map ciblée et sa ligne dans `auto_master`. La recette reste versionnée ici pour réutilisation future.

## Ancien partage Poppy

L'ancien état live utilisait :

```text
name: nfs_vm
mount-point: ~/poppy-storage
source: poppy:/srv/storage
```

Poppy étant retiré, ce montage doit rester absent de Marigold. Pour reconstruire volontairement un stockage NFS similaire, utiliser un nouveau nom d'hôte et appeler `install.sh` avec la nouvelle source.
