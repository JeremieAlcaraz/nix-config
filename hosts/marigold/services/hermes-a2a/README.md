# Recette Hermes A2A → Codex sur Marigold (#906)

> **Retiré le 2026-11-23 (epic #905 fermée).** C'était un test d'apprentissage du protocole A2A : Marigold est un poste de dev, pas allumé en permanence. Moindre privilège : `just marigold-hermes-a2a-teardown apply` a retiré les clés de config et d'environnement gérées par cette recette (côté Hyacinth : `teardown.py hyacinth --apply`, lancé sur l'hôte). Le relais launchd et le plugin installé ont été supprimés. L'accès Tailscale Hyacinth → Marigold:9900 est passé dans `removedDirectGrants` (`ops/tailscale/services.json`) et retiré de l'ACL. Le jeton reste dans 1Password et la recette ci-dessous reste valable pour une réactivation : remettre l'accès dans `directGrants`, réajouter `HERMES_A2A_MARIGOLD_TOKEN` à `hermes-env-secrets.json`, recharger le LaunchAgent, puis lancer `just marigold-hermes-a2a apply` et redémarrer les deux gateways.

Le plugin `codex-smoke/` ne transmet aucune demande libre à Codex. Il accepte uniquement un identifiant synthétique `t906-` suivi de douze chiffres hexadécimaux ; il lance un seul `codex exec` en lecture seule, sans configuration utilisateur, dans un répertoire temporaire. Il renvoie un reçu uniquement après succès et vérification du marqueur dans les événements Codex. La trace locale contient l'identifiant et le résultat, pas la sortie brute ou l'environnement. Ce test ne valide pas Computer Use (#908).

## Avant activation

- Vérifier les clés A2A et l'activation effective des toolsets dans les versions installées. Côté Hyacinth, ajouter le pair sortant uniquement, avec une référence d'environnement au jeton provenant de 1Password ; préserver les toolsets Telegram actuels et vérifier que l'accès au bot est réservé au propriétaire. Côté Marigold, utiliser un jeton dédié à Hyacinth et une liste de pairs de confiance stricte, sans `A2A_ALLOW_ALL_USERS`.
- Préflight #906 : Marigold a une identité utilisateur et aucun tag. Un [hôte Tailscale Services](https://tailscale.com/docs/features/tailscale-services) doit avoir une identité taguée ; nous ne changeons pas l’identité du Mac. La liaison directe via Tailscale n’est pas une publication VIP. Pas de Funnel, de bind générique, de port Internet ou d’endpoint Codex.
- Le [plan PF](firewall-plan.md) n’a pas été appliqué : PF est désactivé et aucun point d’ancrage dédié n’est chargé. Le relais `relay.py` écoute uniquement sur `192.0.2.20:9900`. Il ne relaie que l’adresse source de Hyacinth (`192.0.2.20`) vers `127.0.0.1:9901` et ne lit ni jeton ni en-tête. La règle globale Tailscale reste inchangée : Crocus peut atteindre le socket, mais pas le backend. Vérifier les deux IP avant activation. Python 3.11+ suffit ; huit connexions simultanées maximum et durée bornée par connexion.
- Pour une recette temporaire sur Marigold, lancer `python3 hosts/marigold/services/hermes-a2a/relay.py` au premier plan avec un backend factice en loopback ; arrêter avec Ctrl-C et vérifier la fermeture de 9900. Ne pas mettre en place la supervision ni le backend Hermes réel avant la validation du déploiement.
- Charger le plugin dans le Hermes existant de Marigold et limiter le toolset A2A entrant à la sonde, sans terminal ni outils généralistes. Vérifier l'identité du processus, le chemin Codex et son authentification dans le contexte du gateway. Ne pas élargir les permissions macOS.
- Sauvegarder les configs et fichiers d'environnement en accès privé ; obtenir l'accord de redémarrage des gateways. En cas d'échec, désactiver le point d'entrée et le plugin, restaurer les fichiers de configuration sauvegardés et relancer les gateways dans la fenêtre approuvée. Ne pas restaurer les bases de sessions.

## Reproductibilité (#906)

Recette : `just marigold-hermes-a2a` (aperçu), puis `just marigold-hermes-a2a apply`, depuis Marigold dans la session tmux `op-work`.

- `settings.json` décrit le delta non secret et la référence 1Password. `configure.py` l’applique à `~/.hermes/config.yaml` sur chaque hôte, avec une sauvegarde privée `config.yaml.before-a2a-906-*`, et refuse d’écraser un réglage A2A divergent.
- Marigold : `env-secret.py` reçoit le jeton sur stdin et écrit `A2A_*` dans `~/.hermes/.env` (sauvegarde `.env.before-a2a-906-*`). A2A n’expose que `marigold_codex_smoke` : les autres toolsets de plugins sont marqués connus pour A2A, sinon Hermes les activerait par défaut.
- Hyacinth : le jeton passe par `hermes-env-secrets.json` (`HERMES_A2A_MARIGOLD_TOKEN`) ; le pair `marigold` le référence par `${HERMES_A2A_MARIGOLD_TOKEN}`.
- Relais : copié dans `~/.local/libexec/hermes-a2a-relay.py`, supervisé par l’agent launchd `com.jeremie.hermes-a2a-relay` (journal `~/Library/Logs/hermes-a2a-relay.log`).
- La recette ne redémarre jamais les gateways : `hermes gateway restart --detach` sur Marigold (réutilise l’instance existante), `systemctl restart hermes-gateway` sur Hyacinth, après accord et avec `active_agents` à 0.
- Retour arrière : `launchctl bootout gui/$(id -u)/com.jeremie.hermes-a2a-relay`, restaurer les sauvegardes `*.before-a2a-906-*`, retirer `~/.hermes/plugins/codex-smoke` et la clé de `hermes-env-secrets.json`, puis redémarrer les deux gateways.

### Navigation via A2A (#907)

- A2A entrant expose `marigold_codex_smoke`, `browser-use` (uniquement `browser_exec`) et `terminal`. Hermes ne publie `browser_exec` que si `terminal` est présent dans la session : c'est du Python arbitraire sur l'hôte (`model_tools._rewrite_browser_exec`). Restent exclus : `browser_vault`, `browser_cdp`, `browser_dialog`.
- Comme `approvals.mode` est `off`, `settings.json` déclare `approvals.deny` : ces motifs bloquent toujours, avant le mode `off` (sudo, `rm -r`, `op`, `security`, `.env`, `.ssh`, `env`/`printenv`, `git push`, `| sh`, launchctl, osascript, tailscale, ssh/scp/rsync, envoi de données par curl, configuration de Hermes). C'est une liste de blocage, donc une protection partielle : un script peut toujours lire un fichier que les motifs ne nomment pas.
- Les listes gérées ne peuvent que croître ; `superseded` autorise seulement le remplacement des anciennes valeurs connues (délai A2A de Hyacinth passé de 120 à 300 s pour les tâches de navigation).
- Validé le 2026-11-22 : la demande Telegram → A2A (`task-0494f7d529c247e8`, 170 s) a ramené 5 résultats Amazon.fr et 3 offres LinkedIn (session connectée). Seul `browser_exec` a été utilisé (16 appels) ; aucun blocage ni aucune donnée d'identification dans les journaux.

Activé le 2026-11-21 : 401 sans jeton ou avec un faux jeton, 200 avec le jeton de Hyacinth via le relais, Crocus coupé par le relais, 9901 injoignable hors loopback. La réapplication suivante n’a rien changé. Avant de passer en usage durable :

- **Dans `infra`** : versionner le relais, son démarrage supervisé sur Marigold, la sonde Codex, les réglages A2A entrants de Marigold et le pair sortant de Hyacinth, ainsi que la règle réseau ciblée. La recette doit réutiliser le gateway Hermes existant, sans lancer une deuxième instance.
- **Dans 1Password** : conserver le jeton partagé. Git ne contient que sa référence ; le relais ne reçoit pas le jeton.
- **Recette reproductible** : fournir un aperçu avant application, une procédure de retour arrière et des contrôles relançables. Un deuxième passage sans changement ne doit pas redémarrer les gateways. Après réapplication ou redémarrage de Marigold, vérifier à nouveau le refus depuis Crocus et sans jeton, puis les deux trajets Telegram.

## Validation

1. Hors production : `PYTHONDONTWRITEBYTECODE=1 python3 tests/inventory/test-marigold-a2a-relay.py` et `PYTHONDONTWRITEBYTECODE=1 python3 tests/inventory/test-marigold-codex-smoke.py`. La sonde réseau factice sur Marigold a répondu une seule fois depuis Hyacinth, sans connexion au backend depuis Crocus, puis n’a plus été joignable après arrêt du relais. Sur Marigold, le même module `codex-smoke/__init__.py` peut être chargé localement pour appeler `probe` avec un identifiant synthétique ; ce test ne prouve pas l'exécution depuis le gateway.
2. Préflight isolé sur Marigold : avec l’adaptateur A2A installé, un port éphémère sur loopback et des jetons factices, `ListTasks` a renvoyé 401 sans jeton, 403 pour un pair connu mais non autorisé et 200 pour le pair autorisé. Refaire ces contrôles après activation, à travers le relais, et vérifier qu’une demande Telegram ordinaire fonctionne toujours.
3. Envoyer depuis le Telegram propriétaire deux demandes distinctes : un aller-retour Hermes Marigold, puis un aller-retour qui exige le tool `marigold_codex_smoke`. Utiliser un identifiant frais pour chaque demande. Pour la seconde, corréler l'ID de tâche A2A, le reçu affiché sur Telegram et la trace locale `codex-smoke test=… outcome=verified`. Si l'une des trois preuves manque, ne pas considérer #906 validée.
