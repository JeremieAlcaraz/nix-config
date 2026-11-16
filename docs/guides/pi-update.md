# Installer ou mettre à jour Pi sur un host

Le parcours est : **déclarer → observer une machine → examiner le plan → appliquer → vérifier**. Les versions souhaitées sont communes dans Git ; l’application sélectionne aujourd’hui une machine à la fois.

## Ce que le YAML déclenche aujourd’hui

| Action | Effet |
| --- | --- |
| Ajouter `pi` dans `capabilities.yaml` | Déclare le besoin ; aucune installation automatique |
| Modifier les pins communs | Change la version souhaitée ; aucun déploiement automatique |
| `just pi plan` | Liste les pins et les cibles connues, sans connexion aux hosts |
| Observer un host avec `--observed --capability pi` | Compare son état réel au besoin, sans installer |
| Appliquer ce plan avec le nom du host | Installe ou corrige Pi uniquement sur ce host |

**Le moteur Pi est implémenté (#896), mais la propagation à toutes les machines déclarées reste à ajouter (#878).** Le module actuel cible les hosts actifs Debian/Ubuntu avec une architecture Node épinglée. NixOS/Mimosa nécessite un module Magnolia distinct ; Android/Orchid et le Mac ne sont pas pris en charge par ce parcours.

## 1. Préparer la déclaration et la version

Dans `hosts/<host>/capabilities.yaml`, demander `pi` et `remote-access`, avec `pi_account`. Extrait à intégrer en conservant les autres capacités du fichier :

```yaml
requested:
  - remote-access
  - pi
pi_account:
  user: root
  agent_dir: ~/.pi/agent
```

L’OS et le cycle de vie viennent de l’inventaire. L’accès SSH root doit déjà fonctionner : demander `remote-access` ne le configure pas. Ajouter seulement un workload dans `inventory.yaml` ne remplace pas cette déclaration.

Pour une **première installation**, garder les pins existants. Pour une **mise à jour de Pi**, modifier sa version exacte dans `ops/pi/release.json` et `ops/pi/runtime/package.json`, puis régénérer le lockfile avec npm. Node et le socle `agents` ont leurs propres pins ; le [README Pi](../../ops/pi/README.md#mise-à-jour) détaille leur préparation.

Depuis la racine d’`infra`, valider puis faire relire et versionner les changements :

```sh
just capabilities validate
just pi plan
just pi-test
```

## 2. Observer la machine choisie

Exemple avec le Pi global de Calendula :

```sh
just capabilities plan calendula --observed --capability pi > /tmp/calendula-pi-plan.json
```

Examiner `host`, `resources`, `operations`, `blocked` et `sha256`. Le plan doit viser la bonne machine et être non bloqué.

- Pi absent : installation proposée.
- Ancienne version gérée : mise à jour proposée.
- État conforme : aucune opération.
- Conflit ou état inconnu : application bloquée. Un SSH inaccessible ne prouve pas une absence.

## 3. Appliquer le plan examiné

Après revue et autorisation de cette opération sur la cible, remplacer `EMPREINTE_DU_PLAN` par le champ `sha256` du fichier :

```sh
just capabilities apply calendula --capability pi --plan-file /tmp/calendula-pi-plan.json --plan-sha256 EMPREINTE_DU_PLAN
```

Le moteur revérifie les sources et la cible sous verrou. Des faits différents rendent le plan périmé : il faut observer de nouveau. Une réécriture normale du profil par Pi (sessions, préférences) ne le rend pas périmé.

Ce chemin exige le plan et son empreinte. `just pi apply calendula` sans `--plan-file` existe encore pour compatibilité, mais n'applique pas un plan revu : ne pas l'utiliser pour ce parcours.

Il prépare la release nécessaire dans `/opt/infra/pi/releases/`, sélectionne `current`, maintient `/usr/local/bin/pi` et ajoute le socle au profil déclaré. Les autres clés du profil et la release précédente sont conservées. Une cible conforme termine à `changed: 0`, sans préparation/transfert d’artefact ni réécriture de configuration.

**Seule Calendula est concernée par cet exemple.** Pour plusieurs machines, répéter le parcours individuellement ; les autres restent dans leur état actuel.

## 4. Vérifier et distinguer Pi de l’assistant complet

```sh
just pi check calendula
just capabilities plan calendula --observed --capability pi
```

Le nouveau plan doit être non bloqué et sans opération restante. Le lanceur sélectionne la release pour les prochains démarrages ; les conversations existantes ne sont pas redémarrées et leur version chargée reste à vérifier séparément.

**Pi installé ne signifie pas assistant complet prêt à travailler.** Workspace, Git/API, sauvegardes, TUIOS, Telegram et connexions métier ont leurs intégrations propres. Le Pi du workspace Jasmine n’est pas migré implicitement.

Après une coupure ou un résultat `partial`/`unknown`, observer de nouveau et examiner l’état avant toute reprise. Staging partiel, release altérée ou lanceur étranger exigent une investigation. Les codes de refus et les reprises manuelles sont décrits dans [refus et reprise](../../ops/remote-workspace/README.md#refus-et-reprise).

Détails : [convergence observée et reprise](../../ops/remote-workspace/README.md#convergence-observée--pi-896), [matrice déclarative des hosts](../reference/agents-by-host.md).
