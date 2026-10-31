# Sauvegarde du workspace Jasmine — infra#856

Le checkout Git `/srv/jasmine-pi-dev/repo`, les sessions Pi et le profil minimal
sont sauvegardés dans le dépôt Restic chiffré déjà configuré pour MimiRelation.
Les credentials restent référencés par le fichier root existant ; ils ne sont ni
recopiés dans cette déclaration ni affichés.

Le tag **`jasmine-workspace`** sépare ces snapshots de `mimirelation,pocketbase`.
La rétention est de 7 sauvegardes quotidiennes et 4 hebdomadaires. Le timer
`jasmine-workspace-backup.timer` s'exécute toutes les 30 minutes avec un décalage
aléatoire de deux minutes au maximum. Une sauvegarde n'arrête pas l'application.
Les verrous Restic existants restent applicables : un conflit avec la sauvegarde
PocketBase est un échec visible, jamais un `unlock` ou un rejeu implicite.

Sont conservés `.git`, les modifications suivies et non suivies, les conversations
Pi et les paramètres du profil. Sont exclus les dépendances, caches, distributions
compilées, données PocketBase et emplacements usuels de secrets ; voir
[`config.json`](config.json). `auth.json`, fichiers `.env*`, clés PEM et clés SSH
ne sont pas inclus. La clé Clover reste exclusivement dans son emplacement serveur.
Les contenus des conversations et du code sont donc privés, chiffrés hors hôte.

## Installation et preuve

Depuis la racine d'`infra` :

```bash
just jasmine-git-workspace backup-install
just jasmine-git-workspace backup-verify
just jasmine-git-workspace backup-enable
```

La vérification crée un témoin non committé et un faux `.env*` destiné à prouver
l'exclusion, prend un snapshot, puis le restaure sous un répertoire temporaire root
privé de `/var/tmp`. Elle compare le SHA256 de chaque fichier inclus, les liens
symboliques et le HEAD Git. Elle vérifie également l'absence du faux `.env*` et de
tous les motifs exclus dans l'arbre réellement restauré. Les témoins sont retirés
du workspace et le répertoire restauré est supprimé automatiquement.
Toute modification des sources pendant cette preuve provoque un refus de succès.
Les sauvegardes périodiques font la même comparaison avant/après lecture, sans
restauration complète à chaque passage.

Les reçus root privés sont sous `/var/lib/jasmine-workspace-backup/` :
`last-success.json` et `restore-proof.json`. Leur contenu borné contient les IDs de
snapshot, nombres de fichiers et empreintes, jamais les fichiers ou conversations.
Le timer n'est activable par le manager qu'après une restauration vérifiée.

## Restauration réelle

Commencer par lister uniquement le host `jasmine` et le tag `jasmine-workspace`
dans Restic avec les références de configuration existantes. Restaurer le snapshot
choisi vers **un répertoire isolé root privé**, vérifier le Git et les sessions,
puis revoir le résultat avant toute adoption comme workspace actif. Ne jamais
restaurer directement par-dessus une session Pi ou un checkout en cours d'édition.
Les chemins absolus sont restitués sous la cible (`<cible>/srv/jasmine-pi-dev/...`).
La restauration des dépendances se fait ensuite à partir du lockfile ; elles ne
sont pas archivées. Une sauvegarde du workspace ne remplace pas celle de PocketBase.

La sauvegarde n'inclut pas les paramètres du démon TUIOS sous
`/root/.local/state/tuios`, ni son état mémoire. La déclaration du pilote permet de
recréer les terminaux ; les conversations Pi persistantes sont bien sauvegardées.
