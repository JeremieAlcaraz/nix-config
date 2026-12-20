# Relais tuios-open sur Marigold

Ouvre dans le navigateur du Mac les liens choisis dans une session TUIOS qui
tourne sur une autre machine (popup `urls`, `prefix+y`, ou `tuios-open <lien>`).
Code : dépôt `jeremiealcaraz/tuios-tools` (`cmd/tuios-open`, `internal/opener`).

## Chemin d’un lien

1. Sur Jasmine ou Aster, `urls` (⏎) ou `tuios-open <lien>` écrit le lien dans
   `/root/.cache/tuios-open.sock`.
2. Ce socket n’existe que pendant une connexion SSH de l’alias `jasmine-tuios`
   (`hosts/jasmine/services/mimirelation/workspace/ssh-config`) ou `aster-tuios`
   (`hosts/aster/ssh-config`), celle que TUIOS ouvre pour `[hosts.jasmine]` ou
   `[hosts.aster]`. Son `RemoteForward` le relie au socket du Mac.
3. Sur le Mac, launchd écoute `~/.local/state/tuios-open/open.sock` (mode
   `0600`, dossier `0700`) et lance `tuios-open serve` à chaque connexion
   (`inetdCompatibility`) : un lien lu, vérifié, passé à `/usr/bin/open`, réponse
   `ok` ou `err <raison>`. Aucun processus entre deux liens, aucun port réseau.

Seuls les liens `http(s)` avec une machine, sans espace ni caractère de
contrôle, sont ouverts. Risque accepté : un root d’une machine reliée peut
ouvrir des pages web dans le navigateur du Mac, rien d’autre.

L’alias dédié évite qu’un `ssh mimirelation` ordinaire reprenne le socket puis
le supprime en se fermant. Tailscale SSH remplace un vieux socket laissé par
une coupure (vérifié sur Jasmine). Il faut Tailscale ≥ 1.98 pour ce
`RemoteForward`, ≥ 1.104.4 recommandé (correctifs TS-2026-014). Jasmine
(1.102.3) et Aster (1.96.4) sont passés en 1.104.5 le 5 novembre 2026 ; procédure
dans leurs runbooks.

Sans tunnel (connexion pas encore réétablie, machine non reliée), ⏎ dans `urls`
copie le lien (OSC 52) et le signale ; `tuios-open` sort en erreur
« relais du Mac injoignable ».

## Installation : `darwin-rebuild switch`

Tout est déclaré dans `nix/home/tuios-tools.nix` (home-manager) : Nix construit
`worktrees`, `urls` et `tuios-open` depuis la révision et le `vendorHash` de
`ops/tuios-tools/release.json`, les lie dans `~/.local/bin`, crée les dossiers
privés et charge le LaunchAgent (`launchd.agents.tuios-open`). Un nouveau Mac
n’a rien d’autre à faire.

```sh
just tuios-open           # plan
just tuios-open check     # binaire du store épinglé, agent, socket privé, relais qui refuse un non-lien
```

Première bascule depuis l’ancienne installation par script : retirer l’agent
posé à la main, sinon home-manager refuse de l’écraser :

```sh
launchctl bootout gui/$(id -u)/com.jeremiealcaraz.tuios-open
rm ~/Library/LaunchAgents/com.jeremiealcaraz.tuios-open.plist
```

Après un changement de `addr` dans `[hosts.jasmine]`, TUIOS ne recompose pas le
lien à chaud : lancer `tuios config apply` hors de TUIOS (le lien vers Jasmine
est rétabli ; les sessions de Jasmine continuent).

Erreurs du relais : `~/.local/log/tuios-open/error.log` (une ligne par lien
refusé, sans autre donnée).

Références : `man 5 launchd.plist` (`Sockets`, `inetdCompatibility`),
`man 5 ssh_config` (`RemoteForward` vers un socket Unix).
