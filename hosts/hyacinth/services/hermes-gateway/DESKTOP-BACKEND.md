# Backend distant Hermes Desktop

État au 23 novembre 2026 (CT 136, après la bascule infra#901) : opérationnel. Unité `hermes-desktop-backend` active, indépendante du gateway Telegram. Vérifié sans envoyer de message métier :

- `https://host.tailnet.example` répond et annonce un seul provider d'authentification, `basic` ;
- `POST /auth/password-login` avec le login 1Password `hermes-desktop-backend` répond 200 et pose le cookie de session ;
- avec ce cookie, `/api/config` et `/api/sessions` répondent 200 (les conversations sont visibles) ; l'authentification HTTP Basic seule répond 401, c'est attendu ;
- WebSocket : `/api/ws` avec le seul cookie répond 403. Il faut d'abord obtenir un ticket à usage unique via `POST /api/auth/ws-ticket`, puis se connecter à `wss://…/api/ws?ticket=…` ; le socket s'ouvre et reçoit une première trame texte. C'est le flux qu'utilise l'application.

Le backend `hermes serve` écoute sur `127.0.0.1:9119`. L'URL est publiée par le service Tailscale déclaratif `hermes` (`just ts-service-add hermes root@hyacinth 9119` : VIP, ACL et Serve). La version installée exige l'authentification et accepte le nom du proxy lorsque `HERMES_DASHBOARD_PUBLIC_URL` est défini. L'installation est rejouable avec `hosts/hyacinth/scripts/install-desktop-backend.sh`.

L'unité dépend d'un fichier `/etc/hermes-desktop-backend/auth.env`, propriétaire root et mode `0600`, contenant `HERMES_DASHBOARD_BASIC_AUTH_USERNAME`, `HERMES_DASHBOARD_BASIC_AUTH_PASSWORD` et `HERMES_DASHBOARD_BASIC_AUTH_SECRET`. Les valeurs durables viennent du login `hermes-desktop-backend` (coffre Personal de 1Password) ; ne jamais les inclure dans Git, les journaux ou les arguments de commandes exposés. Vérifier que les paramètres du fichier runtime Hermes ne supplantent pas l'URL et l'authentification attendues.

L'interface web est construite sur Hyacinth à partir d'une copie isolée de la version installée, avec `npm ci --ignore-scripts` puis `npm run build -w web`. Les fichiers produits sont installés dans `/var/lib/hermes-desktop-backend/web-dist` et l'unité les référence via `HERMES_WEB_DIST`. Le 8 novembre, une copie de construction dans `/tmp` (tmpfs, 762 Mo) a contribué à un arrêt OOM du dashboard : éviter les copies volumineuses dans `/tmp` et nettoyer les fichiers temporaires. Ne pas redémarrer le gateway Telegram pour gérer ce service distinct.
