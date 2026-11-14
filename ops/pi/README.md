# Pi global et socle partagé (infra#867)

Un seul mécanisme installe, sur une machine Linux, le Pi officiel épinglé, un Node épinglé et le socle `base` d'`agents` construit à une révision fixe, puis ajoute ce socle aux `packages` des comptes déclarés. Contrat du socle : [`docs/reference/pi-base-contract.md`](../../docs/reference/pi-base-contract.md).

| Fichier | Rôle |
|---|---|
| `release.json` | Pins : Pi, Node (sha256 par architecture), révision `agents`, sha256 du `build.json` du socle, skills attendus |
| `runtime/package{,-lock}.json` | Pi exact et lockfile v3 (https + intégrité), installé par `npm ci --ignore-scripts` |
| `manage.py` | Côté Marigold : plan, construction, bundle, envoi SSH |
| `remote.py` | Côté cible (root) : apply, check, rollback |
| `test-targets.json` | Conteneurs temporaires de test ; les hosts durables viennent de `capabilities.yaml` |

Pour un host durable, sélectionner `pi` et `remote-access` dans `requested`, puis déclarer le compte dans `hosts/<host>/capabilities.yaml` :

```yaml
pi_account:
  user: root
  agent_dir: ~/.pi/agent
  # transport: tailscale  # facultatif ; ssh par défaut
```

Le [contrat capacités/agents](../remote-workspace/README.md) fournit le schéma complet et la matrice générée. L'adaptateur cible les hosts actifs Debian/Ubuntu ; Mimosa/NixOS nécessite un adaptateur Magnolia séparé. Aster conserve `tailscale ssh root@aster`. Les anciens `hosts/<host>/pi.json` restent lisibles en repli, mais un doublon avec les capacités est refusé. Aucun nouveau `pi.json` n'est nécessaire.

## Commandes

```sh
just pi plan                     # hors ligne : pins, release attendue, cibles, comptes
just pi build                    # construit le socle à la révision épinglée et vérifie le pin
just pi check <cible>            # lecture seule : drift release, lanceur, comptes, chargement
just pi apply <cible>            # installe si absent, bascule, configure ; idempotent
just pi rollback <cible>         # revient à la release précédente conservée
just pi-test                     # tests hors ligne
```

## Sur la cible

- `/opt/infra/pi/releases/<id>/{node,runtime,base,receipt.json}` : releases immuables. `<id>` dérive de tous les pins.
- `current` et `previous` sont des liens. La bascule remplace `current` de façon atomique et ne supprime aucune release.
- `/usr/local/bin/pi` est un lanceur marqué `infra-managed` qui appelle le Node de `current`. Node n'est pas ajouté au PATH.
- `~<compte>/.pi/agent/settings.json` reçoit uniquement `/opt/infra/pi/current/base` dans `packages`. Les autres clés, les sessions, `auth.json` et les modèles ne sont ni lus ni modifiés. Un dossier absent est créé en `0700`.
- `receipt.json` contient l'empreinte de l'arbre. `check` signale toute modification (contenu, mode, lien) et `apply` refuse alors de continuer.

Les situations suivantes provoquent un refus sans réparation automatique :

- un staging partiel ;
- un lanceur `pi` étranger ;
- des settings en lien symbolique ou invalides ;
- une empreinte Node, Pi ou socle différente ;
- une révision `agents` non publiée.

Aucun agent n'est redémarré. Un processus Pi déjà lancé garde ses fichiers et utilise la nouvelle release à son prochain démarrage.

## Mise à jour

1. Publier la révision `agents`, puis modifier `agents.rev` (et/ou `pi` + `runtime/`, ou `node`) dans `release.json`.
2. Lancer `just pi pin` et recopier l'empreinte `build.json` affichée dans `base_build_sha256`.
3. Lancer `just pi plan`, `just pi-test`, puis commit.
4. Lancer `just pi apply <cible>`, puis `just pi check <cible>`.

## Retour arrière

`just pi rollback <cible>` rebascule `current` sur `previous` après avoir vérifié l'empreinte de `previous`. `check` signale ensuite un drift de `current` tant que `release.json` n'a pas été remis sur ce pin, ou que l'opération n'a pas été réappliquée. Ce signalement est voulu.

## Hors périmètre

Les éléments suivants ne font pas partie de ce mécanisme :

- le retrait des anciennes installations (npm global, `pi-gitea` en double, lanceurs `--no-*`) : #871/#868 ;
- le portage SDK : #870 ;
- les credentials Gitea par compte ;
- le nettoyage des anciennes releases (manuel).

Le Mac (Marigold) n'est pas une cible.
