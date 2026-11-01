# Preuve du basculement intersessions TUIOS — 1er novembre 2026

La solution au blocage relevé pour
[infra#859](https://host.tailnet.example/jeremiealcaraz/infra/issues/859)
est validée expérimentalement dans une vraie fenêtre Kitty sur Marigold,
connectée par SSH au TUIOS existant de Jasmine. Elle demande un petit correctif
**du client Mac**, sans modification du daemon installé sur Jasmine.
Ce dossier conserve l’expérience d’origine. Le correctif est maintenant livré et
maintenu par le dépôt dédié
[tuios-patched](https://host.tailnet.example/jeremiealcaraz/tuios-patched)
(pin, patch, tests, preuve Kitty, mise à jour et retour arrière) : c’est la
source de vérité, pas ce dossier. Le picker complet reste à livrer.

## Cause et correction testées

Base officielle : TUIOS 0.11.1, commit
`12dedac04d57a60ae02e58ea73c2aadb596c515c`, backend pure Go.

Le daemon sait cibler un client avec `switch-session --client ID`, et le client
sait afficher la session demandée. Mais `hostCommandAllowed()` dans
`internal/session/tuiclient_host.go` refuse toute commande `switch_session`
venant d’un autre hôte. L’appel distant est donc rejeté avant le handler.

Le [patch expérimental](same-host-switch.patch) apporte deux adaptations :

1. Accepter `switch_session` **uniquement avec un seul argument non vide**, le
   nom d’une session du daemon auquel le client est déjà attaché. Les formes
   contenant un autre hôte, un chemin de création ou des arguments supplémentaires
   restent refusées. Le handler existant appelle alors `openSession("", name)` ;
   il reste sur la machine de la connexion actuelle. Les protections de fichiers,
   de configuration, de thème et des commandes inconnues restent en place.
2. Exposer `TUIOS_CLIENT_ID` dans l’environnement des command keys. L’ID vient
   de la réponse d’attach du daemon, par une lecture atomique ; il est absent
   avant l’attach. Le processus lancé par le raccourci utilise cet ID avec
   `--client`, sans deviner entre plusieurs clients montrant la même session.

Ce n’est pas une désactivation globale de la frontière des commandes distantes.
Les tests ajoutés couvrent l’acceptation sur le même daemon, les cibles vides,
les changements d’hôte, les arguments surnuméraires et le maintien des refus de
commandes sans rapport avec ce besoin.

## Expérience réelle

- Kitty 0.46.2, nouvelle instance avec `--config NONE`, socket de contrôle
  temporaire privé et configuration TUIOS séparée. Aucun binding habituel modifié.
- Deux sessions jetables sur Jasmine, une fenêtre dans A, deux fenêtres dans B,
  dont une cible préexistante sur le workspace 2. Aucun dépôt réel manipulé.
- Un client corrigé et un client officiel non modifié attachés tous deux à A.
- Le contrôle appelle le même `switch-session` sur le client officiel : refus
  `switch_session came from host jasmine`, client demeuré dans A.
- Préfixe + W est envoyé par Kitty au client corrigé. La popup tourne sur Jasmine,
  montre une cible fictive et reçoit `TUIOS_CLIENT_ID`. Son texte rendu est relu
  depuis Kitty ; ce test dépasse la première preuve limitée au pseudo-terminal.
- Entrée cible la fenêtre existante puis demande le basculement avec l’ID reçu.
  **Dix transitions, soit cinq allers-retours A → B → A, réussissent.**
- À chaque transition : ID du client inchangé, bon ID de fenêtre focalisée,
  client témoin resté dans A et nombre de fenêtres stable, respectivement 1 et 2.
- Échap ferme la popup sans changer de session ni créer de fenêtre.
- Les deux sessions de test, leurs processus et le daemon Mac de l’expérience
  sont arrêtés. La session `mimirelation` existante conserve son ID.

La première exécution avait achevé ses sélections mais son nettoyage attendait
la fermeture du processus Kitty sans fenêtre, comportement macOS par défaut.
Le helper a été corrigé pour quitter son instance à la fermeture de la dernière
fenêtre et terminer uniquement son propre processus si nécessaire. Les ressources
de cette première tentative ont été nettoyées séparément. Une seconde exécution
complète a produit `outcome: verified` avec nettoyage vérifié.

## Validation et empreintes

Commandes passées dans la copie officielle temporaire, avant compilation :

```sh
go test ./internal/session -run 'TestAudit|TestTheHostCommandFence|TestARoutedCommandFromAHost' -count=1
go test ./internal/app -run 'TestRemotePaneEntryEnv|TestCommand|Test.*Popup|Test.*SessionSwitch' -count=1
```

Compilation pure Go suivant le README upstream, vers un fichier expérimental
séparé, avec version 0.11.1 et suffixe de commit `-audit859`. Go 1.26.10 est
résolu depuis la directive toolchain du dépôt ; aucun Nix utilisé sur Marigold.
Aucune commande d’installation exécutée.

- Binaire testé : SHA-256
  `64d5694dd6af0eac7dc65ca23ef2ffd15c3b17c63e7109bc62d444acbe86a15a`.
- Binaire officiel Mac laissé en place :
  `9c45b8a81d8b287098a44fc5055caac2d63bd839783b53f573a49eb0cc459b89`.
- Reçu complet local :
  `~/.local/state/infra/tuios-worktree-picker-audit/switch-experiment/kitty-proof.json`.
- Logs de tests/compilation : `build-status.json`, `step-0.log`, `step-1.log`,
  `step-2.log` sous le même dossier. Texte effectivement rendu : `kitty-popup.txt`
  et `kitty-returned.txt` ; aucune donnée applicative ni credential.
- Marqueurs de l’essai vérifié : `/var/tmp/tuios-859-switch-9i771qeu` sur Jasmine.
  Ce dossier conserve uniquement la sonde et ses preuves, sans processus actif.

Le [helper de preuve](prove-kitty-switch.py) crée uniquement ses sessions à noms
aléatoires et une instance Kitty privée. Il est propre à Marigold/Jasmine et exige
une autorisation d’expérimentation avant réexécution. Il attend le binaire testé
sous le dossier d’état ci-dessus ; ce n’est pas un installateur ni le picker final.

## Décision pour la suite

Le blocage technique a une solution testée. Il reste un **prérequis de livraison** :
intégrer le correctif client avec source et empreinte déclarées, ou valider une
version officielle qui le contient. Ne pas se contenter d’une mise à jour supposée
le corriger. Conserver la preuve avec deux clients et le refus des changements
d’hôte. Aucune publication upstream ni modification de l’issue n’est effectuée
par cette expérience.

Le reste du picker demeure à réaliser : découverte générique, états Pi honnêtes,
sauvegarde des nouveaux worktrees et archivage des checkpoints avant retrait.
Ces sujets ne remettent pas en cause le basculement démontré, mais la preuve
n’annonce pas la livraison de leur implémentation.

Sources officielles locales : README section Development,
`docs/CLI_REFERENCE.md` section switch-session, `docs/KEYBINDINGS.md`,
`internal/session/verb_switch_session.go`, `internal/session/tuiclient_host.go`,
`internal/app/update.go` et `internal/app/command_keys.go` du commit précisé.
