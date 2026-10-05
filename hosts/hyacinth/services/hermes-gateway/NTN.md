# Notion CLI natif et auto-update stable — #845

Issue : https://host.tailnet.example/jeremiealcaraz/infra/issues/845
Dépendance : [credentials déclaratifs #844](NOTION.md).

## Politique déclarée

- Binaire officiel Linux x86_64 musl, pas de npm/Node.js supplémentaire.
- Dernier `latest.txt` officiel, **semver stable uniquement** (pas de prerelease,
  ni downgrade automatique). Notion décrit encore son CLI comme Beta : « stable »
  ici signifie release publiée sans suffixe alpha/beta, pas garantie de maturité.
- `ntn-update.timer` : quotidien 04:30 UTC + jitter jusqu'à 30 minutes,
  Persistent=true. Service borné à cinq minutes, 256 MiB et 50 % CPU.
- Git décrit la politique, les chemins et les contrôles, pas une version figée.
  `/opt/ntn/status.json` décrit la version effective et la dernière opération.

## Distribution et confiance

Sources officielles consultées :
<https://developers.notion.com/cli/get-started/installation> et
<https://ntn.dev/install.sh>.

L'installateur officiel utilise `latest.txt`,
`releases/vX.Y.Z/ntn-x86_64-unknown-linux-musl.tar.gz` et son `.sha256`, puis copie
le binaire en place. La documentation propose `ntn update`, sans garantir un
update isolé/atomique. Le helper infra emploie donc **ces artefacts officiels**,
sans exécuter un script téléchargé ou un auto-updater sur le binaire actif.

TLS obligatoire, y compris redirects ; tailles et durées bornées. Checksum SHA-256
vérifié avant extraction du **seul fichier attendu**, membre régulier ELF ; pas
d'extractall ni d'exécution d'un fichier checksum. Le checksum vient du même
éditeur : protège de la corruption mais n'est pas une signature indépendante.

## Promotion et rollback

Candidat et HOME privés sous `/opt/ntn/.candidate-*`, nettoyage sur succès/échec.
Tests avant publication : version attendue, help des commandes utilisées et
`ntn api v1/users/me` authentifié (GET), sans afficher la réponse.
L'updater charge uniquement `NOTION_API_TOKEN` depuis le `.env` déclaré #844,
pas les credentials Telegram/Clover. Aucun login interactif ou changement de clé.

Release immuable `/opt/ntn/releases/vX.Y.Z/ntn`, liens atomiques `current` et
`previous`. Compensation sur erreur de promotion, ancien binaire gardé sur échec
download/check/probe. Verrou `update.lock` non bloquant contre les chevauchements.
Les commandes déjà lancées gardent leur ancien exécutable ; les suivantes utilisent
le nouveau. Les releases historiques ne sont pas effacées automatiquement :
surveiller l'espace disque avant un éventuel nettoyage opérateur hors current/previous.

Launcher `/usr/local/bin/ntn`, déjà dans le PATH du gateway ; pas de restart Hermes.
`ntn update` au premier argument est redirigé vers la procédure infra, plutôt qu'un
self-update en place. Ce n'est pas une frontière de sécurité pour root : ne pas
lancer directement le self-update du binaire de release ou contourner le launcher.

## Commandes

```sh
just hyacinth-ntn dry-run
just hyacinth-ntn apply hyacinth
just hyacinth-ntn check
just hyacinth-ntn update
just hyacinth-ntn pause
just hyacinth-ntn rollback
```

`dry-run` : sans SSH, download, secret ou écriture. `apply hyacinth` converge le
worker et les units, valide/promote d'abord la release, puis publie le launcher et
active le timer. Refuse une installation préexistante non gérée. Ne provisionne
pas de host, ne modifie pas la version/runtime d'Hermes et ne redémarre pas son service.

`rollback` suspend d'abord le timer puis revalide et active `previous`, en gardant
l'ancienne current comme previous. Au premier install, aucune version précédente :
le rollback échoue explicitement, sans désinstaller le CLI. Suspendre les updates
avant investigation/retour arrière ; réactiver après décision via apply ou commande
systemd opérateur. Ne pas supprimer un verrou pour forcer une mise à jour.

## Diagnostic et limites

`check` retourne uniquement version/current/previous et statut/phase d'opération.
Les logs système ne contiennent pas la réponse Notion ou le token. Les erreurs
subprocess sont supprimées ; une phase constante identifie le contrôle échoué.
Pas de requête d'écriture Notion ni de contenu utilisateur affiché dans les tests.

En cas de crash/power loss, inspecter current/previous/status avant reprise ; les
liens atomiques ne constituent pas une transaction multi-fichiers universelle.
Ne pas confondre les tests offline de compensation avec une répétition de coupure
électrique en production. Les futures versions majeures peuvent changer le contrat :
les probes doivent refuser le candidat incompatible, sans changer la version active.

## Tests

```sh
python3 tests/inventory/test-hyacinth-ntn.py
shellcheck hosts/hyacinth/scripts/ntn-setup.sh hosts/hyacinth/services/hermes-gateway/bin/ntn-managed
```

Faux artefacts/versions : checksum, ELF/member régulier, liens malveillants,
version stable, downgrade, interruption, immutabilité, atomicité, compensation,
rollback, chevauchement et dry-run. Validation réelle séparée depuis Hyacinth et
le terminal Hermes, avec credentials existants ; aucune inférence LLM payante.
