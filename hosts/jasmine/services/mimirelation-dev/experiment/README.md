# Expérimentation MimiRelation #121 sur Jasmine

Le checkout indépendant est `/srv/mimirelation-dev/mimirelation.pi-engine`, branche
`pi-engine-test`. Il conserve le HEAD `25cc4a1e21564540c3d2e7fe91de350e9d10dbc7`,
les changements non committés et les références de checkpoints Pi du dossier Mac.
La comparaison finale couvre 345 fichiers hors `.git`, dépendances et builds,
ainsi que HEAD, branche, références, configuration Git, index et diff.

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

## Reconstruction après restauration du workspace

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
