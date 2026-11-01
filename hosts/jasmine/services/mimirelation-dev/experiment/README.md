# Expérimentation MimiRelation #121 sur Jasmine

Le dossier `/srv/mimirelation-dev/mimirelation.pi-engine` est un worktree lié au
Git commun de `/srv/mimirelation-dev/mimirelation`, sur la branche existante
`pi-engine-test`. Il conserve le HEAD `25cc4a1e21564540c3d2e7fe91de350e9d10dbc7`,
les changements non committés et les références de checkpoints Pi du dossier Mac.
D’abord rendu indépendant pour permettre le retrait du parent Mac, il a été lié
au dépôt principal sur Jasmine après autorisation le 1er novembre 2026.
La comparaison finale couvre 345 fichiers hors `.git`, dépendances et builds,
leurs permissions/liens, HEAD, branche, index, diff staged/unstaged et références.

Depuis le Mac :

```sh
mimirelation experiment
# ouvrir ensuite http://127.0.0.1:8791
```

La commande réutilise un tunnel SSH dédié ; après veille ou perte du réseau, la
relancer. La démo écoute uniquement sur `127.0.0.1:8791` sur Jasmine. Les deux moteurs
sont testés successivement sur trois contacts fictifs, via le vrai modèle Clover.
Le transport Python tourne localement sur Jasmine et lit la clé serveur existante
sans la copier. Le service `mimirelation-pi-engine-demo.service` démarre au boot et
redémarre après une erreur, avec une limite de mémoire de 384 Mio. Le runtime
canonique reste sous `/srv/mimirelation-dev/mimirelation`.

Pour modifier l’expérimentation, ouvrir le shell TUIOS avec `mimirelation`, puis :

```sh
cd /srv/mimirelation-dev/mimirelation.pi-engine
pi --variant pi-engine
# après modification de la démo, redémarrage explicite :
systemctl restart mimirelation-pi-engine-demo.service
```

`pi --variant pi-engine` utilise le même profil Clover, mais un contexte dédié et
les conversations sous `/srv/mimirelation-dev/sessions/pi-engine`. Le lanceur
principal continue de cibler le checkout canonique.

Le travail #121 reste non committé et n’est pas publié par la migration. Sa source
est incluse dans `../harmonize/config.json` et la variante dans `../dev-shell.json`.
Le timer existant sauvegarde Git et les fichiers non committés toutes les 30 minutes.
Les dépendances, builds et binaires se reconstruisent ; le service et le tunnel ne
sont pas un état sauvegardé. Le reçu du retrait Mac est sous
`~/.local/state/infra/mimirelation-dev/pi-engine-move/receipt.json` sur Marigold.

## Liaison Git vérifiée — 1er novembre 2026

La procédure ponctuelle [`link-worktree.py`](link-worktree.py) a importé 243
références sans conflit et sans modifier les références préexistantes du principal.
Elle a enregistré un worktree sans checkout, déplacé seulement son fichier `.git`
puis exécuté `git worktree repair`. Le dossier de travail n’a pas bougé.
L’index, les journaux et les métadonnées privées ont été restitués ; seule la racine
Mac obsolète des trois journaux de checkpoints est adaptée au chemin Jasmine.
Les autres champs de ces journaux sont identiques. Le Git commun reprend la
configuration Linux du principal ; l’ancienne configuration Mac est archivée.

- Avant : snapshot chiffré `fdad36af`, restauration isolée des deux Git indépendants.
- Après : snapshot `57d31fd6`, restauration isolée du Git commun et du worktree,
  avec réparation des deux pointeurs dans la copie restaurée avant vérification.
- Branche, index, diff et fichiers des deux dossiers identiques ; `git fsck --full`
  passe sur les dossiers actifs et restaurés. Conversations/profil inchangés.
- Service canonique resté actif avec le même PID ; seule la démo a été arrêtée
  puis relancée, avec HTTP 200. Timer workspace réactivé.

Le reçu définitif est
`/var/lib/mimirelation-workspace-backup/pi-engine-worktree-conversion/receipt.json`
sur Jasmine, phase `complete`. Le `before.json` contient les empreintes et
l’ancien `.git` complet est conservé dans `original.git` sous ce même dossier.
Ces preuves ne sont pas un checkout supplémentaire à utiliser. Les snapshots
spécifiques à la conversion ont leurs propres tags, sans appliquer de rétention
supplémentaire pendant cette opération. Ne pas rejouer `--apply` ; lire le reçu.
Trois tests sur dépôts jetables couvrent adoption, restauration et refus avant
mutation ; ils passent sur Mac et Jasmine.

L’audit du picker TUIOS est consigné dans
[`WORKTREE-PICKER-AUDIT.md`](../WORKTREE-PICKER-AUDIT.md), pour
[infra#859](https://host.tailnet.example/jeremiealcaraz/infra/issues/859).

## Reconstruction après restauration du workspace

Restaurer ensemble le principal, le worktree et les conversations/profil. Le
fichier `.git` du worktree et le fichier `gitdir` de son administration sous
`mimirelation/.git/worktrees/` contiennent des chemins absolus. À un emplacement
isolé, les faire pointer tous deux vers la copie restaurée avant d’appeler Git,
puis exécuter `git -C <principal-restauré> worktree repair <variante-restaurée>`.
Ne jamais lancer Git depuis un worktree restauré dont le `.git` vise le dépôt actif.
L’exemple testé se trouve dans `backup_and_restore()` de `link-worktree.py` et
`tests/inventory/test-pi-engine-worktree.py` à la racine d’infra.

Dans le checkout restauré sur Jasmine :

```sh
npm ci --ignore-scripts --no-audit --no-fund
# binaire Linux requis uniquement pour les fixtures de tests :
node scripts/install-pocketbase.mjs
node --test --test-concurrency=1 --experimental-strip-types tests/assistant*.test.mjs tests/assistant*.test.ts
```

Depuis infra sur Marigold, après autorisation du déploiement :

```sh
scp hosts/jasmine/services/mimirelation-dev/experiment/mimirelation-pi-engine-demo.service mimirelation:/etc/systemd/system/
ssh mimirelation 'systemd-analyze verify /etc/systemd/system/mimirelation-pi-engine-demo.service && systemctl daemon-reload && systemctl enable --now mimirelation-pi-engine-demo.service'
mimirelation experiment
```

Rétablir les configurations de sauvegarde et de shell avec les déclarations
courantes ; ne jamais rejouer les migrations historiques #856/#858 ou le renommage
`repo` pour installer cette démo. Pour suspendre uniquement l’expérimentation :
`systemctl disable --now mimirelation-pi-engine-demo.service` sur Jasmine.

Le dossier Mac `~/code/mimirelation-pi-engine` a été supprimé après cette comparaison
et la restauration du snapshot `e23e548c` (2026-11-01). Les anciens processus locaux
sont arrêtés ; le service canonique a conservé son PID pendant l’opération.

Validation du déplacement : installation verrouillée, 56 tests chat réussis sur
Linux, comparaison réelle des deux moteurs dans le navigateur et restauration
isolée des quatre sources de sauvegarde. Cet essai confirme le fonctionnement
après migration ; il ne constitue pas un benchmark de qualité des moteurs.
