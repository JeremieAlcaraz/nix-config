# Outils tuios-tools épinglés

Popups et relais TUIOS (`worktrees`, `urls`, `tuios-open`) du dépôt
`jeremiealcaraz/tuios-tools`, installés sur chaque machine où tournent des
sessions TUIOS : une popup s’exécute sur la machine de sa session.

`release.json` fixe la révision, la version de Go et l’empreinte de chaque
binaire par plateforme, ainsi que les hôtes et leur dossier d’installation.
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
recopier les empreintes, puis `install` et `check` sur chaque hôte.

Hôtes : `marigold` (local), `jasmine` (`mimirelation`). `aster` est déclaré mais
bloqué : son Tailscale 1.96.4 refuse le tunnel du relais `tuios-open`.

Les raccourcis (`prefix+l`, `prefix+y`) sont dans dotfiles `tuios/config.toml`.
Le relais du Mac : `hosts/marigold/services/tuios-open/`.
