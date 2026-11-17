# Jasmine — activation chat #99 indépendante

Autorisation de Jérémie : activation complète du chat, test modèle fictif et rollback prévu, sans contacts/rappels de test. Autorisation ciblée supplémentaire 1Password Desktop obtenue par formulaire pour `op://Personal/clover-openai-api-key/credential` (item renommé `clover-api-key` le 2026-11-16), compte EU. Ce consentement ne réactive jamais #97/#98/Node.

## Pins avant exécution

- Job `chat-rollout-99.py` : `eff95f04d3a2904244ac6eeb7cd82f373f18b310728d3e3258f31e83fd8d8e05`.
- Graph 72 sources `agents/harness/pi/extensions/pi-mimirelation-rollout/chat-99-source.json` : `0e4cdbfdb4c7fc778c276093aefbbf582bc3d5a33bd73f1554c5c39d7baa9688`.
- Helper #98 réutilisé comme code inerte uniquement : `dc152f55145273d9ab6f9e956cec1cde0aae403cef62c66bbfe82d6411260113`. Pas de phase/migration de l'ancien job appelée.
- Cible fixe Jasmine CT157, Node22.23.3/PB0.38.1, profil sécurisé + actions existants, même données/service/Serve. Nouveau WORK `/var/lib/mimirelation-chat-rollout/99-reviewed-chat`, env `chat-99.env`, drop-in `70-reviewed-chat.conf`. Destinations existantes refusées, pas de rejeu.

## Déroulement

1. `mimirelation_chat_rollout preflight` : source/stage/schema/profile/version/timer/absence destination/chat OFF ; aucune clé lue.
2. Dans le tmux existant `op-mimirelation-97`, préparer uniquement la clé connue dans `~/.cache/pi-mimirelation-chat99/key`, parent0700/fichier0600 sans symlink. Desktop signin déjà autorisé ; aucune rotation/énumération, jamais de valeur affichée.
3. `activate` : confirmation interactive du job+graph et **de toute l'opération**, dont reprise du timer après postflight. Clé opaque lue une fois par le bridge et supprimée localement avant envoi SSH stdin. Aucun secret fourni par le modèle.
4. Arrêt app/timer, handles/listeners absents, snapshot arrêté + restauration isolée. Ancien node_modules conservé par rename journalé, npm ci verrouillé sans scripts. Clé serveur root:mimirelation0640. Test Clover depuis Jasmine avec seulement fake PB/fake acteur/messages fictifs, historique deux tours, aucune connexion PB du test. Fingerprints records/comptes/schema/historique identiques **avant restart**.
5. Flags `MIMIRELATION_CHAT=1` / `VITE_MIMIRELATION_CHAT=1`, fichier clé serveur uniquement, même profil redémarré. Santé/deny identité/modules/flag vérifiés. Aucun APT/upgrade Node, migration, changement hooks/actions ou secret owner/relay.
6. Postflight propriétaire **réel HTTPS via navigateur géré**, métadonnées seulement : identité/santé, panneau, streaming/Stop avec vue générale/messages exclusivement fictifs et aucune personne sélectionnée. Pas de dump/screenshot du carnet dans les résultats.
7. `finish(browserPostflightPassed:true)` reprend/vérifie timer ; consentement complet de la même session vaut pour finish. Si session/runtime perdus, fraîche confirmation nécessaire. Reload n'accorde aucun consentement d'activation.

## Échec et incertitude

Échec après arrêt : rollback encadré chat-OFF, anciens node_modules rétablis, nouveaux conservés pour diagnostic, profil/actions existants et santé/deny chat/timer vérifiés. **Jamais de restauration DB**, qui effacerait l'activité légitime du relais après restart. Nouvelle clé serveur peut rester privée pour diagnostic ; aucune suppression de secret tiers. Drift/rollback non prouvé : application/timer maintenus arrêtés avec preuve, sinon `containment_unverified`. Transport incertain : uniquement status, jamais activate automatique.

## Vérifications et état actuel

Test réel Clover **local**, deux tours/historique/sélection entièrement fictifs : passé, source de clé 1Password, aucune valeur affichée/stockée. 7 tests Python locaux (dont install en panne + restauration dépendances) et 5 tests Node locaux (pins, loader officiel, refus UI/consentement/finish, ancien outil inchangé) passent. Premier échec était une signature de mock de test, corrigée sans exécution runtime.

**Aucune phase distante du nouveau job exécutée à ce stade.** Le nouveau tool doit être chargé par un reload Pi explicitement autorisé avant preflight. Ne pas invoquer le bridge par bash ni contourner la garde SSH. Aucune opération détachée restante : test 1Password/Clover terminé. Relecture/pins et confirmation native précèdent toute mutation.
