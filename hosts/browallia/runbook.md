# Runbook — Browallia

## État déclaré

Browallia est active comme VMID `161` sur Daisy avec 4 vCPU, 8192 Mio de RAM et 64 Gio sur `local-zfs`. La base Debian 12, cloud-init, QEMU Guest Agent, SSH, l'identité Tailscale et la GUI Chrome persistante ont été certifiés le 24 septembre 2026. Le Broker minimal et les publications privées GUI/API ont été certifiés le 25 septembre 2026.

Identité Tailscale attendue :

```text
name:        host.tailnet.example
tag:         tag:newmachine
key expiry:  disabled
SSH:         enabled
```

## Séquence de reconstruction cible

```text
provision → restore → apply → check
```

1. Créer ou converger la VM depuis Marigold après confirmation explicite.
2. Installer Debian 12 et l'accès Tailscale privé.
3. Converger Xfce, keyring, Chrome et KasmVNC avec `services/browser-platform/gui/apply.sh`.
4. Restaurer le profil, le keyring et l'état Broker lorsqu'un backup existe.
5. Converger le Broker avec `services/browser-platform/broker/apply.sh`.
6. Publier les deux services privés avec `services/browser-platform/publication/apply.sh`.
7. Exécuter les checks identité, GUI, Broker, ACL, CDP, services, backup et failed units.
8. Installer et restaurer le profil Google Workspace professionnel selon [le runbook gogcli](services/gogcli/README.md), puis vérifier l'authentification.

## Avant le premier provisioning

- Confirmer que VMID `161` reste libre dans Proxmox et dans l'inventaire Git.
- Confirmer que le nom `browallia` n'existe ni dans Proxmox ni dans Tailscale.
- Vérifier la capacité Daisy et `local-zfs`.
- Implémenter et tester `scripts/provision.sh` en dry-run.
- Choisir la source Debian 12 et documenter son checksum.
- Préparer les credentials via un canal séparé ; aucun secret ne doit entrer dans Git.
- Obtenir une approbation explicite avant toute création de VM.

## Barrières de sécurité

- Aucun apply implicite.
- CDP reste loopback-only.
- L'identité Tailscale se configure par ID stable avec l'OAuth SOPS du dépôt ; jamais par sélection ambiguë du hostname.
- `ts-device-configure.py` est dry-run par défaut, remplace explicitement le jeu complet de tags et vérifie ses postconditions.
- Tailscale Serve et les ACL convergent uniquement via `ops/tailscale/services.json` et le module `publication/`.
- `svc:browser` reste réservé aux membres du tailnet et exige aussi Basic auth.
- `svc:browser-broker` accepte uniquement Marigold et Petunia au niveau réseau et exige aussi un bearer token.
- Funnel reste interdit.
- Notion est synchronisé séparément après disponibilité réelle.
- Le backup doit être certifié avant le retrait du profil scraping de Marigold.
- La destruction exige une approbation utilisateur distincte.

## Rollback avant cutover

Tant que le runtime Marigold reste autoritaire, arrêter Browallia n'affecte pas la capacité existante. Aucun profil ne doit être synchronisé ou utilisé simultanément par les deux machines.
