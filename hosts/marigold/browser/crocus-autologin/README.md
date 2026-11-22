# Crocus Proxmox auto-login (Chromium)

Petite extension Chromium (Manifest V3) qui supprime le clic « Login » sur
l'interface Proxmox de Crocus : quand l'écran de connexion apparaît, elle
choisit le realm `tailscale` et lance la connexion OIDC. tsidp (`crocus-idp`)
reconnaît l'identité Tailscale et Proxmox ouvre la session sans mot de passe.

Issue : [infra#914](https://host.tailnet.example/jeremiealcaraz/infra/issues/914)
(suite de #910). Runbook d'exploitation : [runbook.md](./runbook.md).

## Périmètre et sécurité

- S'exécute uniquement sur `https://host.tailnet.example/*`.
- Aucune permission Chromium déclarée, aucune requête réseau propre, aucune
  donnée lue ni stockée hors d'un compteur de tentatives (`sessionStorage`).
- Ne change rien côté Proxmox, tsidp ou Tailscale : elle reproduit seulement le
  clic sur Login avec le realm `tailscale`.

## Garde-fous

| Situation | Comportement |
|---|---|
| `https://host.tailnet.example/?manuel` | Inactive : écran de login normal (pour `root@pam`). |
| Retour de tsidp (`?code=…&state=…`) | Ne fait rien, Proxmox termine la connexion. |
| Deux tentatives sans succès dans l'onglet (tsidp arrêté…) | S'arrête, écran normal. Fermer l'onglet ou se connecter remet le compteur à zéro. |
| Session ouverte | Remet le compteur à zéro. |

Conséquence voulue : après « Se déconnecter », la connexion repart aussitôt.
Pour rester déconnecté ou changer de compte, utiliser `?manuel`.

## Installation (une fois, Chromium de Marigold)

1. Ouvrir `chrome://extensions`.
2. Activer « Mode développeur » (en haut à droite).
3. « Charger l'extension non empaquetée » → choisir
   `~/code/infra/hosts/marigold/browser/crocus-autologin`.

Après une modification du dépôt, cliquer sur l'icône de rechargement de
l'extension dans `chrome://extensions`.

## Retrait

`chrome://extensions` → désactiver ou supprimer « Crocus Proxmox auto-login ».
Rien d'autre à défaire.

## Tests

```bash
node hosts/marigold/browser/crocus-autologin/test-autologin.mjs
```

Tests hors ligne de la logique (garde-fous, manifest limité à Crocus). La
recette réelle se fait dans Chromium :

1. Se déconnecter de Crocus → retour direct dans Proxmox, connecté en
   `you@example.com@tailscale`.
2. Ouvrir `/?manuel` → écran normal, `root@pam` fonctionne.
3. (Optionnel) tsidp arrêté → au plus deux tentatives, puis écran normal.

## Dépendances à l'interface Proxmox

Le script s'appuie sur des noms internes de l'interface PVE 9.x :
`PVE.window.LoginWindow`, le combo `pmxRealmComboBox`, `onLogon()` du
contrôleur et `Proxmox.Utils.getOpenIDRedirectionAuthorization()`. Après une
mise à jour majeure de Proxmox, si l'auto-connexion cesse, l'écran de login
normal reste simplement affiché ; vérifier ces noms dans
`/usr/share/pve-manager/js/pvemanagerlib.js`.
