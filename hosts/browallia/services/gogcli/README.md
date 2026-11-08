# gogcli professionnel sur Browallia

Les agents du compte Linux `jeremie` utilisent Google Workspace avec le profil isolé `pro` et le compte `you@example.com`. Google Workspace est un fournisseur externe non représenté dans l’inventaire. Aucun profil personnel n'est installé.

```sh
cd ~/code/gogcli
just auth-check pro --json
just pro drive search 'termes à rechercher' --json
just pro docs cat DOCUMENT_ID
just pro drive upload /chemin/local/fichier.pdf
just pro drive download FILE_ID --out /chemin/local/fichier.pdf
```

Le lanceur fixe le profil, le compte par défaut et le backend `file` de gogcli ; il charge son mot de passe depuis `runtime/pro/keyring-password`. Le client OAuth, le jeton et le mot de passe restent accessibles à `jeremie`, donc aux processus exécutés sous cette identité. Les fichiers sensibles et le répertoire du profil sont privés (`0600` et `0700`). L'accès au compte Linux est une frontière de confiance, pas une isolation entre agents de ce compte.

**Portée OAuth :** le jeton professionnel existant autorise non seulement Drive et Docs mais aussi, entre autres, Gmail et Calendar. Les restrictions de tâches des agents et leurs outils restent donc importantes. La restriction éventuelle des scopes exige une nouvelle autorisation OAuth ; elle n'est pas appliquée par cette installation.

## Première installation et restauration

Sur le Mac, avec le dépôt `~/code/gogcli` propre et positionné sur le commit épinglé dans `install.sh`, préparer l'archive officielle :

```sh
curl -fsSL https://github.com/casey/just/releases/download/1.58.0/just-1.58.0-x86_64-unknown-linux-musl.tar.gz -o /tmp/browallia-just-1.58.0.tar.gz
bash hosts/browallia/services/gogcli/install.sh dry-run
bash hosts/browallia/services/gogcli/install.sh apply
```

Lancer ces commandes depuis la racine du dépôt infra. Le script vérifie le SHA-256 de l'archive, compile gogcli pour Linux amd64, ne remplace pas une installation existante et ne redémarre aucun service. Il installe `just` en tant que fichier root dans `/usr/local/bin`. Une interruption après une mutation peut laisser une installation partielle : examiner l'état avant toute reprise.

Puis, dans la session tmux 1Password persistante autorisée, depuis la racine du dépôt infra :

```sh
bash hosts/browallia/services/gogcli/restore-pro.sh
```

Le script refuse un profil déjà initialisé. Il injecte par SSH les trois éléments connus du coffre 1Password Personal, sans afficher leurs valeurs :

- `browallia-gogcli-keyring-password` : mot de passe du keyring fichier ;
- `browallia-gogcli-pro-recovery` : jeton et métadonnées du client ;
- `browallia-gogcli-pro-oauth-client` : client OAuth complet, secret compris.

Le client complet est nécessaire : les métadonnées seules ne contiennent pas le secret du client OAuth. Les fichiers temporaires de l'import sont privés et supprimés après l'import. En cas d'échec ou de résultat incertain, inspecter le profil et les fichiers résiduels avant toute reprise ; ne pas relancer le script à l'aveugle. Si un jeton est révoqué ou remplacé, mettre à jour la copie de récupération après vérification et réautoriser le compte si nécessaire.

## Vérification

Sur Browallia :

```sh
cd ~/code/gogcli
just auth-check pro --json
systemctl is-active browser-gui.service browser-broker.service
```

Dans le résultat d'authentification, vérifier le compte exact et `valid: true` : le code de sortie seul ne garantit pas la validité du jeton. Pour les essais d'écriture, créer des fichiers de test identifiables et ne nettoyer que ceux-ci. Le 5 novembre 2026, les essais ont couvert recherche Drive, création/écriture/lecture d'un Doc, upload et download comparés octet pour octet, export PDF, puis mise à la corbeille des deux seuls artefacts de test.
