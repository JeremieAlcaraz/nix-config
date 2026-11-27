# Todoux — tâches de fond de Marigold

`Todoux.app` regroupe les cinq miroirs Mutagen, les miroirs Git et l’export ChatGPT. Les sept identifiants d’agent déjà utilisés sont conservés. `Todoux Sauvegarde.app` est un bundle distinct, construit depuis le plist Restic versionné ; son interrupteur n'est pas partagé avec les syncs.

## Construction et contrôle (sans activation)

Depuis la racine d'`infra`, sur macOS 13 ou ultérieur avec Python 3, les outils en ligne de commande Xcode et ImageMagick :

```sh
out=$(mktemp -d)
python3 hosts/marigold/services/todoux/manage.py build --output "$out"
python3 hosts/marigold/services/todoux/manage.py build --backup --output "$out"
python3 hosts/marigold/services/todoux/manage.py check
```

La construction est locale, avec signature ad hoc et validation des plists. L’icône `todoux.png` est le visuel original issu du dossier Branding. `check` compare les plists embarqués et les labels chargés, signale les doublons et indique explicitement si le backup historique est encore en service. La présence dans Réglages se vérifie séparément dans **Général → Ouverture et extensions**.

## Installation neuve

`manage.py install` affiche un aperçu sans modifier la session. Ajouter `--apply` lance la construction et l’enregistrement dans la session utilisateur de Marigold ; ajouter `--backup` sélectionne l’app séparée. Les scripts appelés et la configuration locale du backup doivent déjà exister, conformément à leurs procédures respectives. Une installation existante conforme ne fait rien. Une dérive, un agent historique ou un bundle partiellement installé provoquent un refus plutôt qu'un remplacement automatique. Ne pas relancer une installation interrompue avant d’avoir vérifié ses labels dans `launchctl`.

Les installateurs historiques Mutagen, Miroirs Git et Restic du dépôt refusent la création d’un doublon si leur agent est déjà déclaré dans Todoux. Le `just schedule` du dépôt **ChatGPT Exporter** utilise la même garde sur Marigold ; les modifications des deux dépôts doivent être publiées ensemble.

## Bascule contrôlée du backup existant

Ne pas traiter le résultat du build comme une sauvegarde vérifiée. Avant toute bascule, relever le dernier snapshot, contrôler le label historique et son plist, vérifier que leur calendrier et environnement concordent avec le template et qu’aucun backup n’est en cours. Choisir une fenêtre hors du créneau planifié et conserver une copie du plist historique. `Todoux Sauvegarde.app` doit avoir l’**accès complet au disque** (Réglages → Confidentialité et sécurité) : sans lui, macOS bloque `~/Documents/branding` et le backup échoue. Cet accès est lié à l’app signée installée ; une reconstruction nécessite de le vérifier à nouveau. Arrêter uniquement l’agent historique, puis déplacer son plist hors de `~/Library/LaunchAgents` avant `install --backup --apply`. Vérifier qu’un seul agent existe et lancer ou observer une sauvegarde réelle depuis ce nouvel agent. Confirmer sa réussite, le snapshot attendu dans Restic et le nouvel interrupteur indépendant dans Réglages. Ne pas lire ou copier les secrets dans les journaux.

Si la validation échoue, désenregistrer le nouvel agent avec `~/Applications/Todoux\ Sauvegarde.app/Contents/MacOS/Todoux unregister com.jeremiealcaraz.todoux.backup.agent.1`, vérifier son absence et qu’aucun processus de sauvegarde n’est en cours, puis remettre et recharger le plist d’origine. Archiver le bundle retiré hors d’Applications. Le regroupement des sept autres tâches n’est pas concerné. Pour revenir à l’ancienne installation de ces tâches, procéder de même, agent par agent, avec les anciens plists archivés et sans coexistence des deux variantes.
