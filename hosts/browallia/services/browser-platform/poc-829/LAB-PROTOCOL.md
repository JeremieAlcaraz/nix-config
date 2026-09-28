# Panerelay standard — protocole laboratoire #829

**État : préparé, non exécuté.** Le passage au mode local et le consentement extension restent humains. Aucun test sur le remote pour prétendre valider le local.

## Portes avant démarrage

1. Dans cette session Pi, l'utilisateur choisit `/agent-browser-set-mode local` ; aucune modification de configuration par l'agent en remplacement.
2. Vérifier via les moyens supportés par `agent_browser` le client réellement callable, la possibilité du provider Panerelay et l'isolation de ses paramètres. Baseline documentée : agent-browser 0.33.0 ; ne pas substituer silencieusement un binaire via PATH ou script. Si le tool disponible est incompatible, arrêter et demander une configuration de laboratoire supportée, sans mise à jour globale.
3. Consigner binaire/version navigateur et profil neuf non canonique, versions exactes Panerelay (extension, Native Host, provider), chemin, propriétaire des sessions/onglets et procédure cleanup. Refuser tout chemin canonique ou ambigu. Aucun lancement avant vérification des paramètres.
4. Le Native Host installé par la session source est global à l'utilisateur : ne pas le remplacer/désinstaller silencieusement. Contrôler version et update avant connexion ; les fichiers d'extension préparés ne sont pas encore une certification locale.
5. L'humain charge l'extension en laboratoire, contrôle sa version et autorise la portée au moment indiqué. Ne pas automatiser chrome.permissions, stocker un grant artificiel, cliquer le consentement via l'outil ou modifier Preferences.

## Fixture synthétique

Fixture prête dans `fixtures/index.html`, aucun serveur démarré par ce recadrage. Le moment venu, servir uniquement ce sous-dossier (pas le dépôt entier) sur loopback, par exemple depuis ce dossier : `python3 -m http.server 43182 --bind 127.0.0.1 --directory fixtures`. Utiliser `http://127.0.0.1:43182/?tab=A`, puis B/C/D ; consigner le PID du serveur pour cleanup ciblé. Ne pas tuer un processus existant si le port est occupé.

Pages synthétiques :
- A : titre `Lab A`, champ texte initial `initial`, bouton compteur ;
- B : titre `Lab B`, contenu différent, même origine pour vérifier le ciblage par onglet ;
- C : titre `Lab C - tiers`, même origine possible, ouvert manuellement par l'humain comme onglet tiers.

Pas de comptes, cookies applicatifs, stockage applicatif ou formulaire à effet externe. Toute capture ne contient que ces pages. Ne pas lire cookies/storage/historique/credentials, y compris pour « prouver » leur disponibilité. Les tests offline antérieurs suffisent au constat de politique permissive.

## Matrice de vérification live

Chaque ligne reçoit : statut PASS/FAIL/BLOCKED/NOT RUN, versions, session exacte, résultat attendu/observé, preuve et propriétaire de la preuve. Tous sont NOT RUN initialement.

| ID | Scénario | Attendu / portée de la preuve |
| --- | --- | --- |
| L01 | Sans grant, tentative de connexion/lecture via provider | Refus ou zéro cible ; aucun navigateur de remplacement |
| L02 | L'humain autorise seulement A | A accessible ; B et C absents/refusés ; aucune recherche d'onglets quotidiens |
| L03 | URL/snapshot, fill valeur synthétique, clic compteur sur A | Résultat lu depuis fixture, aucune action externe |
| L04 | Essai création sous current-tab | Refus upstream attendu ; ne pas élargir la portée automatiquement |
| L05 | L'humain sélectionne all-tabs sur le profil laboratoire | Documenter les onglets effectivement visibles, dont les onglets tiers si exposés ; NE PAS affirmer isolation de C. Comparer onglet présent au grant et onglet ajouté après initialisation (lineage upstream) |
| L06 | Deux sessions nommées S1/S2, A et B | Ciblage exact par identifiants courants, pas par première URL correspondante ; états de sélection distincts |
| L07 | Humain sur C ou dans éditeur, agent sélectionne A/B puis lit/interagit | L'humain atteste aucun focus OS ni onglet visible changé. Screenshot de page seul ne prouve pas le focus OS |
| L08 | Agent crée D inactif via provider, puis lit D | Aucun basculement visible/focus. D enregistré comme propriété agent ; pas de groupage automatique dans cette phase |
| L09 | Fermeture de D uniquement | Seul D fermé ; A/B/C conservés. Jamais browser close ni fermeture de fenêtre ; n'utiliser que la commande ciblée documentée et identité actuelle |
| L10 | Libération S1 sans révocation, S2 reste actif | S2 fonctionne ; constater que le périmètre reste accordé. Si tool ne fournit pas de détachement sûr, blocage plutôt que close ambigu |
| L11 | L'humain retire l'autorisation durable | S2 ne peut plus agir ; pas seulement « release control », qui conserve le grant |
| L12 | Reconnexion après révocation | Refus, sans nouveau grant automatique. Puis grant humain et nouvelle connexion testés séparément |
| L13 | Deux navigateurs de labo, Chromium et Canary si possible | Deux profils jetables, aucune instance quotidienne attachée. Sélection exacte de chaque inscription ; ambiguïté refusée, aucune substitution. Sinon NOT RUN explicite |
| L14 | Nettoyage | D absent, sessions labo libérées ; révocation humaine confirmée. Aucun onglet/fenêtre utilisateur fermé, aucune suppression globale du Native Host |

Focus/consentement exigent une observation humaine ; ne pas les remplacer par une simulation. Une énumération de cibles est autorisée uniquement après identification sûre du navigateur laboratoire. Les dialogues système/permissions qui perturbent le focus sont documentés et interrompent le scénario.

## Ce que le succès autorise ensuite

Un succès documenté permet de **proposer**, après revue, un groupage visuel inspiré de pi-chrome. Lire sa source exacte avant conception : aucune source/version pi-chrome n'a encore été auditée ici. Nouveaux onglets agent seulement, aucun déplacement d'onglet humain sans demande. L'accès peut rester all-tabs : le groupe n'est ni sandbox, ni filtre de sécurité, ni protection des cookies/sessions.

Le succès du laboratoire ne vaut ni autorisation quotidienne, ni compatibilité démontrée sur une autre version. Profils quotidiens : accord distinct et backups frais vérifiés, sans lancement automation sur user-data-dir canonique. Umbrella toujours hold ; #829 non clôturée sans revue.
