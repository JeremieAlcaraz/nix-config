# Workspace distant — extraction en cours (#862)

`plan.py` est un premier validateur et générateur de plan **hors ligne**. Il ne crée pas de workspace, ne transmet aucun credential et ne modifie aucun host. Son schéma n'est pas encore un contrat stable ni branché à l'inventaire ou à `just`.

Le plan sépare les chemins Git et API, indique une commande SSH sans agent et prévoit la configuration du moteur de sauvegarde existant. La présence de chemins ne prouve ni que des clés ou un token existent, ni que les accès, sauvegardes ou restaurations fonctionnent. Le jeton API partagé `gitea-workspace` demeure dans l'item 1Password existant ; le plan ne contient jamais sa valeur.

Avant livraison de #862 : finir le contrat d'inventaire, le lanceur et ses variantes, la connexion TUIOS et SSH, le provisioning et la vérification des accès, la sauvegarde/restauration, puis tester deux workloads et les garde-fous. Ne pas remplacer ni redémarrer le workspace Jasmine existant.

Tests locaux : `python3 tests/inventory/test-remote-workspace-plan.py`.
