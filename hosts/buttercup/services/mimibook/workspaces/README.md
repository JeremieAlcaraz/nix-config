# Workspaces Git isolés de Mimibook

Ce service fournit la frontière Git durable de l’epic Mimibook #193 et de l’issue infra #764. Il reste entièrement séparé du miroir applicatif Mutagen.

## Topologie

```text
/srv/mimibook/repo                         miroir runtime, sans .git
/srv/mimibook/git/mimibook.git             dépôt bare contrôlé
/srv/mimibook/workspaces/<proposal-id>     un worktree par proposition
/var/lib/mimibook-workspaces              métadonnées du contrôleur
/run/mimibook-workspaces/controller.sock   protocole JSON local
```

Le service tourne sous `mimibook-git`. Le socket est borné au groupe `mimibook-workspaces`. Le token Gitea éventuel reste dans `/etc/mimibook/workspace-gitea.env`, root-owned `0600`, hors Git, hors Mutagen et hors worktrees.

## Contrat de sécurité

- le worktree et la branche sont dérivés d’un identifiant `prp_*` validé ;
- seule la branche `copilot/review-<ulid>` correspondante est admise ;
- seuls `books/<book-id>/manuscript/chapters/*.md` et `books/<book-id>/publication/reader.typ` peuvent être modifiés ;
- les ajouts non suivis, suppressions, symlinks, traversals et fichiers hors scope sont refusés ;
- le nombre de fichiers, le diff, l’espace disque, les requêtes et la durée Git sont bornés ;
- la publication compare l’empreinte du contenu et du diff revus avant de committer ;
- `main` n’est jamais une destination de publication ;
- le nettoyage exige un état terminal et conserve ses métadonnées ;
- aucun message d’erreur retourné ne contient de credential ou de chemin d’hôte.

Le contrôleur fournit une défense locale. La permission Gitea du bot doit également interdire `main` côté serveur avant toute certification live.

## Protocole

Chaque connexion au socket transporte une seule ligne JSON et reçoit une seule ligne JSON. Les opérations sont :

- `health` : vérifie le dépôt bare et son remote ;
- `refresh` : récupère `main` et les branches `copilot/*` depuis Gitea ;
- `prepare` : crée idempotemment le worktree d’une proposition depuis un commit exact ;
- `inspect` : retourne fichiers, diff et empreintes bornés ;
- `publish` : committe et pousse la révision exacte déjà approuvée par le produit ;
- `discard` : retire un worktree uniquement avec un état terminal explicite.

Le produit reste l’autorité de l’approbation humaine. Le contrôleur ne transforme jamais un message de conversation en approbation.

## Déploiement en plusieurs approbations

### 1. Déclarations repository-first

```bash
python3 hosts/buttercup/services/mimibook/workspaces/controller.test.py
just mimibook-workspace-test
just mimibook-workspace-plan
```

Ces commandes ne contactent pas Buttercup.

### 2. Installation du contrôleur

Après commit et push infra explicites :

```bash
just mimibook-workspace-apply buttercup
```

La recette exige un checkout Mimibook propre et aligné avec `origin/main`, génère un bundle de bootstrap local, puis installe le contrôleur. Elle n’installe aucun credential et laisse le chat désactivé.

### 3. Credential Gitea

Après création séparément approuvée d’un bot limité à `copilot/*` :

```bash
just mimibook-workspace-credential buttercup
```

La recette lit `mimibook_workspaces.gitea_username` et `mimibook_workspaces.gitea_token` dans le fichier SOPS de Buttercup. Les valeurs ne sont ni affichées ni passées en arguments de processus.

### 4. Certification live

Le check doit prouver le socket, les permissions, le dépôt, l’absence de chat et l’absence de modification du miroir. Après approbation explicite de la mutation Git distante :

```bash
just mimibook-workspace-canary buttercup
```

Le canary crée un worktree jetable, publie son commit revu vers une branche dérivée `copilot/review-*`, vérifie que le même commit est refusé sur `main`, puis supprime la branche distante et le worktree. Il n’utilise jamais de force-push et s’arrête sans masquer l’état si `main` change de façon inattendue.

## Rollback

Désactiver `mimibook-workspace-controller.service` suffit à rendre toute création/publication distante impossible. Le runtime historique continue depuis `/srv/mimibook/repo`. Ne supprimer ni `/var/lib/mimibook` ni les worktrees tant que l’état produit ne les déclare pas terminaux.
