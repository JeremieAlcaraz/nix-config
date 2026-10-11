# Activation #100 sur Jasmine CT157

Demandée explicitement par Jérémie : « Je veux activer moi sinon comment je tester ». Reload unique pour charger cette capacité puis reprise de l’activation explicitement approuvé via interview. Aucun ancien job n’est rejoué ou modifié.

## Pins

- Job `capture-rollout-100.py` : `2483fd70e47a425e63c52dce67eda73f2c86c3581d77102cea2406b9cb0d20bf`.
- Manifest 75 sources `capture-100-source.json` : `979478a2b043ef784f86de7918795a6164558d26d57724cd74713527301c52b1`.
- Helper #98 inert CODE : `dc152f55145273d9ab6f9e956cec1cde0aae403cef62c66bbfe82d6411260113` ; ancien manifest stage : `c7ad13b9ede307c182109753d560b446606d4fe33d5b8bb887020c8bb6a50631`.
- Capacité `mimirelation_capture_activation` : phases preflight/status readonly ; activate/finish avec consentement natif job+graph, finish couvert dans la même session seulement après preuve HTTPS réelle.

## Mutation minimale

1. Vérifier source actuelle, ancien stage **avec ancien manifest**, profils exacts #98/#99 et clé existante par metadata/lisibilité seulement. Ni copie ni rotation de clé.
2. Acceptation Clover purement fictive AVANT arrêt : prénom/anniversaire sans année et nom composé/année explicite ; tool sans execute, aucune connexion PocketBase, aucune proposition/contact/note/rappel persistant.
3. Arrêter app/timer ; snapshot stoppé et restore isolé validés.
4. Créer uniquement `/var/lib/mimirelation/capture-100/hooks`, copié depuis les sources vérifiées. Ancien stage/migrations conservés intacts.
5. `/etc/mimirelation/capture-100.env` et `80-reviewed-capture.conf` : backend/frontend capture ON, nouveau `POCKETBASE_HOOKS_DIR` ; mêmes migrations, sécurité, actions, chat, clé et service.
6. Restart, santé/denial/module-graph et flag frontend vérifiés. Pas de npm/APT/installation/migration.
7. Propriétaire HTTPS, vue générale, message entièrement fictif : carte éditable visible sans confirmer une création ; puis finish reprend/vérifie le timer.

Échec : rollback de ces deux seuls nouveaux fichiers de configuration, capture OFF et ancien stage, restart/santé/timer vérifiés. Snapshot et stage nouveau privés conservés pour diagnostic ; **jamais restore du DB live**. Si rollback incertain : contention prouvée, sinon état inconnu. Après transport incertain : status seulement, aucun activate automatique.

À la préparation : 4 tests Python et 5 tests Node passent, loader officiel/noUI/decline/proof/pins testés ; 18 tests chat et build local passent. Aucune phase distante encore appelée. Ne pas traiter ce runbook comme un reçu de déploiement.
