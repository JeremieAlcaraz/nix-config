# Runbook — Extension d'auto-connexion Proxmox Crocus

Issues : [infra#914](https://host.tailnet.example/jeremiealcaraz/infra/issues/914)
(extension), [infra#910](https://host.tailnet.example/jeremiealcaraz/infra/issues/910)
(connexion Tailscale de Proxmox). Détails techniques : [README](./README.md).

## Rôle

Ouvrir `https://host.tailnet.example/` dans Chromium et arriver
directement dans Proxmox, connecté avec son identité Tailscale, sans mot de
passe ni clic.

```text
Chromium ──▶ Proxmox (écran de login)
   │  l'extension choisit le realm « tailscale » et clique Login
   ▼
tsidp crocus-idp (Campion) ── reconnaît l'identité Tailscale, ne demande rien
   │  renvoie vers Proxmox avec un code
   ▼
Proxmox ouvre la session : you@example.com@tailscale
```

| Élément | Où | Rôle |
|---|---|---|
| Extension | Chromium de Marigold, ce dossier | Supprime le clic Login |
| tsidp `crocus-idp` | Campion (CT 162 sur Daisy), `campion-tsidp.service` | Fournisseur OIDC du tailnet |
| Client OIDC `proxmox-crocus` | tsidp ; secret dans 1Password `crocus-proxmox-tsidp-oidc-client` | Autorise Proxmox à utiliser tsidp |
| Realm `tailscale` | Cluster Proxmox (`/etc/pve/domains.cfg`) | Connexion OIDC, pas de création auto de comptes |
| Compte `you@example.com@tailscale` | Proxmox, `Administrator` sur `/` | Seul compte autorisé |
| `root@pam` | Proxmox | Secours, indépendant de tsidp |

L'extension ne fait que le clic : sans elle, tout fonctionne en choisissant
`tailscale` dans « Realm » puis Login.

## Installation (nouveau poste ou nouveau profil Chromium)

1. Avoir `~/code/infra` à jour (`git pull`).
2. `chrome://extensions` → activer « Mode développeur ».
3. « Charger l'extension non empaquetée » →
   `~/code/infra/hosts/marigold/browser/crocus-autologin`.
4. Vérifier : se déconnecter de Crocus → retour direct dans Proxmox.

Mise à jour du code : `git pull` puis bouton de rechargement de l'extension
dans `chrome://extensions`.

## Usage courant

| Je veux… | Faire |
|---|---|
| Me connecter | Ouvrir l'URL de Crocus, c'est tout. |
| Utiliser `root@pam` ou un autre compte | `https://host.tailnet.example/?manuel` |
| Rester déconnecté | `?manuel` (sinon la connexion repart aussitôt) |
| Suspendre l'extension | `chrome://extensions` → la désactiver |

## Dépannage

| Symptôme | Cause probable | Action |
|---|---|---|
| Écran de login reste affiché après 1–2 essais | tsidp arrêté ou injoignable (l'extension s'arrête après deux tentatives) | `ssh root@campion systemctl status campion-tsidp` ; relancer `systemctl start campion-tsidp`. En attendant : `?manuel` + `root@pam`. |
| « OpenID redirect failed » | Proxmox ne joint pas l'issuer | Depuis Crocus : `curl -sI https://host.tailnet.example/.well-known/openid-configuration` |
| Erreur tsidp sur `redirect_uri` | URL d'accès différente de `https://host.tailnet.example` | Utiliser exactement cette URL (le client n'accepte qu'elle). |
| « OpenID login failed » avec un autre compte Tailscale | Identité Tailscale autre que celle préautorisée | Normal : aucun compte n'est créé automatiquement. |
| Plus d'auto-connexion après mise à jour Proxmox | Noms internes de l'interface changés | Le bouton Login manuel marche toujours ; voir « Dépendances » du README. |

Reconstruction de tsidp (~10 min) : `hosts/campion/services/tsidp/README.md`,
section « État et secours ».

## Retrait

1. `chrome://extensions` → supprimer « Crocus Proxmox auto-login ».
2. Optionnel, pour retirer toute la connexion Tailscale : voir « Recette et
   retour arrière » dans `hosts/crocus/runbook.md`.
