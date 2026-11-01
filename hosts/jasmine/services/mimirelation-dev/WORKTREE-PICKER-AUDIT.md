# Faisabilité du picker TUIOS sur Jasmine — 1er novembre 2026

Le catalogue, la popup distante et la navigation dans une même session sont
faisables avec TUIOS 0.11.1, Git et fzf. Le parcours complet rencontre un blocage
reproduit : le client refuse `switch_session` quand la demande vient de Jasmine.
Une correction TUIOS ou une orchestration côté client prouvée est nécessaire pour
le critère de réutilisation d’une vue dans une autre session. Il serait prématuré
de promettre cette livraison sans mise à jour ni adaptation du client.
Le travail complet reste c3 : retrait, checkpoints, sauvegarde, conversations et
choix du bon client demandent également un adaptateur explicite. L’audit ne
déploie pas le picker ni son raccourci permanent.

**Complément après expérimentation :** une correction ciblée du client TUIOS a
résolu ce blocage dans une vraie fenêtre Kitty, avec dix transitions entre deux
sessions et un second client témoin resté en place. Le client installé reste
inchangé ; l’intégration du correctif est maintenant un préalable concret, testé.
Voir [la preuve et le patch](tuios-switch-experiment/README.md).

Issue créée et vérifiée :
[infra#859](https://host.tailnet.example/jeremiealcaraz/infra/issues/859),
`type:task`, `priority:p2`, `complexity:c3`, `status:ready`.
Le corps publié décrit l’état avant conversion ; la conversion autorisée
séparément de pi-engine est maintenant terminée et documentée dans
[`experiment/README.md`](experiment/README.md). Le picker devra reconnaître ce
vrai worktree lié. Sa conversion reste hors du travail à exécuter dans #859.

## Versions et sources de vérité

- Jasmine et Marigold : TUIOS 0.11.1, commit
  `12dedac04d57a60ae02e58ea73c2aadb596c515c`.
- Jasmine : Git 2.39.5, fzf installé ; Worktrunk absent.
- Marigold : Worktrunk 0.71.0 installé.
- Jasmine dispose de 2 Go de RAM, sans swap actif au relevé : limiter la
  concurrence de collecte/tests et ne pas lancer automatiquement des agents.

L’aide CLI des binaires installés et le code du tag 0.11.1 priment sur le site
TUIOS, dont certaines pages décrivent déjà 0.12.0. Sources officielles :
[TUIOS worktrees](https://tuios.dev/docs/worktrees),
[TUIOS keybindings](https://tuios.dev/docs/keybindings),
[Git worktree](https://git-scm.com/docs/git-worktree),
[Worktrunk switch](https://worktrunk.dev/switch/),
[list](https://worktrunk.dev/list/),
[remove](https://worktrunk.dev/remove/).

## Preuves et limites

| Point | Observation | Conséquence |
|---|---|---|
| Préfixe + W | Le binding natif ouvre déjà le workspace switcher. Une action native prend le pas sur un command key identique. | Vider explicitement `prefix_workspace_switcher`, puis lui attribuer un autre accès documenté. Vérifier `keybinds list`/doctor. |
| Popup distante | Le code exact 0.11.1 et `e2e/tui/popup_on_host_test.go` prennent en charge popup/scratch sur l’hôte distant. Une sonde clavier réelle Mac → SSH → Jasmine l’a confirmé. | La restriction annoncée par la page web n’est pas applicable à ce build. Une popup est viable ; le panneau reste un repli, sans l’imposer. |
| Exécution | La sonde reçoit hostname `jasmine`, son cwd distant, `TUIOS_SESSION`, le panneau d’origine et un socket présent. Entrée lui parvient. | Exécuter le picker et ses opérations Git sur Jasmine ; ne pas utiliser le type `shell`, qui tourne côté client. |
| Fermeture et focus | Après Entrée, la popup disparaît ; un seul panneau reste et le focus revient à son ID initial. | Pas de terminal durable ni d’injection de commande dans le shell existant. |
| Réutilisation | Dix recherches par cwd canonique et dix `focus-window` sur la même vue gardent deux panneaux au total, même ID et workspace 2. | Une petite couche d’identité suffit pour éviter les doublons ; verrouiller la création pour traiter deux ouvertures simultanées. |
| Autre session | Le build officiel refuse `switch_session` venant de Jasmine. Le client expérimental corrigé réalise dix transitions dans Kitty ; le client officiel témoin refuse toujours le même appel. | Solution prouvée par un correctif client limité au même daemon. Déclarer et intégrer ce client ou valider un futur correctif officiel avant livraison du parcours complet. |
| Plusieurs clients | Le build officiel n’exporte pas l’ID d’origine. Le patch expérimental expose `TUIOS_CLIENT_ID` depuis la réponse d’attach et l’utilise avec `--client`. Deux clients sont attachés à la même session au début du test. | Le bon client bascule dix fois, le client témoin reste en place. Garder ce ciblage explicite ; ne pas revenir à la sélection implicite par `-s`. |
| Catalogue natif | `tuios worktree ls --json` retourne `[]`, avant et après la liaison Git de pi-engine. | Cette commande catalogue les sessions reconnues par TUIOS, pas tous les worktrees Git. Utiliser Git et une découverte bornée de projets. |
| Performance | 13 lignes, dont 10 worktrees liés, un clone indépendant et un second dépôt : cinq scans complets sur fixtures, médiane 0,0396 s. | L’objectif d’affichage sous une seconde est plausible. Cette mesure ne couvre ni une UI achevée ni des dépôts réels volumineux. |
| Chemins et clones | Les fixtures contiennent des espaces. Deux clones au même remote gardent deux Git communs distincts. | Identité par chemin réel et Git commun, jamais par remote/branche seuls. Passer des argv ; ne pas construire de shell à partir du texte sélectionné. |
| Retrait Git | `git worktree remove` refuse le témoin dirty ; retire le témoin propre et conserve sa branche. | Ne pas utiliser `--force`, ne pas supprimer les branches. Revalider immédiatement avant écriture. |
| Checkpoints | Le retrait du témoin propre supprime son répertoire Git privé et son faux journal `pi-checkpoint-local`. | Un retrait Git brut perdrait les journaux privés. Archiver/vérifier les checkpoints avant la primitive, même si les références communes restent. |
| États Pi | Le Pi principal déclare `idle` via `program`, mais `confidence: none`, identité/session agent vides et preuve vieille de plus d’une heure. Le lanceur désactive les extensions. | Ne pas promettre un suivi exact des tours. Afficher source/ancienneté et inconnu/périmé ; étudier une extension minimale de signalement ou limiter explicitement l’affichage. |
| Sauvegarde | La configuration actuelle nomme explicitement les deux checkouts et sessions/profil. La conversion a restauré le Git commun et le worktree avec fichiers non committés identiques. | Pour les créations génériques, couvrir automatiquement les nouveaux chemins. Une restauration à un autre emplacement doit réparer les pointeurs absolus dans la copie, avant d’appeler Git. |

La sonde popup utilisait un client TUIOS en pseudo-terminal, sa propre
configuration et un daemon Mac nommé temporaire. Aucun binding actif du Mac n’a
été modifié. La fin du script a dépassé son délai : les marqueurs distants et
l’état final ont été relus séparément, puis la session et le daemon temporaires
ont été arrêtés. Il s’agit d’une preuve du parsing clavier et du transport réel,
pas d’une vérification visuelle du rendu dans la fenêtre Kitty du propriétaire.
Une seconde sonde, avec lecture continue du pseudo-terminal, a revérifié popup,
Entrée et retour de focus sans dépassement de délai. Elle a ensuite reproduit le
refus de commutation avec l’ID exact de son propre client ; son nettoyage s’est
terminé. Le rejet vient de `hostCommandAllowed` dans
`internal/session/tuiclient_host.go` : `switch_session` n’est pas dans sa liste
des commandes distantes autorisées, alors que le handler applicatif sait le
traiter. Aucune protection du client n’a été modifiée pour contourner le refus.
Ces observations décrivent l’audit initial. L’expérience complémentaire dans
`tuios-switch-experiment/` a ensuite validé le rendu et les touches dans une vraie
fenêtre Kitty, ainsi qu’une correction limitée du refus et le ciblage par client.
Le binaire expérimental n’a pas remplacé l’installation habituelle. Le client
corrigé est désormais livré par le dépôt dédié
[tuios-patched](https://host.tailnet.example/jeremiealcaraz/tuios-patched)
(voir l’étape 1 ci-dessous).

Les sessions de l’audit sont absentes après contrôle. Les dépôts temporaires de
cycle de vie ont été retirés ; les sessions/Pi du propriétaire sont restés ouverts.
Les essais n’ont pas créé/retiré de worktree dans le dépôt MimiRelation réel.
Sa liaison est une opération distincte, explicitement autorisée.

## Choix technique recommandé

| Option | Réutilisation utile | Limite pour cette demande |
|---|---|---|
| TUIOS natif | Popup, nouvelle fenêtre/panneau avec argv, focus, `list-windows`, `list-clients`, `switch-session`, états agents. | Le picker/worktree natif 0.11.1 ne couvre pas la découverte multi-projets ni notre placement ; la configuration `[worktree].path` du site est une fonctionnalité ultérieure. Le retrait natif annonce lui aussi une perte de checkpoints. |
| Worktrunk | Picker par dépôt, filtre, Entrée, Alt-c création, Alt-x retrait, `wt list --format=json`, previews. | Pas installé sur Jasmine ; pas de catalogue multi-projets/TUIOS/Pi intégré. Le retrait peut effacer la branche et partir en arrière-plan : conserver explicitement la branche et attendre le résultat. |
| Petit picker fzf + Git + TUIOS | Fzf/Git déjà présents ; catalogue borné à construire ; routage et confirmations adaptés. | La couche d’orchestration, les refus et les tests sont à écrire. |

Retenir un petit adaptateur fzf/Git/TUIOS pour la première livraison. Worktrunk
reste une option pour le cycle de vie après comparaison sur Jasmine, pas une
condition préalable. La commutation distante de session échoue même avec un seul
client attaché à la session source et son ID explicitement ciblé : ce blocage est
distinct de l’ambiguïté multi-client. Le patch expérimental résout maintenant ces
deux points dans une vraie instance Kitty ; son intégration déclarée reste à faire
avant livraison du trajet intersessions.

## Découpage d’exécution proposé

1. **Fait le 1er novembre 2026.** Client corrigé installé sur Marigold par
   [tuios-patched](https://host.tailnet.example/jeremiealcaraz/tuios-patched) :
   0.11.1 épinglé + un patch, `~/.local/bin/tuios` devant Homebrew, mise à jour
   par `tuios update` (fonction zsh des dotfiles), retour arrière conservé. La
   preuve Kitty à deux clients a été rejouée avec le binaire installé avant
   activation. Conserver un accès au workspace switcher lors du binding final.
2. Catalogue en lecture seule : racines bornées, exclusions des dépendances,
   erreurs visibles, identité canonique et collecte limitée. Affichage immédiat,
   rafraîchissement, annulation et états Pi honnêtes.
3. Ouvrir/rejoindre : argv direct, recherche parmi toutes les sessions et vues,
   choix si plusieurs vues, verrou de création et traitement d’une ouverture
   échouée sans duplication. Lancer Pi seulement sur action explicite.
4. Création : convention `projet.variante`, base et branche contrôlées, pas de
   reset, couverture automatique de sauvegarde/conversations et restauration
   isolée d’un témoin avant activation de l’action.
5. Retrait : confirmation, relire statut/processus/verrous/opérations Git,
   conservation des données ignorées utiles, archives des métadonnées privées,
   pas d’arrêt forcé ni de suppression de branche. Une vue ouverte, même idle,
   reste un processus actif ; la fermeture volontaire est une action séparée.
6. Installation/versionnement infra, binding client dotfiles, checks et runbook,
   puis tests d’erreur/concurrence/déconnexion. Aucune dépendance/app/URL/secrets
   déployés automatiquement à la création d’un worktree.

Une difficulté c2 convient à la seule liste/navigation ; le cycle de vie complet
reste c3. Estimation de planification : preuve initiale ½–1 jour, puis 2–4 jours
pour implémentation et vérifications une fois le trajet intersessions débloqué.
Le délai d’une correction TUIOS/versionnement client est à estimer séparément ;
il n’est pas absorbé implicitement par ces 2–4 jours. La popup distante réduit une
incertitude ; les cas multi-client, Pi et sauvegarde restent à traiter.

## Preuves conservées

- Issue : reçu Marigold `/tmp/jasmine-tuios-worktree-picker-receipt.json`,
  numéro 859, outcome `verified`.
- Source TUIOS exacte : `/tmp/tuios-worktree-feasibility-source`, notamment
  `internal/app/command_keys.go`, `internal/session/verb_switch_session.go`,
  `internal/session/daemon_command.go`, `internal/session/tuiclient_host.go` et
  `e2e/tui/popup_on_host_test.go`.
- Sonde distante : `/var/tmp/tuios-worktree-picker-audit-859/{opened,selected}.json`
  sur Jasmine. Aucune donnée applicative ni credential dans ces marqueurs.
  Deuxième preuve popup et refus intersessions :
  `~/.local/state/infra/tuios-worktree-picker-audit/client-proof.json` sur Marigold,
  outcome `partial`, nettoyage vérifié et message de refus conservé.
- Expérience résolutive :
  `~/.local/state/infra/tuios-worktree-picker-audit/switch-experiment/kitty-proof.json`,
  outcome `verified`, dix transitions, client témoin inchangé et nettoyage vérifié.
  Patch/helper et protocole : [`tuios-switch-experiment/`](tuios-switch-experiment/README.md).
- Cycle de vie :
  `/var/lib/mimirelation-workspace-backup/tuios-picker-audit-859/lifecycle-proof.json`
  sur Jasmine ; copie locale sous
  `~/.local/state/infra/tuios-worktree-picker-audit/`.
- Conversion réelle : reçu `pi-engine-worktree-conversion/receipt.json`, phase
  `complete`, snapshots `fdad36af` et `57d31fd6` ; voir la procédure liée plus haut.

Les fichiers `/tmp` et `/var/tmp` restent des artefacts d’audit, pas une
installation du picker. Ce document conserve les conclusions et les limites.
