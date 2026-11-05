# Outils tuios-tools épinglés

Popups et relais TUIOS (`worktrees`, `urls`, `tuios-open`) du dépôt
`jeremiealcaraz/tuios-tools`, installés sur chaque machine où tournent des
sessions TUIOS : une popup s’exécute sur la machine de sa session.

`release.json` fixe la révision, le `vendorHash` Nix, la version de Go et
l’empreinte de chaque binaire Linux, ainsi que les hôtes et leur dossier.

Marigold (`managed: home-manager`) est construit par Nix
(`nix/home/tuios-tools.nix`, Go 1.26 du nixpkgs épinglé) et installé par
`darwin-rebuild switch` ; `install marigold` le refuse, `check marigold` vérifie
que les liens pointent vers le store et la version.
La construction (`git archive` de la révision, `go build -trimpath`) est
reproductible : deux constructions depuis zéro donnent les mêmes empreintes.
Une empreinte différente (autre Go, autre révision) refuse l’installation.

```sh
just tuios-tools                  # plan
just tuios-tools build            # construit et vérifie, dans ~/.cache/infra/tuios-tools/<rev>
just tuios-tools install jasmine  # installe (empreinte revérifiée sur place)
just tuios-tools check jasmine    # compare l’installé à l’épinglé
just tuios-tools pin              # nouvelle révision : empreintes à recopier
```

Monter de version : changer `rev` (et `go` si besoin), `just tuios-tools pin`,
recopier les empreintes, puis `install` et `check` sur chaque hôte Linux. Si
les dépendances Go changent, recalculer `nix.vendorHash` (Nix donne la bonne
valeur au premier échec), puis `darwin-rebuild switch` pour Marigold.

Hôtes : `marigold` (home-manager), `jasmine` (`mimirelation`), `aster`
(`root@aster…`, Tailscale ≥ 1.104.4 requis pour le tunnel du relais, voir
`hosts/aster/runbook.md`).

Les raccourcis (`prefix+l`, `prefix+y`) sont dans dotfiles `tuios/config.toml`.
Le relais du Mac : `hosts/marigold/services/tuios-open/`.
