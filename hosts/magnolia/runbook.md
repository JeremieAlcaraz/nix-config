# Runbook — Magnolia

Magnolia is NixOS VM 100 on Muscari and provides the fleet binary cache. It is the build and deployment orchestrator for NixOS hosts.

## Démarrage Proxmox

`spec.qemu.onboot: true` déclare le démarrage automatique. Vérification :
`just guest-onboot magnolia check`. Convergence autorisée :
`just guest-onboot magnolia apply magnolia:100` (aucun redémarrage).

## Read-only checks

```bash
just host-check magnolia
nix flake check --no-build
```

## Deployment workflow

From Magnolia, `ra` builds all target closures and fills the cache; `da` asks each reachable target to switch locally. Do not run `nixos-rebuild switch --flake .#<other-host>` locally on Magnolia.

## Entretien du cache Nix (#913)

- L’optimiseur NixOS tourne le dimanche à 04 h 30 (heure locale, avec la gigue du module). Une exécution manquée n’est pas rattrapée. Il déduplique les fichiers identiques par liens physiques, sans supprimer de chemins du store ni de générations. Ne pas le lancer pendant un build ou une mise en production planifiée.
- Ne pas activer de GC automatique sur ce cache. Un chemin non enraciné n’est pas nécessairement obsolète : en novembre 2026, 240 sorties `nixos-system-*` étaient dans cette catégorie. Avant tout GC, identifier les sorties encore nécessaires (déploiements et retours arrière), les protéger par des racines persistantes et vérifier qu’elles ont disparu du listing `--print-dead`. Ne pas utiliser `nix-collect-garbage -d` ni retirer les anciennes générations par défaut.
- À chaque intervention, comparer `df -h /` et `df -i /` avant/après ; lire `journalctl -u nix-optimise.service` et vérifier `systemctl list-timers nix-optimise.timer`. Tester `http://localhost:5000/nix-cache-info` et les `.narinfo` des fermetures de référence : système courant, retour arrière et un hôte client. Les tailles NAR de `--print-dead` ne sont pas des octets effectivement récupérables.
- Myosotis collecte l’occupation en octets et en inodes. Le seuil disque existant reste à 80 % ; les inodes sont à vérifier séparément (`node_filesystem_files_free` rapporté à `node_filesystem_files` pour `host="magnolia",mountpoint="/"`).

## Recovery

Recreate the VM only after explicit approval, deploy `.#magnolia`, restore required SOPS material, and verify that `nix-serve` exposes closures before resuming fleet deployments.
