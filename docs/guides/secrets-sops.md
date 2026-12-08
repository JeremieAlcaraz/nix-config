# Gérer les secrets avec sops-nix

Guide complet pour gérer de manière sécurisée les secrets (mots de passe, tokens, clés API) avec **sops-nix**.

### 📋 Table des matières

1. [Introduction](#introduction)
2. [Quick Start - Clé partagée](#quick-start---clé-partagée)
3. [Configuration par host](#configuration-par-host)
4. [Mots de passe sécurisés](#mots-de-passe-sécurisés)
5. [Workflow quotidien](#workflow-quotidien)
6. [Troubleshooting](#troubleshooting)

---

## Introduction

### 🎯 Pourquoi sops-nix ?

**Le problème** : Comment stocker des secrets dans un repository git public ?

**Mauvaises approches** :
```nix
# ❌ Mot de passe en clair
users.users.jeremie.password = "monmotdepasse";

# ⚠️ Hash visible (mieux, mais pas parfait)
users.users.jeremie.hashedPassword = "<hashed-password-redacted>";
```

**✅ La solution : sops-nix**

Les secrets sont :
- Chiffrés avec **age** (cryptographie moderne)
- Committés dans git (sécurisés)
- Déchiffrés automatiquement au déploiement
- Accessibles uniquement par les hosts autorisés

### 🏗️ Architecture sops-nix

```
┌─────────────────────┐
│  Votre Mac/PC       │
│  ┌───────────────┐  │
│  │ Clé age       │  │ → Peut éditer les secrets
│  │ (privée)      │  │
│  └───────────────┘  │
└─────────────────────┘
         │
         ▼
┌─────────────────────┐
│  Git Repository     │
│  ┌───────────────┐  │
│  │ hosts/        │  │ → Secrets chiffrés colocalisés
│  │  mimosa/      │  │
│  │   secrets/    │  │
│  └───────────────┘  │
│  ┌───────────────┐  │
│  │ .sops.yaml    │  │ → Qui peut déchiffrer quoi
│  └───────────────┘  │
└─────────────────────┘
         │
         ▼
┌─────────────────────┐
│  VM mimosa          │
│  ┌───────────────┐  │
│  │ Clé age       │  │ → Peut déchiffrer mimosa.yaml
│  │ (privée)      │  │
│  └───────────────┘  │
│  ┌───────────────┐  │
│  │ /run/secrets/ │  │ → Secrets déchiffrés
│  └───────────────┘  │
└─────────────────────┘
```

### 📁 Emplacements canoniques

Les secrets suivent leur propriétaire déclaratif :

```text
hosts/<host>/secrets/<host>.yaml
hosts/<host>/secrets/<host>.yaml.example
hosts/<host>/services/<workload>/secrets/<workload>.yaml
hosts/<host>/services/<workload>/secrets/<workload>.yaml.example
```

`secrets/common.yaml` est réservé aux valeurs réellement partagées entre plusieurs hosts. Les exports OAuth bruts et autres entrées locales ignorées vivent sous `hosts/<host>/secrets/local/`.

Le credential `cloudflare/jeremiealcaraz_dns_api_token` est partagé par Camellia et Mimosa pour les opérations DNS de la zone `jeremiealcaraz.com`. Camellia l'utilise pour le challenge Caddy et la réconciliation de `admin.jeremiealcaraz.com`; Mimosa le charge comme credential file pour le DNS-01 ACME et le DNS privé Surrealist. Il ne doit jamais être recopié dans un manifest host-local. Sa rotation se fait une seule fois dans `secrets/common.yaml`, puis chaque consommateur doit être validé sans imprimer la valeur déchiffrée.

Les scaffolds créent uniquement les fichiers `.example`. Le manifest réel doit être créé explicitement avec `sops`; ne jamais copier un placeholder en clair puis le committer.

#### Contrat des providers d'inventaire

- `provider: sops` : `manifest` pointe vers un `.yaml`/`.yml` chiffré contenant les metadata SOPS. `repo://secrets/common.yaml` est le seul manifest partagé hors du propriétaire.
- `provider: runtime-env` : `manifest` pointe vers un `.yaml.example` machine-readable décrivant les clés attendues, tandis que `documentation` pointe vers le README opérationnel. Le vrai `.env` reste hors Git et sur le host.
- `provider: one-password` : même séparation déclaration `.yaml.example` / documentation `.md`; aucune valeur 1Password n'est stockée dans Git.
- `provider: none` : aucun `manifest` ni `documentation`.

Un manifest workload-local doit rester exactement sous le `source` d'un workload déclaré dans le même inventaire. Un dossier `services/<nom>/secrets/` simplement existant ne suffit pas.

La migration one-shot de #602 est terminée et `migrate-host-secrets.py` est retiré. Les nouveaux secrets doivent être créés directement à leur emplacement canonique. Vérifier le contrat avec :

```bash
just secret-guardrails-check
just secret-layout-test
```

Ces commandes ne déchiffrent jamais vers stdout et ne déploient, ne tournent ni ne modifient aucune valeur.

### Écriture atomique des manifests

`scripts/manage-secrets.sh` ne copie jamais le plaintext vers le chemin final. Il génère les valeurs dans un fichier temporaire mode `0600`, puis délègue à `scripts/secrets/write-sops-manifest.py` :

1. création d'un staging mode `0700` sur le même filesystem que la cible ;
2. chiffrement SOPS vers un candidat mode `0600`, avec `--filename-override` pour appliquer la règle du chemin final ;
3. validation des metadata puis `sops decrypt <candidat> >/dev/null` ;
4. remplacement atomique avec `os.replace()` seulement après validation ;
5. suppression systématique du staging.

Une erreur de clé, de configuration, de validation ou une interruption laisse l'ancien manifest byte-identique. Pour tester le contrat sans vraie valeur :

```bash
just secret-atomic-write-test
```

### 📦 Deux approches

| Approche | Avantages | Inconvénients | Cas d'usage |
|----------|-----------|---------------|-------------|
| **Clé partagée** | ✅ Simple<br>✅ Une seule clé<br>✅ Édition depuis Mac | ⚠️ Moins sécurisé | Homelab, dev/test |
| **Clé par host** | ✅ Sécurité maximale<br>✅ Isolation par VM | ⚠️ Plus complexe<br>⚠️ Édition depuis chaque VM | Production |

### 🔍 Audit de la norme secrets

`just audit-secrets` vérifie en lecture seule les repos de `~/c` et les hosts d'infra, sans jamais afficher une valeur ni appeler `op` :

- aucun `.env*` suivi par Git (hors `*.tpl`, `*.example`) ; un `.env` versionné qui affecte une valeur littérale à une clé sensible (`*_PASSWORD`, `*_TOKEN`…) échoue toujours ;
- chaque `.env` local a son `.env.tpl`, chaque repo à template a une recette `env` et un `.gitignore` conforme (`.env*`, `!*.env.tpl`) ;
- les templates ne référencent que `op://agents/…` ;
- chaque host : les manifests déclarés dans `spec.secrets` existent (sops chiffré), et tout `.env.tpl` suivi sous `hosts/<host>/` est déclaré en `one-password`.

Une ligne ✅ / ⚠️ par repo ou host, code retour non nul en cas d'écart. Les écarts connus sont listés dans `scripts/secrets/audit-secrets-exceptions.txt` (retirer la ligne une fois corrigé). Options : `--quiet`, `--no-hosts`. Tests : `just audit-secrets-test`.

---

## Quick Start - Clé partagée

**Configuration utilisée** : Une clé age partagée pour toutes les VMs.

**Parfait pour** : Homelab personnel, environnement de dev/test.

### 📋 Prérequis

Installation des outils :

```bash
# Sur Mac
brew install sops age

# Sur NixOS
nix-shell -p sops age
```

### 🔑 Étape 1 : Générer la clé age partagée

**Une seule fois** sur votre Mac :

```bash
# Créer le dossier
mkdir -p ~/.config/sops/age

# Générer la clé partagée
age-keygen -o ~/.config/sops/age/key.txt

# Afficher la clé publique
grep "public key:" ~/.config/sops/age/key.txt
# Sortie : age1xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
```

**⚠️ IMPORTANT** : Sauvegardez cette clé privée dans un endroit sûr (1Password, Bitwarden, etc.) !

### 📝 Étape 2 : Configurer .sops.yaml

Le fichier `.sops.yaml` définit qui peut déchiffrer quoi.

```yaml
# .sops.yaml
creation_rules:
  - path_regex: hosts/mimosa/secrets/mimosa\.yaml$
    key_groups:
      - age:
          - &shared age1xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx  # Votre clé publique

  - path_regex: hosts/magnolia/secrets/magnolia\.yaml$
    key_groups:
      - age:
          - &shared age1xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx  # Même clé

```

Remplacez `age1xxx...` par votre vraie clé publique.

### 🔒 Étape 3 : Créer et chiffrer les secrets

#### Pour mimosa

```bash
# 1. Copier le template
cp hosts/mimosa/secrets/mimosa.yaml.example hosts/mimosa/secrets/mimosa.yaml

# 2. Configurer sops pour utiliser votre clé
export SOPS_AGE_KEY_FILE=~/.config/sops/age/key.txt

# 3. Éditer et chiffrer avec sops
sops hosts/mimosa/secrets/mimosa.yaml
```

Un éditeur s'ouvre (nano ou vim). Le fichier contient :

```yaml
jeremie-password-hash: $6$rounds=656000$... # Hash par défaut (mot de passe: "nixos")
```

**Pour changer le mot de passe** :

```bash
# Générer un nouveau hash
python3 -c "import crypt; print(crypt.crypt('VotreMotDePasse', crypt.mksalt(crypt.METHOD_SHA512)))"

# Copier le hash et le remplacer dans l'éditeur sops
# Sauvegarder et quitter (Ctrl+X, Y, Enter dans nano)
```

#### Vérifier le chiffrement

```bash
# Le fichier doit contenir "sops:" et "mac:"
cat hosts/mimosa/secrets/mimosa.yaml | grep "sops:"

# Vous devez voir du contenu chiffré
# Si c'est le cas : ✅ succès !
```

#### Committer les secrets chiffrés

```bash
# Ajouter explicitement (car .gitignore bloque les .yaml par sécurité)
git add -f hosts/mimosa/secrets/mimosa.yaml

# Vérifier qu'il est bien chiffré avant de committer !
cat hosts/mimosa/secrets/mimosa.yaml | grep "sops:"

# Committer
git commit -m "🔒 Add encrypted secrets for mimosa"
git push
```

### 📤 Étape 4 : Copier la clé privée sur les VMs

**IMPORTANT** : Cette étape doit être faite AVANT le premier build de chaque VM.

#### Option A : Via ISO Live (avant installation)

```bash
# Sur votre Mac, pendant l'installation de la VM
ssh nixos@<ip-de-la-vm>
sudo mkdir -p /mnt/var/lib/sops-nix
sudo chmod 755 /mnt/var/lib/sops-nix

# Depuis votre Mac
cat ~/.config/sops/age/key.txt | ssh nixos@<ip-de-la-vm> "sudo tee /mnt/var/lib/sops-nix/key.txt"
ssh nixos@<ip-de-la-vm> "sudo chmod 600 /mnt/var/lib/sops-nix/key.txt"
```

Puis continuez avec l'installation normale.

#### Option B : Après installation

Si la VM est déjà installée :

```bash
# Pour mimosa
cat ~/.config/sops/age/key.txt | ssh root@mimosa "mkdir -p /var/lib/sops-nix && cat > /var/lib/sops-nix/key.txt"
ssh root@mimosa "chmod 600 /var/lib/sops-nix/key.txt"

# Pour magnolia
cat ~/.config/sops/age/key.txt | ssh root@magnolia "mkdir -p /var/lib/sops-nix && cat > /var/lib/sops-nix/key.txt"
ssh root@magnolia "chmod 600 /var/lib/sops-nix/key.txt"
```

### 🚀 Étape 5 : Déployer

```bash
# Sur la VM
cd /etc/nixos
git pull
sudo nixos-rebuild switch --flake .#mimosa
```

Les secrets sont automatiquement déchiffrés et disponibles dans `/run/secrets/`.

### 💡 Alias pratiques

Ajoutez dans votre `~/.zshrc` ou `~/.bashrc` sur votre Mac :

```bash
# sops avec la bonne clé
alias sops-edit='SOPS_AGE_KEY_FILE=~/.config/sops/age/key.txt sops'

# Éditer les secrets rapidement
alias sops-mimosa='sops-edit ~/path/to/infra/hosts/mimosa/secrets/mimosa.yaml'
alias sops-magnolia='sops-edit ~/path/to/infra/hosts/magnolia/secrets/magnolia.yaml'
```

Utilisation :
```bash
sops-mimosa  # Édite directement mimosa.yaml
```

---

## Configuration par host

**Configuration utilisée** : Chaque VM a sa propre clé age.

**Parfait pour** : Production, sécurité maximale.

### 🏗️ Architecture

```
VM mimosa     → Clé age mimosa     → Déchiffre mimosa.yaml uniquement
VM magnolia   → Clé age magnolia   → Déchiffre magnolia.yaml uniquement
```

### 🔑 Étape 1 : Déployer l'hôte une première fois

Avant de configurer les secrets, déployez l'hôte pour générer ses clés SSH :

```bash
sudo nixos-rebuild switch --flake .#mimosa
```

À ce stade, le déploiement peut échouer car le fichier de secrets n'existe pas encore. C'est normal.

### 🔐 Étape 2 : Récupérer la clé publique age de l'hôte

Depuis l'hôte mimosa, récupérez la clé publique age :

```bash
# Option 1: Via SSH depuis votre machine locale
ssh root@mimosa "cat /var/lib/sops-nix/key.pub"

# Option 2: Convertir la clé SSH de l'hôte
ssh root@mimosa "cat /etc/ssh/ssh_host_ed25519_key.pub" | ssh-to-age

# Option 3: Directement sur l'hôte
ssh root@mimosa
cat /var/lib/sops-nix/key.pub
```

La clé ressemble à : `age1xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx`

### 📝 Étape 3 : Mettre à jour .sops.yaml

Éditez `.sops.yaml` et remplacez les clés placeholder par les vraies clés publiques :

```yaml
# .sops.yaml
creation_rules:
  - path_regex: hosts/mimosa/secrets/mimosa\.yaml$
    key_groups:
      - age:
          - &mimosa age1xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx  # Clé réelle de mimosa
          - &admin age1yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy  # Votre clé perso (optionnel)

  - path_regex: hosts/magnolia/secrets/magnolia\.yaml$
    key_groups:
      - age:
          - &magnolia age1zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz  # Clé réelle de magnolia
          - &admin age1yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy  # Votre clé perso (optionnel)
```

**Optionnel mais recommandé** : Ajoutez votre propre clé age pour pouvoir éditer les secrets depuis votre Mac :

```bash
# Générer votre clé personnelle
age-keygen -o ~/.config/sops/age/key.txt

# Afficher la clé publique
grep "public key:" ~/.config/sops/age/key.txt
```

### 🔒 Étape 4 : Créer et chiffrer les secrets

```bash
# 1. Copier le template
cp hosts/mimosa/secrets/mimosa.yaml.example hosts/mimosa/secrets/mimosa.yaml

# 2. Éditer avec sops (chiffre automatiquement)
sops hosts/mimosa/secrets/mimosa.yaml
```

Dans l'éditeur sops, ajoutez vos secrets :

```yaml
jeremie-password-hash: $6$...
cloudflare-tunnel-token: eyJhIjoiXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX...
```

Sauvegardez et quittez (`:wq` dans vim).

### ✅ Étape 5 : Vérifier et committer

```bash
# Vérifier que le fichier est chiffré
cat hosts/mimosa/secrets/mimosa.yaml
# Devrait contenir "sops:" et des données chiffrées

# Vérifier qu'on peut le déchiffrer
sops -d hosts/mimosa/secrets/mimosa.yaml

# Committer le fichier chiffré
git add -f hosts/mimosa/secrets/mimosa.yaml
git commit -m "🔒 Add encrypted secrets for mimosa"
git push
```

### 🚀 Étape 6 : Déployer

```bash
# Sur la VM directement
sudo nixos-rebuild switch --flake .#mimosa

# Ou via déploiement distant
sudo nixos-rebuild switch --flake .#mimosa --target-host root@mimosa
```

sops-nix déchiffrera automatiquement les secrets au démarrage.

### 🔄 Rotation des clés

Si vous devez changer la clé d'un hôte (par exemple après une réinstallation) :

1. Récupérez la nouvelle clé publique age
2. Mettez à jour `.sops.yaml`
3. Re-chiffrez les secrets :

```bash
sops updatekeys hosts/mimosa/secrets/mimosa.yaml
```

---

## Mots de passe sécurisés

Guide pour gérer les mots de passe des utilisateurs avec **sops-nix** et `hashedPasswordFile`.

### 🎯 Comparaison des approches

#### ❌ `initialPassword` ou `password`

```nix
users.users.jeremie = {
  initialPassword = "nixos";  # ❌ Mot de passe EN CLAIR dans le repo public !
};
```

**Problèmes** :
- Mot de passe visible par tout le monde sur GitHub
- Risque de sécurité majeur si oublié de le changer
- Pas professionnel pour un environnement de production

#### ⚠️ `hashedPassword`

```nix
users.users.jeremie = {
  hashedPassword = "<hashed-password-redacted>";  # ⚠️ Hash visible dans le repo
};
```

**Avantages** :
- Impossible de retrouver le mot de passe depuis le hash
- Acceptable pour du développement/test

**Inconvénient** :
- Le hash est quand même visible dans le repo public
- Si quelqu'un a accès au hash ET à la VM, il peut tenter du brute-force

#### ✅ `hashedPasswordFile` + sops-nix

```nix
sops.secrets.jeremie-password-hash = {
  neededForUsers = true;
};

users.users.jeremie = {
  hashedPasswordFile = config.sops.secrets.jeremie-password-hash.path;
};
```

**Avantages** :
- ✅ Hash chiffré dans le repo (personne ne peut le voir)
- ✅ Seul l'hôte peut déchiffrer le secret
- ✅ Sécurité maximale pour la production
- ✅ Compatible avec sops-nix

### 🚀 Configuration

#### Configuration NixOS

```nix
# Dans hosts/mimosa/configuration.nix

{ config, pkgs, ... }:

{
  # Importer sops-nix
  imports = [
    <sops-nix/modules/sops>
  ];

  # Configuration sops
  sops = {
    defaultSopsFile = ../../hosts/mimosa/secrets/mimosa.yaml;
    age = {
      keyFile = "/var/lib/sops-nix/key.txt";
    };
    secrets = {
      jeremie-password-hash = {
        neededForUsers = true;  # IMPORTANT : Déchiffrer avant la création des users
      };
    };
  };

  # Utilisateur avec mot de passe sécurisé
  users.users.jeremie = {
    isNormalUser = true;
    createHome = true;
    home = "/home/jeremie";
    extraGroups = [ "wheel" ];
    hashedPasswordFile = config.sops.secrets.jeremie-password-hash.path;  # Utilise le secret
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKmKLrSci3dXG3uHdfhGXCgOXj/ZP2wwQGi36mkbH/YM jeremie@mac"
    ];
  };

  # Sudo sans mot de passe (sécurisé car SSH par clé uniquement)
  security.sudo.enable = true;
  security.sudo.wheelNeedsPassword = false;
}
```

#### Créer le fichier de secrets

```bash
# 1. Générer un hash de mot de passe sécurisé
python3 -c "import crypt; print(crypt.crypt('VotreMotDePasseSecurise', crypt.mksalt(crypt.METHOD_SHA512)))"

# 2. Créer le fichier secrets
cp hosts/mimosa/secrets/mimosa.yaml.example hosts/mimosa/secrets/mimosa.yaml

# 3. Éditer avec sops
export SOPS_AGE_KEY_FILE=~/.config/sops/age/key.txt
sops hosts/mimosa/secrets/mimosa.yaml
```

Dans l'éditeur, ajoutez :

```yaml
jeremie-password-hash: $6$rounds=656000$... # Le hash généré
```

Sauvegardez et quittez.

#### Committer et déployer

```bash
# Vérifier le chiffrement
cat hosts/mimosa/secrets/mimosa.yaml | grep "sops:"

# Committer
git add -f hosts/mimosa/secrets/mimosa.yaml
git commit -m "🔒 Add encrypted password hash for jeremie"
git push

# Déployer sur la VM
ssh root@mimosa "cd /etc/nixos && git pull && nixos-rebuild switch --flake .#mimosa"
```

### 🔑 Changer un mot de passe

```bash
# 1. Générer un nouveau hash
python3 -c "import crypt; print(crypt.crypt('NouveauMotDePasse', crypt.mksalt(crypt.METHOD_SHA512)))"

# 2. Éditer le secret
export SOPS_AGE_KEY_FILE=~/.config/sops/age/key.txt
sops hosts/mimosa/secrets/mimosa.yaml
# Remplacer la valeur de jeremie-password-hash

# 3. Committer et redéployer
git add hosts/mimosa/secrets/mimosa.yaml
git commit -m "🔒 Update password hash for jeremie"
git push

ssh root@mimosa "cd /etc/nixos && git pull && nixos-rebuild switch --flake .#mimosa"
```

### 🔄 Bootstrap avec mot de passe temporaire

Pour le **premier déploiement**, les secrets ne sont pas encore disponibles. Options :

#### Option A : initialPassword temporaire

Modifier temporairement pour le premier boot :

```nix
users.users.jeremie = {
  isNormalUser = true;
  createHome = true;
  home = "/home/jeremie";
  extraGroups = [ "wheel" ];
  # Temporaire pour le premier boot
  initialPassword = "nixos";
  # Commentez temporairement :
  # hashedPasswordFile = config.sops.secrets.jeremie-password-hash.path;
};

# Commentez aussi temporairement la section sops
# sops = { ... };
```

Après le premier boot :
1. Copier la clé age sur la VM (voir Quick Start)
2. Activer la configuration sops
3. Redéployer

#### Option B : hashedPassword temporaire

```bash
# Générer un hash
python3 -c "import crypt; print(crypt.crypt('nixos', crypt.mksalt(crypt.METHOD_SHA512)))"
```

Puis :

```nix
users.users.jeremie = {
  hashedPassword = "$6$...";  # Hash temporaire
  # Commentez :
  # hashedPasswordFile = config.sops.secrets.jeremie-password-hash.path;
};
```

---

## Workflow quotidien

### Ajouter un nouveau secret

```bash
# 1. Éditer le fichier chiffré
export SOPS_AGE_KEY_FILE=~/.config/sops/age/key.txt
sops hosts/mimosa/secrets/mimosa.yaml

# 2. Ajouter le secret (ex: api-key: ma-clé-secrète)
# Sauvegarder et quitter

# 3. Déclarer dans configuration.nix
sops.secrets.api-key = {
  owner = "mon-service";
  group = "mon-service";
  mode = "0400";
};

# 4. Utiliser dans la configuration
services.mon-service = {
  apiKeyFile = config.sops.secrets.api-key.path;
};

# 5. Commit et déployer
git add hosts/mimosa/secrets/mimosa.yaml hosts/mimosa/configuration.nix
git commit -m "🔒 Add API key for mon-service"
git push

ssh root@mimosa "cd /etc/nixos && git pull && nixos-rebuild switch --flake .#mimosa"
```

### Éditer un secret existant

```bash
# 1. Éditer
export SOPS_AGE_KEY_FILE=~/.config/sops/age/key.txt
sops hosts/mimosa/secrets/mimosa.yaml

# 2. Modifier et sauvegarder

# 3. Commit et déployer
git add hosts/mimosa/secrets/mimosa.yaml
git commit -m "🔒 Update secrets"
git push

ssh root@mimosa "cd /etc/nixos && git pull && nixos-rebuild switch --flake .#mimosa"
```

### Ajouter un nouvel hôte

```bash
# 1. Créer le dossier et le template
mkdir -p hosts/nouveau-host/secrets
cp hosts/mimosa/secrets/mimosa.yaml.example hosts/nouveau-host/secrets/nouveau-host.yaml

# 2. Récupérer la clé publique du nouvel hôte
ssh root@nouveau-host "cat /var/lib/sops-nix/key.pub"

# 3. Vérifier que la règle générique hosts/<host>/secrets/*.yaml de .sops.yaml
# couvre le fichier. Ajouter un destinataire seulement si ce host utilise une clé dédiée.

# 4. Éditer et chiffrer les secrets
sops hosts/nouveau-host/secrets/nouveau-host.yaml

# 5. Commit
git add -f hosts/nouveau-host/secrets/nouveau-host.yaml .sops.yaml
git commit -m "🔒 Add secrets for nouveau-host"
git push
```

---

## Récupération break-glass de la clé age

La capacité à déchiffrer depuis Marigold ne suffit pas à prouver une reprise après perte complète de Marigold. La copie indépendante dans 1Password est la source de récupération faisant autorité.

### Inventaire des emplacements

| Emplacement | Rôle | Référence non sensible | État au 2026-07-19 |
|---|---|---|---|
| 1Password | Copie de récupération faisant autorité | compte `my.1password.eu`, coffre `Personal`, note `sops-age-key`, champ `notesPlain` | vérifiée par récupération isolée |
| Proton Pass | Copie secondaire | entrée dédiée à la clé SOPS age | présence et récupération confirmées manuellement par le propriétaire le 2026-07-19 |
| Marigold | Clé de travail quotidienne | `~/.config/sops/age/key.txt` | fonctionnelle, mais pas indépendante de Marigold |
| Hôtes NixOS | Copie opérationnelle par hôte | `/var/lib/sops-nix/key.txt` | utile au runtime, pas considérée comme sauvegarde indépendante |
| Google Drive | Copie cloud chiffrée supplémentaire | dossier `backup` : `infrastructure-recovery.kdbx` et enveloppe `secret.txt.age` | workflow KeePassXC testé manuellement par le propriétaire le 2026-07-19 ; ne constitue pas une copie hors ligne |

Ne jamais inscrire la clé privée, un extrait de la clé, un identifiant de session 1Password ou une valeur de secret dans ce tableau.

### Validation non destructive depuis 1Password

La procédure suivante utilise un `HOME` vierge, vérifie que la clé publique correspond à `.sops.yaml`, puis déchiffre les 14 fichiers vers `/dev/null`. Elle ne modifie aucun secret ni aucun hôte.

```bash
set +x
umask 077
RECOVERY_DIR="$(mktemp -d)"
RECOVERY_KEY="$RECOVERY_DIR/key.txt"
trap 'rm -rf "$RECOVERY_DIR"' EXIT

op item get sops-age-key \
  --account my.1password.eu \
  --vault Personal \
  --format json |
  jq -r '.fields[] | select(.label == "notesPlain") | .value' > "$RECOVERY_KEY"

chmod 600 "$RECOVERY_KEY"
./scripts/validate-sops-recovery.sh --key-file "$RECOVERY_KEY"
```

Sortie attendue :

```text
PASS: recipient matched; clean environment rejected ambient access; decrypted 14/14 files
```

Le `trap` supprime le répertoire et la clé temporaires à la sortie. Vérifier ensuite si nécessaire :

```bash
test ! -e "$RECOVERY_DIR"
```

### Vérification de la copie Proton Pass

Cette vérification a été effectuée manuellement par le propriétaire le 2026-07-19 et reste manuelle tant qu'aucune intégration CLI ciblée et auditée n'est disponible :

1. confirmer la présence d'une entrée dédiée à la clé SOPS age ;
2. copier sa valeur dans un fichier temporaire créé avec `umask 077` ;
3. lancer `scripts/validate-sops-recovery.sh --key-file <fichier-temporaire>` ;
4. supprimer immédiatement le fichier temporaire ;
5. vider le presse-papiers si celui-ci a été utilisé ;
6. mettre à jour la date de vérification dans le tableau, sans ajouter de valeur sensible.

Si une validation future échoue, ne pas remplacer immédiatement la copie Proton Pass : comparer uniquement les clés publiques dérivées et confirmer quelle source est autoritaire avant toute rotation.

### Récupération depuis la copie KeePassXC Google Drive

La copie Google Drive contient une base KeePassXC chiffrée et une enveloppe age distincte contenant son mot de passe. Les détails sensibles et l'indice de récupération sont consignés dans l'issue privée #597, pas dupliqués dans ce document.

```bash
set +x
umask 077
age -d -o secret.txt secret.txt.age
chmod 600 secret.txt
```

Utiliser ensuite `secret.txt` pour ouvrir `infrastructure-recovery.kdbx`, récupérer temporairement la clé SOPS, puis exécuter le validateur 14/14. Après utilisation :

```bash
rm -f secret.txt
```

Cette copie protège les données au repos, mais les deux fichiers restent colocalisés chez le même fournisseur cloud. La fermeture de #597 acte l'acceptation de ce risque résiduel par le propriétaire ; aucune copie physique hors ligne n'a été déclarée.

---

## Troubleshooting

### Erreur : "no keys could decrypt the data key"

**Cause** : La clé privée n'est pas sur la VM ou est incorrecte.

**Solution** :

```bash
# Vérifier que la clé existe sur la VM
ssh root@mimosa "ls -la /var/lib/sops-nix/key.txt"

# Si elle n'existe pas, copier depuis votre Mac (clé partagée)
cat ~/.config/sops/age/key.txt | ssh root@mimosa "mkdir -p /var/lib/sops-nix && cat > /var/lib/sops-nix/key.txt"
ssh root@mimosa "chmod 600 /var/lib/sops-nix/key.txt"

# Redéployer
ssh root@mimosa "nixos-rebuild switch --flake /etc/nixos#mimosa"
```

### Erreur : "file 'hosts/mimosa/secrets/mimosa.yaml' not found"

**Cause** : Le fichier de secrets n'a pas été créé ou committé.

**Solution** :

```bash
# Sur votre Mac
cd /path/to/infra
cp hosts/mimosa/secrets/mimosa.yaml.example hosts/mimosa/secrets/mimosa.yaml
export SOPS_AGE_KEY_FILE=~/.config/sops/age/key.txt
sops hosts/mimosa/secrets/mimosa.yaml
# Sauvegarder et quitter

git add -f hosts/mimosa/secrets/mimosa.yaml
git commit -m "🔒 Add encrypted secrets"
git push
```

### Le secret n'est pas disponible dans /run/secrets/

**Vérifier** :

```bash
# Sur l'hôte, vérifier les secrets déchiffrés
ls -la /run/secrets/

# Vérifier les logs systemd
journalctl -u sops-nix-mimosa.service

# Vérifier la clé age
cat /var/lib/sops-nix/key.pub
```

**Causes fréquentes** :
1. La clé publique dans `.sops.yaml` ne correspond pas à celle de l'hôte
2. Le fichier n'est pas chiffré avec cette clé
3. La clé privée n'existe pas : `/var/lib/sops-nix/key.txt`

**Solution** : Re-chiffrer avec les bonnes clés

```bash
sops updatekeys hosts/mimosa/secrets/mimosa.yaml
```

### Je ne peux plus me connecter après le redéploiement

**Cause** : Le hash de mot de passe est incorrect ou le secret n'est pas déchiffré.

**Solution** :

1. Connectez-vous via la console Proxmox (pas SSH)
2. Réinitialisez le mot de passe manuellement :

```bash
passwd jeremie
```

3. Vérifiez la configuration sops :

```bash
# Le secret est-il déchiffré ?
ls -la /run/secrets/jeremie-password-hash

# Le fichier est-il lisible ?
cat /run/secrets/jeremie-password-hash

# Les logs sops
journalctl -u sops-nix
```

4. Corrigez et redéployez

### sops ne trouve pas ma clé pour éditer

**Cause** : Variable d'environnement `SOPS_AGE_KEY_FILE` non définie.

**Solution** :

```bash
# Définir la variable
export SOPS_AGE_KEY_FILE=~/.config/sops/age/key.txt

# Ou ajouter dans ~/.zshrc / ~/.bashrc
echo 'export SOPS_AGE_KEY_FILE=~/.config/sops/age/key.txt' >> ~/.zshrc

# Réessayer
sops hosts/mimosa/secrets/mimosa.yaml
```

### Erreur de déchiffrement avec plusieurs clés

**Cause** : Le secret a été chiffré avec d'anciennes clés qui ne sont plus valides.

**Solution** : Re-chiffrer avec les clés actuelles

```bash
# Mettre à jour .sops.yaml avec les bonnes clés publiques
vim .sops.yaml

# Re-chiffrer tous les secrets
sops updatekeys hosts/mimosa/secrets/mimosa.yaml
sops updatekeys hosts/magnolia/secrets/magnolia.yaml

# Commit
git add hosts/mimosa/secrets/mimosa.yaml hosts/magnolia/secrets/magnolia.yaml
git commit -m "🔒 Re-encrypt secrets with updated keys"
git push
```

### Vérifier qu'un fichier est bien chiffré

```bash
# Doit contenir "sops:" et "mac:"
cat hosts/mimosa/secrets/mimosa.yaml | grep "sops:"

# Si vous voyez du texte en clair, le fichier n'est PAS chiffré !
# Ne JAMAIS committer un fichier non chiffré !
```

---

### 🔒 Sécurité

#### Bonnes pratiques

✅ **À FAIRE** :
- Utiliser sops-nix pour tous les secrets en production
- Sauvegarder vos clés privées age dans un endroit sûr (password manager)
- Vérifier que les fichiers sont chiffrés avant de committer
- Utiliser `.gitignore` pour bloquer les `.yaml` non chiffrés
- Changer régulièrement les mots de passe

❌ **À NE JAMAIS FAIRE** :
- Committer des secrets en clair dans git
- Partager les clés privées age
- Oublier `neededForUsers = true;` pour les mots de passe
- Utiliser `initialPassword` en production
- Exposer les secrets dans les logs

#### Hiérarchie de sécurité

| Approche | Sécurité | Production |
|----------|----------|------------|
| `initialPassword` | ⚠️ Très faible | ❌ Jamais |
| `password` | ⚠️ Très faible | ❌ Jamais |
| `hashedPassword` | ✅ Bon | ⚠️ Dev/test uniquement |
| `hashedPasswordFile` + sops | 🔒 Excellent | ✅ **Recommandé** |

---

### 📚 Ressources

- [Documentation sops-nix](https://github.com/Mic92/sops-nix)
- [Documentation sops](https://github.com/getsops/sops)
- [Documentation age](https://github.com/FiloSottile/age)
- [NixOS Manual - User Management](https://nixos.org/manual/nixos/stable/index.html#sec-user-management)

---

### 💬 Support

En cas de problème :
1. Consulter la section Troubleshooting ci-dessus
2. Vérifier les logs : `journalctl -u sops-nix`
3. Vérifier que les clés sont bien présentes et valides
4. Créer une issue dans le repository
