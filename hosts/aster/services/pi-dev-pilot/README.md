# Pilote de développement MimiRelation via TUIOS

Workload `aster/pi-dev-pilot`, CT112 sur Crocus, déclaré dans l'inventaire d'Aster.
Ce pilote utilise le worker existant pour éprouver le développement distant avant
une éventuelle migration du poste de travail. Jasmine continue d'exécuter l'app.

## Déclaration et reconstruction

TUIOS suit le pin unique [`ops/tuios/release.json`](../../../../ops/tuios/release.json) (version, commit, empreinte du binaire Linux), installé par `just tuios install aster`. `pilot.json` épingle Pi 1.4.0
installé par `ops/pi` sous `/usr/local/bin/pi`, le commit initial MimiRelation et les chemins runtime.
`manage.py` est l'entrypoint reproductible ; le défaut est un dry-run offline.

```sh
just aster-dev-pilot                 # déclaration, aucune connexion
just aster-dev-pilot apply           # convergence explicite du pilote
just aster-dev-pilot check           # contrôles distants en lecture seule
just aster-dev-pilot smoke           # appel modèle explicite, outils de lecture seulement
just aster-dev-pilot start           # crée la session si absente ; jamais de rejeu si existante

tuios attach --host aster mimirelation-pilot
```

Prérequis : `tailscale`, `git`, Python 3 et TUIOS à la version de `ops/tuios/release.json` sur Marigold ;
bootstrap du workload `aster/ai-worker` et ses credentials déjà configurés.
La reconstruction de ce pilote ne met pas à jour le vieux runtime Pi du worker.
Sa modernisation constitue une opération distincte. La version installée peut
être ancienne tout en étant compatible avec le premier test ; ne pas confondre
le CLI distant avec la version du SDK Pi éventuellement utilisée par une app.

Pour reproduire la graine, `~/code/mimirelation` doit posséder `main` exactement au
commit déclaré. L'apply crée un bundle Git des seuls objets suivis de `main`,
le transfère puis clone un checkout avec l'origin Gitea canonique. Les `.env`,
les données locales et `node_modules` ne sont pas copiés. Un checkout existant
n'est jamais reset, nettoyé ou resynchronisé. Si `main` avance avant reconstruction,
revoir explicitement le pin dans `pilot.json`.

L'installation TUIOS utilise `tuios hosts sync aster --start` : le synchroniseur
officiel vérifie les checksums publiés, puis notre check vérifie le SHA256 du
binaire déclaré. Aucun daemon existant n'est redémarré. Le daemon TUIOS natif
est géré par son CLI, d'où `runtime: external` dans l'inventaire : il n'existe
pas d'unité systemd pour ce pilote. Fermer le client conserve Pi. Après reboot,
relancer TUIOS restaure le layout ; Pi doit être repris explicitement, ses
processus ne sont pas ressuscités. Aucun nouveau port réseau n'est publié.

## Profil minimal et frontières

- Checkout : `/srv/pi-worker/runs/mimirelation-tuios-pilot/repo`.
- Profil : même racine, sous `profile/` ; sessions Pi dans `sessions/`.
- Paramètres versionnés dans `settings.json`, launcher dans `launch.sh`.
- Aucun package, extension, skill ou prompt découvert : options explicites
  `--no-extensions --no-skills --no-prompt-templates --no-themes`.
- Outils Pi de base en interactif ; le smoke utilise seulement `read,ls,grep,find`.
- Provider `clover`, modèle exact `gpt-6-luna`. `models.json` et `auth.json` sont
  des liens vers la configuration/les credentials existants d'Aster. Aucune
  valeur secrète n'est copiée dans ce service ou affichée par ses checks.
- Dépendances confirmées : `aster/ai-worker` et `clover/cliproxyapi`.
- Pas de modification du SDK, des données PocketBase ou du miroir Marigold → Jasmine.

Le pilote tourne sous le compte root de confiance du worker existant. Les
consignes du launcher ne constituent pas un sandbox. Ne pas le présenter comme
une isolation de sécurité du host. Une adoption durable demande de revoir le
compte de développement et les accès réellement nécessaires.

Gitea reste une étape séparée : le remote Git est configuré, mais ni auth SSH
Gitea, ni Tea, ni skills Gitea ne sont certifiés par ce pilote. Ajouter ensuite
une sélection explicite de capacités, avec leurs dépendances ; ne pas synchroniser
le harness personnel entier. Les outils navigateur locaux de Marigold ne sont
pas accessibles automatiquement depuis Aster.

## Validation observée le 27 octobre 2026

- `apply` puis `check` : version Pi, version/hash TUIOS, graine Git, hashes des
  sources déployées et liens de credentials vérifiés.
- Appel réel Pi → Clover/gpt-6-luna sans outil : `PILOTE_OK`.
- `smoke` : lecture de `package.json` et `server/chat/runtime.mjs`, réponse
  pertinente sur le runtime du chat et sa commande de tests.
- Session interactive `mimirelation-pilot`, fenêtre `pi` : demande transmise
  via TUIOS, appel réel à `read package.json`, réponse reçue et retour au prompt.
- Checkout resté propre après les deux exercices de lecture.

Ce relevé ne certifie pas encore les builds/tests applicatifs sur Aster, l'accès
Gitea, le navigateur distant, les sauvegardes ou une livraison vers Jasmine.

## Données, arrêt et retrait

Ce workspace reste jetable, conformément au contrat d'Aster ; il n'est pas
sauvegardé. Aucun travail unique ne doit y être conservé sans récupération Git
ou export explicite. Marigold conserve le checkout autoritatif et Mutagen reste
actif tant que le pilote n'est pas accepté et qu'une migration n'est pas organisée.

Détacher avec `Ctrl+B`, puis `d`. Arrêter la session termine ses processus :
`tuios kill-session mimirelation-pilot` sur Aster, après avoir préservé le travail.
La suppression des fichiers du pilote et le retrait de l'entrée d'inventaire
restent des opérations explicites ; aucune commande de convergence ne détruit
le checkout. Ne pas utiliser `kill-server` si d'autres sessions existent.

Le service s'appuie sur la page Notion Machines déjà déclarée pour Aster ; aucun
nouvel host n'est créé et aucune mise à jour Notion n'a été effectuée ici.
