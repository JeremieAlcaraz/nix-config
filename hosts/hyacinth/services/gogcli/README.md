# Google Workspace professionnel pour Hermes — #899

Le profil `hermes-pro` réutilise le compte `you@example.com`, le client
OAuth `default` et les grants existants de Browallia. Aucun nouveau consentement
ni compte par hôte. Les grants existants peuvent inclure Gmail et Calendar :
une consigne de lecture seule ne réduit pas les scopes du refresh token.

Déclarations : `hosts/hyacinth/capabilities.yaml`, `agents/hermes-agent.yaml` ;
installation : `ops/agent-tools/manage.py` et `release.json`.
Le wrapper pro est `/usr/local/bin/gog-pro`, également accessible sous le nom
standard `/usr/local/bin/gog` via un lien géré par la convergence. Les deux
noms utilisent le même profil professionnel. Le binaire épinglé vit dans
`/opt/infra/agent-tools/gogcli/bin/gog`. Le wrapper nettoie les variables `GOG_*`
ambiantes et impose le compte, le client, le backend `file` et le service
`gogcli-pro`. Il refuse un mot de passe absent ou sans permissions `0600`.

## Préparation et convergence

Depuis Marigold :

```sh
python3 ops/agent-tools/manage.py prepare gogcli --source ~/code/gogcli
just capabilities plan hyacinth --capability gogcli --observed > /tmp/hyacinth-gogcli-plan.json
just capabilities apply hyacinth --capability gogcli --plan-file /tmp/hyacinth-gogcli-plan.json --plan-sha256 <sha256-du-plan>
```

Le checkout gogcli doit être propre et au commit indiqué ; Go 1.26.5 compile
pour Linux amd64. Le SHA256 du binaire doit correspondre au pin. Une installation
existante sans reçu n’est jamais adoptée implicitement ; version différente,
modification des fichiers ou interruption imposent un examen. La deuxième
application d’un plan fraîchement observé conforme ne réinstalle rien. Si seul
le lien `gog` manque, le plan crée ce lien sans transmettre ou réinstaller le
binaire et sans toucher aux credentials. Un nom `gog` déjà occupé par un autre
fichier ou un autre lien bloque l’application.

## Authentification et récupération

Les références partagées existantes sont :

- `op://Personal/browallia-gogcli-keyring-password/password` ;
- document `browallia-gogcli-pro-recovery`, coffre `Personal` ;
- document `browallia-gogcli-pro-oauth-client`, coffre `Personal`.

Utiliser le compte `my.1password.eu` et le skill `one-password` dans une session
tmux persistante. Les valeurs doivent être transmises par fichiers privés ou
stdin, jamais dans Git, un argument de processus ou les sorties de commande.
`import-pro.py` adapte le contrat Browallia à Hyacinth/root. Son entrée stdin
contient `password`, `recovery` et `client` : identité pro, client OAuth et
récupération doivent correspondre. Le profil doit être vide, ou posséder un reçu
identique. Les temporaires d’import sont supprimés, les sorties d’auth masquées.
Les imports Browallia historiques ne s’exécutent pas tels quels sur Hyacinth
(contrôle hostname et refus root).

État local : `/var/lib/hermes-integrations/google-pro`, dossier `0700`, fichiers
secrets `0600`, propriétaire root comme le gateway actuel. L’installation ne
contient aucun secret et l’import est une opération distincte. Refuser le
remplacement de credentials différents ; ne jamais réautoriser ni faire tourner
les credentials partagés implicitement.

Le skill Hermes dédié est `google-pro` (Beeper a le sien, `beeper`), versionné dans
le dépôt `hermes-config` (`skills/`) et découvert par le runtime Hyacinth.

La récupération repose sur ces trois objets 1Password. Leur import dans le
profil initialement vide a réussi ; `auth list --check` confirme le compte pro
exact avec `valid: true`. Une lecture Drive bornée a aussi réussi via `gog`,
avec le même environnement et le même répertoire de travail que le gateway.
Les tests distants ne publient que succès/échec, jamais les tokens ou le contenu
Google.

## Utilisation Hermes

Utiliser `gog-pro` ou son alias `gog` pour ce profil sur Hyacinth. Une recherche
limitée à `google`, `gcloud` et `gws`, ou un test de l’ancien script Google
Workspace intégré à Hermes, ne diagnostique pas ce profil : les produits,
formats de jeton et emplacements sont distincts. Le diagnostic de ce montage
est `gog auth list --check --json`, en vérifiant le compte pro et `valid: true`.

Préférer `--readonly`,
`--json` et `--gmail-no-send` lors des lectures. `business_actions: not-requested`
reste indépendant de la disponibilité de l’exécutable. Aucun envoi ou écriture
Google n’est une recette implicite de cette intégration.
