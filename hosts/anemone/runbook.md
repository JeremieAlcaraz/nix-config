# Runbook — anemone

## Objectif

Créer et valider le host LXC privé destiné à PocketBase sans installer le runtime applicatif ni importer de données MimiFit.

## Provisionner

Depuis `marigold` :

```bash
cd ~/code/infra
just anemone-provision
```

Le script :

1. vérifie que le CTID `132` est libre ou déjà attribué à `anemone` ;
2. crée un full clone de `seedling` CT106 via `pve-ct-provider` si nécessaire ;
3. converge les ressources de base, le démarrage automatique et les tags Proxmox ;
4. laisse le CT démarré pour la validation Tailscale.

## Vérifier

```bash
just anemone-check
just crocus-lxc-check
```

Résultats attendus :

- CT132 démarré et configuré avec hostname `anemone` ;
- 2 vCPU, 2048 Mio RAM, 2048 Mio swap, `onboot=1` ;
- rootfs de full clone indépendant de `basevol-106-disk-0` ;
- hostname OS et identité Tailscale égaux à `anemone` ;
- SSH et Tailscale actifs, aucune unité systemd en échec ;
- aucun PocketBase sur le port 8090 ;
- aucun Docker, Podman ou containerd installé/actif.

## Connexion

```bash
tailscale ssh root@anemone
```

L'adresse IP observée est aussi enregistrée dans `inventory.yaml` et dans Notion Machines.

## Recréation

La suppression d'un CT est volontairement hors du script de provisioning. Après confirmation explicite d'une opération destructive :

```bash
cd ~/code/pve-ct-provider
just destroy 132
cd ~/code/infra
just anemone-provision
just anemone-check
```

Les futures données `pb_data` devront être restaurées séparément ; cette issue n'en crée aucune.
