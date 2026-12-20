# Profil interactif distant : Fish + Starship

Profil commun pour les hôtes Debian, déclaré par workload dans
`hosts/<host>/services/<workload>/dev-shell.json`. Le gestionnaire retrouve les
workloads depuis l'inventaire de l'hôte ; aucune liste de machines parallèle.

```sh
just dev-shell jasmine          # plan local, sans connexion
just dev-shell jasmine apply    # paquets et configuration interactive
just dev-shell jasmine check    # empreintes, outils et démarrage Fish
```

Le premier hôte est Jasmine, dans son workload `pi-dev`. Pour un autre hôte,
ajouter son propre `dev-shell.json` sous un workload déjà inventorié, adapter les
chemins et examiner ses dépendances. Ce profil n'est pas un provisionneur de
machines. Le backend actuel accepte Debian avec un utilisateur root ; NixOS et
nix-darwin conservent Home Manager comme mécanisme de configuration.

## Convention des checkouts

Même règle que Worktrunk sur le Mac (`~/code/mimifit` et
`~/code/mimifit.epic-expo-migration-v1`) :

```text
/srv/<projet>             # checkout principal (champ repo)
/srv/<projet>.<variante>  # branche, epic ou expérimentation (champ variants)
```

L'état de l'atelier (sessions et profil Pi, lanceurs, dev-shell) reste hors du
checkout, par exemple sous `/srv/<projet>-dev`. La forme historique
`/srv/<projet>-dev/<projet>` reste acceptée par le validateur ; MimiRelation sur
Jasmine utilise la forme courte depuis le 2026-12-20.

Le checkout principal porte le nom du projet, jamais `repo`. Une variante est
déclarée par son seul suffixe (`"variants": ["pi-engine"]`), en minuscules,
chiffres et tirets ; elle vit à côté du principal avec ses propres ports et
données de test. `manage.py` refuse toute déclaration hors convention
(`tests/inventory/test-dev-checkout-layout.py`).

Fish apporte suggestions, coloration et complétion. Starship reprend le style
des dotfiles du Mac, avec hôte, Fish, dépôt et état Git. Le profil utilise Git,
ripgrep, fd-find, bat, fzf, tree et htop depuis les dépôts APT de la distribution.
`Ctrl-R` cherche l'historique, `Ctrl-T` les fichiers, `Alt-C` les répertoires.
Aucun gestionnaire de plugins ni copie complète des dotfiles.

Raccourcis : `c` (dépôt de cet hôte), `pi`, `gs`, `ga`, `gc`, `gd`, `gdc`,
`gl`, `gp`, `gpl` (pull fast-forward seulement), `ll`, `la`, `t2`, `t3`,
`..`, `...`, `reload`, `shell-help`. `ll` et `la` utilisent eza avec les mêmes
options que le Mac : icônes, dossiers en premier et exclusions des dotfiles Zsh.
`lla` affiche tout sans ces exclusions. eza **0.23.5** est installé dans
`state_root/bin` depuis l'archive officielle Linux x86_64 musl, avec SHA-256
épinglé dans `tools.json` (métadonnée digest de la release GitHub officielle).
Son binaire est ensuite inclus dans les empreintes du reçu ; aucun dépôt APT
supplémentaire. `bat` utilise le binaire Debian batcat ;
`fd` conserve sa fonction native de recherche. Les commandes Git restent
visibles grâce aux abréviations Fish. Aucun alias de reset automatique.

Le shell de connexion reste Bash : un bloc strictement interactif de `.bashrc`
exécute Fish. Cela couvre aussi les nouveaux terminaux du daemon TUIOS existant,
sans le redémarrer. SSH non interactif et scripts conservent leur shell. Les
terminaux déjà ouverts gardent leur processus ; `exec fish` permet de migrer un
terminal libre. Ne jamais envoyer cette commande dans un terminal occupé.

La configuration commune et son reçu sont sous `state_root` déclaré, déjà inclus
dans les chemins du workload. Le seul fichier Fish installé dans le compte est
`~/.config/fish/conf.d/50-infra-dev-shell.fish` ; il charge ce profil. Les autres
fichiers Fish et l'historique sont préservés. La configuration Starship est
explicite via `STARSHIP_CONFIG`, sans écrasement du fichier utilisateur habituel.
Avant modification de `.bashrc`, une copie unique est conservée dans state_root.
Le gestionnaire refuse une configuration appartenant à un autre profil.

`apply` est idempotent ; les versions APT suivent la distribution (elles ne sont
pas figées à un instantané). Starship reste fourni et épinglé par le workload ;
son chemin est déclaré, sa présence vérifiée avant toute installation. Le profil
ne remplace ni la version ni le reçu du pilote Pi.

Références : [Fish 3.6](https://fishshell.com/docs/3.6/interactive.html),
[Starship Fish](https://starship.rs/guide/#step-2-set-up-your-shell-to-use-starship),
[eza installation](https://github.com/eza-community/eza/blob/v0.23.5/INSTALL.md),
[TUIOS 0.13.3](https://github.com/Gaurav-Gosain/tuios/blob/v0.13.3/docs/CONFIGURATION.md).
