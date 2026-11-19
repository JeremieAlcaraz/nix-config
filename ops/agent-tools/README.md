# Outils Google et Beeper pour Hermes — infra#899

Adaptateur initial ciblé sur Hyacinth Debian amd64 et son compte gateway root.
Les déclarations restent dans `hosts/hyacinth/` ; le catalogue décrit trois
capacités : `gogcli`, `beeper-cli`, puis `beeper-server` qui exige le client.
Le profil fermé est `agent_tools: {profile: hermes-pro}`.

`release.json` fixe le commit gogcli, les versions, URLs et empreintes binaires.
`manage.py prepare` impose Go 1.26.5 et prépare les exécutables Linux dans
`~/.cache/infra/agent-tools/` ; aucune compilation Nix. `target.py` observe ou
installe un seul outil sous verrou. Les commandes usuelles passent par
`just capabilities plan/apply hyacinth --capability <capacité>` avec `--observed`
puis `--plan-file` et `--plan-sha256`.

L’empreinte lie les déclarations, l’inventaire, les schémas, le catalogue et
les sources de l’adaptateur. La cible relit son état sous verrou et refuse
un plan périmé. Les empreintes des exécutables et leurs modes sont vérifiés
sur chaque observation. Les profils privés ne sont ni lus ni remplacés par
la convergence. Un deuxième passage conforme transmet seulement le code
de contrôle, sans artefact ni réinstallation.

Pour gogcli, `/usr/local/bin/gog` pointe vers le wrapper `/usr/local/bin/gog-pro`,
qui fixe le profil professionnel. Le lien est une ressource observée distincte :
si seul cet alias manque, l’application le crée sans réinstaller le binaire ou
les credentials. Un autre fichier ou une autre cible sous ce nom est refusé.

États : absent → installation ; conforme → aucune modification ; version
différente ou contenu inattendu → refus. Aucun upgrade ou adoption implicite.
Le journal technique `started`/`finished` ne contient aucun secret. Une coupure
ou un résultat `partial` impose une observation et un examen ; aucun replay
ou rollback automatique. Le compte rendu `changed: 0` d’un résultat partiel
ne signifie pas absence d’effets.

L’installation du serveur télécharge l’archive épinglée (et non la dernière
version du feed), vérifie son SHA512 avant extraction, puis déclare la cible
avec le CLI officiel. Elle prépare une unité système, initialement inactive. La connexion
au compte et la vérification du nouvel appareil sont des étapes distinctes.

Contrats opérationnels :

- [Google pro](../../hosts/hyacinth/services/gogcli/README.md) ;
- [Beeper Server](../../hosts/hyacinth/services/beeper-server/README.md).

Les contrôles de présence ne certifient pas l’authentification. Les références
`tool_connections` restent `pending` ; les permissions métier sont inchangées.
L’application ne redémarre pas le gateway Hermes.

```sh
just capabilities-test
python3 tests/inventory/test-agent-tools.py
python3 tests/inventory/test-hyacinth-integrations.py
```

Les tests locaux couvrent corruption, conflit, lien symbolique, plan périmé,
installation interrompue, dépendance serveur, deuxième application, préservation
d’état, import d’identité fictive et restauration SQLite avec WAL. Ils ne sont
pas une recette de provisioning LXC jetable. Les preuves sur Hyacinth restent
publiées séparément dans le suivi de l’issue.
