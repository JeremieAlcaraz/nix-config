# Begonia — workspace mimicompo

Le dépôt Gitea `jeremiealcaraz/mimicompo` reste la source de vérité. Le checkout de développement est `/srv/mimicompo-dev/mimicompo`, préparé par le module commun de workspace (infra#862) à partir de la déclaration de `../../capabilities.yaml`. L'agent `mimicompo-agent` utilise le Pi global de l'infra, avec un profil et des sessions distincts dans `/srv/mimicompo-dev`. Les ressources métier du projet vivent dans `.pi/` du checkout, sans secret.

Git utilise une clé de déploiement dédiée au dépôt `mimicompo` ; l'API utilise le bot commun `gitea-workspace`. Voir [les secrets](../../secrets/README.md).

## Accès depuis le Mac

```sh
just workspace attach begonia mimicompo
```

La session TUIOS `mimicompo` reste active après fermeture du client SSH.

## Reconstruction

1. Préparer les accès (infra#876) : restaurer la clé Git depuis l’item 1Password dédié, vérifier les droits du bot avant de préparer la configuration API, puis préparer `known_hosts` depuis une source de confiance. Voir [le contrat de secrets](../../secrets/README.md). Le mot de passe Restic est préparé séparément avant la sauvegarde.
2. Préparer le Pi global (`just pi`, socle commun, infra#863) et TUIOS (`just tuios install begonia`).
3. `just capabilities validate`, puis examiner `just workspace plan begonia mimicompo` avant `apply` avec l'empreinte revue. Vérifier ensuite `just workspace access-check begonia mimicompo`.
4. `just workspace terminal-plan begonia mimicompo`, puis `terminal-start`.
5. Sauvegarde et restauration isolée : voir [le contrat de backup](workspace-backup.md).

Chaque étape runtime demande sa propre approbation.
