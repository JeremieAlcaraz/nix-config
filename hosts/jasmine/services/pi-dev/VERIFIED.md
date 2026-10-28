# Vérification du pilote Jasmine — infra#854

Résultat : terminal de développement distant utilisable ; bascule applicative et arrêt Mutagen en attente de l’essai propriétaire.

## Confirmé en réel

- Pi 1.4.0, TUIOS 0.11.1 et Starship 1.27.0 installés selon la déclaration ; empreinte du binaire TUIOS et intégrité du lock Pi contrôlées.
- Session `mimirelation-dev` avec shell/Starship, fenêtre `preview` et fenêtre `pi`.
- Profil interactif commun `ops/dev-shell`, déclaré par `dev-shell.json` : Fish **3.6.0**, Starship **1.27.0**, Git/ripgrep/fd/bat/fzf/tree/htop. Installation puis seconde application et contrôle réussis (`FISH_PROFILE_OK`). Environ 30 Mo de paquets supplémentaires sur Jasmine lors de cette première installation.
- Nouveau terminal `Fish` créé dans la session existante, avec le démarrage par défaut du daemon : processus Fish et prompt `🌼 jasmine 🐟 … main … v22.23.3` confirmés par capture TUIOS. Fenêtres `preview` et `pi` conservées ; aucun redémarrage du daemon. Le terminal Bash historique est conservé.
- eza **0.23.5** installé depuis l’archive officielle Linux musl avec SHA-256 épinglé dans `ops/dev-shell/tools.json`. `ll`/`la` reprennent les options des dotfiles Zsh du Mac ; `lla` retire les exclusions. Réapplication et contrôle réussis ; fixture distante confirmant dossiers en premier, exclusions `.git`/`node_modules`, fichiers cachés et icônes Nerd Font.
- Raccourcis `c`, `cdm`, `pi`, Git et bindings fzf vérifiés ; commandes SSH Python non interactives toujours fonctionnelles. PID/état de MimiRelation identiques avant/après application du profil shell.
- Appel réel à Clover gpt-6-luna avec lecture de package.json : `JASMINE_PI_OK`.
- Deux rattachements via un pseudo-terminal TUIOS, suivis de l’arrêt du seul client de test : même identifiant de session, même PID Pi, trois fenêtres et serveur Vite toujours disponible. Aucun redémarrage du LXC ni fermeture physique du Mac dans ce test.
- Requête réelle dans le Pi interactif : lecture de package.json demandée, arrêt du seul client TUIOS de test juste après l’envoi, réponse `REMOTE_SESSION_OK` obtenue ensuite dans la session distante. La conversation reste enregistrée sur Jasmine.
- Skill temporaire sous `.pi/skills` découvert et invoqué via Pi avec confiance explicite pour ce test : `SKILLS_JASMINE_OK`. Fichier et répertoires temporaires retirés ; checkout Git propre après contrôle.
- Deux skills globaux affichés dans Pi après `/reload` : contextual-commit et read-the-damn-docs.
- `git ls-remote origin HEAD` authentifié depuis Jasmine via l’agent transféré ; aucun push ni clé privée copiée.
- `npm run test:global-search` et `npm run build` réussis dans le checkout distant.
- Frontend accessible en HTTP 200 sur le loopback Jasmine et sur le Mac à travers le tunnel.
- Inventaire strict : 50 inventaires valides ; index de flotte et matrice de reconstruction régénérés et vérifiés. Suite complète `just inventory-guardrails` réussie (code 0), y compris les fixtures offline des autres hôtes.
- Même PID/état actif du service systemd MimiRelation avant/après installation et vérifications.

## Limite de l’aperçu séparé

L’aperçu `http://127.0.0.1:5174` charge les fichiers du checkout distant. Il n’a pas l’identité fournie par Tailscale Serve à l’origine canonique : `/api/identity` renvoie 404. L’accès sécurisé aux données n’y fonctionne donc pas. Cette limite est conservée explicitement ; aucune identité injectée et aucune sécurité désactivée.

L’application complète reste disponible à `https://host.tailnet.example`, sur le miroir Mutagen. Après essai du terminal distant : préparer et valider la bascule du frontend canonique vers le checkout Git, puis arrêter Mutagen. Préserver le checkout local et prévoir la sauvegarde du travail distant avant toute suppression pour libérer du disque.
