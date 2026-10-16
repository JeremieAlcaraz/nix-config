# Recette et retrait Gentian

Autorisation de Jérémie : accord sur les deux cibles, publication ciblée et double recette avec nettoyage. Ne pas cibler CT 102 ni une autre machine.

1. Relire collisions Proxmox/Tailscale et archive Debian 12 sur Daisy. Déclaration et checks publiés avant création.
2. Générer une clé via le helper infra avec `--persistent-device`, dans un dossier privé 0700 / fichier 0600. Conserver ID non secret et logs privés. Aucun identifiant OAuth copié dans le CT.
3. `LXC_TAILSCALE_AUTHKEY_FILE=/chemin/prive/authkey just host-provision gentian apply`.
4. `just host-check gentian` puis `just host-provision gentian check` ; vérifier ressources/config/identité, SSH réel et services sans unité en échec. Aucun apply applicatif nécessaire.
5. Capturer l’ID Tailscale via `scripts/tailscale/ts-device-find.py --hostname gentian` et les volumes propres via la config Proxmox. Nettoyer la clé locale et révoquer par ID si nécessaire.
6. Après nouvelle vérification CT 162 = gentian, `just destroy 162 daisy` depuis le provider. Vérifier absence CT et volumes propres.
7. Supprimer le seul appareil par ID avec le helper `ts-device-delete.py --device-id <id> --expect-hostname gentian --apply`, après dry-run. Confirmer absence via le helper find --allow-zero ; aucune erreur de lecture ne prouve l’absence.
8. Retirer cette déclaration et les seules vues générées impactées via commit/push ciblé autorisé. Ne pas toucher les modifications concurrentes. Conserver les preuves dans agents#150.

En cas d’erreur/timeout : arrêter la série, inspecter les ressources, ne pas rejouer la création. Aucun restore, VIP ou nouvelle autorisation d’un autre host.
