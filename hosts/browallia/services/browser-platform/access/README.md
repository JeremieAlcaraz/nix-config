# Accès personnel sans saisie Basic — issue #857

Déployé le 30 octobre 2026 : Tailscale Serve → socket Caddy root-only → KasmVNC HTTPS loopback. L’identité autorisée est `you@example.com`. Le secret Basic existant reste côté serveur dans une configuration runtime mode 0600, générée depuis le fichier protégé existant. Aucun secret dans Git.

`install.sh` installe Caddy et l’unité dédiée. Après une modification, redémarrer uniquement `browser-access`, jamais le bureau GUI. Le socket est protégé par son répertoire root 0700 et l’UMask. L’API admin Caddy est désactivée.

Serve réécrit le Host en `localhost` pour une cible Unix ; le contrôle utilise donc son `X-Forwarded-Host`. L’identité Tailscale doit correspondre exactement. Les handshakes WebSocket exigent l’origine canonique ; les méthodes de modification aussi. Les erreurs Basic backend deviennent 503 sans challenge au navigateur.

Publication via le flux déclaratif :

```
./scripts/tailscale/ts-service-add.py browser jeremie@browallia /run/browser-access/proxy.sock --mode unix --transport tailscale-ssh
```

Validation observée : HTTP 200 sans Authorization depuis Marigold ; WebSocket racine avec sous-protocole binary : 101 et données RFB reçues ; origine extérieure : 403. Sans identité sur le socket : 403. Identité correcte : 200. KasmVNC reste actif avec son authentification Basic et son profil inchangés.

Retour arrière : remettre l’entrée browser en port 8443/mode https-insecure et republier par le même script, avec les sources d’accès préalablement sauvegardées. Cela rétablit le dialogue Basic. Ne pas restaurer toute la politique tailnet, qui contient d’autres services.

Limites : le test manuel de navigation privée, Raycast et un second compte humain reste à confirmer. Les tests réseau ci-dessus vérifient l’accès sans identifiants et le vrai transport RFB ; ils ne constituent pas cette validation manuelle.
