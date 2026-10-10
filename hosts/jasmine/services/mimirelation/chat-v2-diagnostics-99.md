# Diagnostic borné du refus preflight chat v2

Autorisé par l'utilisateur (« Ok go ») pour trouver l'étape/type de l'exception sans modifier Jasmine. Aucun nouveau déploiement autorisé.

- Job exécuté inchangé : `chat-rollout-99-v2.py`, SHA `e69f855213d2167aca83ee1e8482398671144cf60c770ece2ce1c34030215331`.
- Diagnostic indépendant : `chat-v2-diagnostics-99.py`, SHA `18679bead84119d3e991d1d8203fb0d5217447f8f3d8ca125716640a9a44fa42`.
- Outil natif : `mimirelation_chat_v2_diagnostics`. Aucun paramètre de phase, commande distante ou clé. Confirmation interactive dédiée.
- Appelle exclusivement le preflight immuable. Retour limité au code sûr, type d'exception allowlisté et douze coordonnées maximum (job/helper, fonction allowlistée, ligne). Jamais message d'exception, traceback formaté, locals, contenu de configuration ou données personnelles.
- Ne crée aucun reçu/dossier/clé ; n'arrête ni service ni timer ; ne lance ni activate ni finish ; pas de réparation/rejeu automatique. Le preflight existant effectue ses contrôles de sources/config/schema et lectures HTTP.
- 4 tests Python et 5 tests Node passent : coordonnées sans fuite, types inconnus masqués, pins et phase preflight seule, validation stricte, transport simulé sans clé, loader officiel et refus noUI/decline. Hashes des deux jobs historiques vérifiés inchangés.

À cette préparation : aucun appel distant de ce diagnostic. Après reload explicitement demandé, appeler une fois l'outil avec le SHA ci-dessus ; inspecter le code exact à la ligne renvoyée avant de proposer une correction. Si transport incertain, ne pas relancer automatiquement.
