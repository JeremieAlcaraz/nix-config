# `tsidp` — pilote Crocus (#910)

Binaire officiel Linux amd64 v0.0.18, épinglé par SHA-256, installé dans
`/usr/local/libexec/campion-tsidp`. Supervision systemd sous le compte
non privilégié `campion-tsidp`. Le staging laisse l'unité désactivée sans
marqueur d'activation. Le service utilise `tsnet` avec une identité distincte
`crocus-idp` : pas de port web sur le LAN, pas de réutilisation du socket
Tailscale du CT, pas de Funnel, de STS ou de client OIDC dynamique.

## Avant activation

- Confirmer que `crocus-idp` est libre et que le tailnet peut émettre son
  certificat. Préparer une politique révisée qui réserve HTTPS au navigateur de
  Jérémie et à Crocus ; vérifier qu'aucune règle plus large ne l'ouvre. Réserver
  la capacité `allow_admin_ui` au propriétaire ; ne pas activer `allow_dcr`.
  L'identité `tsnet` n'est pas un service VIP `svc:*`.
- Préparer une **seconde** clé Tailscale à usage unique de courte durée,
  préautorisée pour cette identité persistante et son tag dédié. L'injecter
  uniquement via `/run/campion-tsidp-enrollment/authkey` (répertoire `0750`,
  fichier `0640`, `root:campion-tsidp`). Ne pas réutiliser la clé du CT.
- Après autorisation, créer `/etc/campion-tsidp/pilot-enabled`, démarrer l'unité,
  vérifier l'identité, supprimer la clé temporaire puis vérifier un redémarrage
  sans clé. N'activer au démarrage qu'après ce contrôle. En cas d'échec,
  inspecter l'état ; ne pas réenrôler automatiquement.
- Avant tout changement de realm, vérifier depuis Crocus et un appareil du
  propriétaire la découverte OIDC et le TLS, puis enregistrer uniquement
  l'URL de retour exacte de Crocus. Le guide amont montre l'autocréation de
  comptes ; **elle reste désactivée dans ce pilote**.

## État et secours

Pas de sauvegarde : `/var/lib/tsidp` (≈ 40 Ko, quasi statique) se reconstruit
en ~10 min. Si Campion est perdu :

1. réinstaller (`just host-apply campion apply`) et réenrôler `crocus-idp`
   avec une nouvelle clé (procédure ci-dessus) ;
2. recréer le client OIDC Proxmox dans l'UI admin depuis Marigold ;
3. mettre à jour le realm Crocus avec le nouveau client ID/secret
   (`pveum realm modify`) et ranger le secret dans 1Password.

La clé de signature et le certificat se régénèrent seuls. Ne pas journaliser
les codes, jetons ni fichiers d'état.
En cas d'indisponibilité, `root@pam` reste utilisable. Voir la
[recette Crocus et le retour arrière](../../../crocus/runbook.md).

Références : [release officielle](https://github.com/tailscale/tsidp/releases/tag/v0.0.18),
[configuration](https://tailscale.com/docs/reference/tsidp-configuration),
[guide Proxmox épinglé](https://github.com/tailscale/tsidp/blob/v0.0.18/docs/proxmox/README.md).
