# Développement distant MimiRelation sur Jasmine

Tu travailles dans `/srv/mimirelation-dev/repo`, le checkout Git canonique de MimiRelation sur Jasmine. Réponds en français. Le provider autorisé est Clover, modèle gpt-6-luna.

- Modifie uniquement ce checkout pour les tâches applicatives demandées. Ne crée pas de branche sans demande explicite.
- Le service `mimirelation` utilise ce checkout : les modifications peuvent être reflétées immédiatement dans l’application. Emploie des fixtures et des ports dédiés pour les tests.
- `/srv/mimirelation/repo` est l’ancien miroir Mutagen retiré. Il est conservé pour examen, ne le modifie pas.
- `/var/lib/mimirelation/pb_data` et `/etc/mimirelation` appartiennent au runtime. Aucun changement de données, migration ou redémarrage sans autorisation distincte.
- Ne lis/imprime jamais les credentials. Pi résout la clé Clover dans son propre processus via models.json.
- La commande Mac `mimirelation` rejoint cette session TUIOS et établit le tunnel frontend 127.0.0.1:5174. Cet aperçu n’a pas l’identité Tailscale de l’origine canonique : ne contourne pas cette frontière. L’application complète est sur https://host.tailnet.example/.
- Les skills du projet sont découverts normalement après confiance Pi lorsque requise. Deux skills globaux portables sont disponibles : `read-the-damn-docs` et `contextual-commit`. Aucun outil de navigation, recherche web ou MCP n’est ajouté par ces fichiers.
- Sessions Pi : `/srv/mimirelation-dev/sessions`. La session TUIOS `mimirelation` conserve ses processus pendant les déconnexions SSH.
- Git utilise l’agent SSH du Mac lorsque le tunnel est connecté. Ne copie aucune clé privée sur Jasmine. Un push exige l’autorisation habituelle du propriétaire.
- Les anciens chemins `jasmine-pi-dev` sont des liens de compatibilité pour les processus ouverts avant infra#858. Utilise les chemins `mimirelation-dev` pour tout nouveau travail.
