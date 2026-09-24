# Runbook — Browallia

## État déclaré

Browallia est réservée comme VMID `161` sur Daisy avec 4 vCPU, 8192 Mio de RAM et 64 Gio sur `local-zfs`. Son lifecycle reste `missing` tant que le provisioning n'a pas été exécuté et certifié.

## Séquence de reconstruction cible

```text
provision → restore → apply → check
```

1. Créer ou converger la VM depuis Marigold après confirmation explicite.
2. Installer Debian 12 et l'accès Tailscale privé.
3. Restaurer le profil, le keyring et l'état Broker lorsqu'un backup existe.
4. Converger desktop, Chrome, KasmVNC, Broker et unités systemd.
5. Exécuter les checks identité, GUI, CDP, services, backup et failed units.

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
- Tailscale Serve, ACL et identité sont des mutations séparées.
- Notion est synchronisé séparément après disponibilité réelle.
- Le backup doit être certifié avant le retrait du profil scraping de Marigold.
- La destruction exige une approbation utilisateur distincte.

## Rollback avant cutover

Tant que le runtime Marigold reste autoritaire, arrêter Browallia n'affecte pas la capacité existante. Aucun profil ne doit être synchronisé ou utilisé simultanément par les deux machines.
