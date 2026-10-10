# Chat #99 — correction indépendante du preflight

Diagnostic réellement approuvé/exécuté en lecture seule : `reason=chat_already_enabled`, type Refused. Aucun activate/arrêt/clé/install/flag. Le premier job eff95 est figé et son outil/bridge désormais STATUS ONLY.

Erreur d'inférence identifiée dans le code : un gateway #98 encore chargé protège les routes inconnues par auth avant leur rejet. Le diagnostic n'a pas fourni les codes HTTP précis : le profil réellement observé sera donc vérifié par le nouveau preflight, pas présumé. Son POST anonyme401 ne prouve pas un chat activé. Nouveau gate : flags effectifs déclarés + config sécurisée + module frontend OFF, et couple GET/POST explicite : legacy401/401 ou nouveau OFF404/404 acceptés ; nouveau ON404/401 et tout profil inattendu refusés. Cette distinction est testée, pas une réponse HTTP fabriquée ni auth affaiblie.

Correction `chat-rollout-99-v2.py` SHA `e69f855213d2167aca83ee1e8482398671144cf60c770ece2ce1c34030215331`, source graph72 inchangéSHA `0e4cdbfdb4c7fc778c276093aefbbf582bc3d5a33bd73f1554c5c39d7baa9688`. Nouveau tool `mimirelation_chat_upgrade`/bridge URI distinct. Original WORK doit rester absent (préflight refusé, jamais de reçu d'activation) ; WORK nouveau `/var/lib/mimirelation-chat-rollout/99-reviewed-chat-v2`, env `chat-99-v2.env`, drop-in `75-reviewed-chat-v2.conf`. Clé serveur fixe inchangée doit rester absente. Pas de consentement/pin d'origine réutilisé.

Scope et procédures snapshot/restore, dépendances préservées/npm sans scripts, nouvelle clé privée source1P autorisée, vrai Clover strictement fictif depuis Jasmine, fingerprints avant restart, même profil/actions et rollback chat-OFF **sans DB restore**, vrais HTTPS postflight+finish identiques au plan initial `chat-rollout-99.md`. Confirmation native fraîche du nouveau job+graph obligatoire ; consentement même session couvre finish après navigateur, reload ne vaut pas consentement.

10 tests Python (dont panne install+rollback, legacy/nouveauOFF admis, ON/profil inattendu/backend et frontend flags refusés) +12 tests Node (loader/pins/consentement/diagnostic/original status-only) passent. Job original SHA eff95 vérifié inchangé. Aucun phase distante de cette correction exécutée à cette publication ; nécessite reload explicite puis preflight, entrée privée clé et approval native avant activate.

Les codes Refused sûrs sont désormais conservés pour ce nouveau job, jamais les exceptions brutes/données. Ne pas encore prétendre chat actif ni rejouer une opération incertaine.
