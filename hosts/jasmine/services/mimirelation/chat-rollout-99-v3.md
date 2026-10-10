# Chat #99 v3 — clé dédiée, activation séparée

L'utilisateur demande « Go et active... » après diagnostic readonly réel : v2 refuse `unsafe_credential_directory` (preflight91). #97 a volontairement créé son dossier owner/relay service-owned0700 ; v2 exigeait root au même endroit. Aucun job chat n'a appelé activate.

## Pins et correction

- Job `chat-rollout-99-v3.py` SHA `db308ee3c8ef1af54550400f79e9eac3a08f1d6dd71532544cdac06385337f6b`.
- Manifest72 inchangé SHA `0e4cdbfdb4c7fc778c276093aefbbf582bc3d5a33bd73f1554c5c39d7baa9688`.
- Outil `mimirelation_chat_activation`. Fresh native whole-operation approval obligatoire ; reload seul ne vaut pas consentement.
- Les deux anciens WORK/env/drop-ins doivent être absents. Anciennes capacités v1/v2 STATUS ONLY ; jobs/pins intacts.
- Nouveau WORK `/var/lib/mimirelation-chat-rollout/99-reviewed-chat-v3`, env `/etc/mimirelation/chat-99-v3.env`, drop-in `76-reviewed-chat-v3.conf`.
- Nouvelle clé `/etc/mimirelation/chat-99/clover-api-key`. Preflight : dossier absent et aucun symlink, tous ancêtres root-owned non inscriptibles groupe/autres.
- Activation uniquement : création exclusive du dossier root:mimirelation0750, fichier root:mimirelation0640, vérification `runuser ... test -r` sans sortie de valeur, puis vrai test Clover fictif. Aucun chown/chmod/lecture des identifiants owner/relay.

## Procédure conservée

Preflight readonly ; préparer la clé one-use locale depuis 1Password EU exact item dans tmux existant seulement après succès ; confirmation native job+graph ; arrêt app/timer, snapshot stoppé et restauration isolée validés avant npm ci verrouillé sans scripts, anciennes dépendances conservées, clé dédiée, acceptation réelle exclusivement fictive, fingerprints avant flags/restart même profil. Aucune migration/rotation/sonde de mutation métier/envoi de rappel. Rollback chat-OFF/dependencies préservés et clé privée conservée, jamais restore DB. Échec de rollback : preuve de contention sinon état incertain. Aucune relance automatique d'activate.

Postflight propriétaire HTTPS réel, messages fictifs en vue générale sans contact personnel sélectionné : santé/identité, interface, streaming/Stop. Finish seulement après preuve, reprend le timer dans la même opération approuvée. Changement de session/plan = consentement frais.

13 tests Python passent (dont modes/création exclusive, service readability command, refus destinations/ancêtres/liens, dépendances rollback, pas de modifications au dossier owner/relay) et 20 tests Node passent (nouveaux pins/loader/consentement, anciennes capacités status-only, diagnostics conservés). La lecture effective de clé par le service reste un contrôle d'activation, pas une preuve issue des mocks.

À la préparation : pas de phase distante v3 exécutée, pas de clé préparée, pas d'activation. Requiert reload explicite pour charger le nouvel outil puis poursuivre l'opération demandée.
