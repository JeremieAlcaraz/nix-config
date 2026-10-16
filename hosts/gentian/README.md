# Gentian — lab de recette agents#150

Déclaration temporaire **publiée avant runtime** pour exercer le véritable workflow durable. Cible autorisée : Daisy / CT 162, Debian 12, 2 CPU, 2048 MiB RAM, 512 MiB swap, 8 GiB local-zfs, onboot/protection false. Ne pas promouvoir ce lab en service permanent.

Aucune application, aucun port publié, aucune donnée métier ou restauration. Sauvegarde non requise car reconstruction jetable. Dépendances applicatives revues : aucune ; SSH/Tailscale sont des capacités d’administration, pas des workloads fournisseurs.

Notion Machines interrogé en lecture seule pour le nom exact gentian : résultat vide, has_more false. Aucune page créée pour ce lab jetable, aucune mutation Notion.

Commandes : `just host-provision gentian` (dry-run), `just host-provision gentian apply` avec fichier de clé persistant à usage unique et autorisation explicite ; `just host-check gentian` en lecture seule. Les scripts partagés existants restent inchangés.

Voir [le runbook](runbook.md). Le lab et sa déclaration seront retirés après vérification, avant la recette temporaire CT 163. Preuves conservées dans agents#150 et son skill, pas dans un faux host durable restant dans la flotte.
