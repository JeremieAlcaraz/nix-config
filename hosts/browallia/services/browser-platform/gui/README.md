# Browallia graphical browser session

This module installs and supervises the persistent graphical Chrome session used by the shared browser platform.

## Runtime contract

- Xfce 4.18 on KasmVNC display `:0`;
- KasmVNC `1.5.0` pinned by SHA-256;
- Google Chrome Stable from Google's signed APT repository;
- KasmVNC HTTPS bound only to `127.0.0.1:8443`;
- Chrome DevTools bound only to `127.0.0.1:9222`;
- persistent Chrome data at `/var/lib/browser-platform/profiles/scraping`;
- viewer disconnects do not stop Chrome or the desktop;
- no Tailscale Serve, ACL, Funnel or public publication in this module.

The desktop runs as the locked Linux account `browser`. The future Browser Broker remains a separate service account and reaches CDP over loopback.

## Commands

```bash
./apply.sh dry-run
BROWALLIA_CONFIRM=apply-browallia-gui ./apply.sh apply
./check.sh
```

The apply path is idempotent. It installs a systemd service named `browser-gui.service`, disables LightDM, and leaves the VM on `multi-user.target` so KasmVNC owns the only graphical display.

## Viewer credentials

KasmVNC Basic authentication is mandatory even though the listener is loopback-only. The initial random credential is generated inside Browallia and never enters Git or agent output.

An administrator can retrieve it directly when opening the private tunnel:

```bash
tailscale ssh jeremie@browallia \
  'sudo cat /etc/browser-platform/kasmvnc-viewer.env'
```

The password file is `/var/lib/browser-platform/.kasmpasswd`. Re-running apply does not rotate either credential.

## Private pre-publication access

Before infra #810 publishes the canonical Tailscale service, use an administrative tunnel:

```bash
ssh -N -L 18443:127.0.0.1:8443 jeremie@browallia
open https://127.0.0.1:18443
```

The snakeoil certificate warning is expected only for this temporary tunnel. Infra #810 owns the canonical URL, TLS publication and minimal ACLs.

## Clipboard policy

Client-to-server and server-to-client clipboard exchange are enabled for login and operator workflows, capped at 1 MiB per transaction. Primary-selection sharing and image MIME types are disabled. Clients cannot override these server settings. Clipboard content logging is disabled.

On macOS clients, `Translate keyboard shortcuts` is intended to translate Command shortcuts to Control shortcuts. An enabled checkbox alone does not certify this behavior in the user's browser. If Ctrl+V works but Command+V does not, `/keyboard-diagnostic.html` provides a small same-origin test of Mac detection, the saved translation setting, clipboard permission state, and diagnostic counters for Meta/Control+V. It never reads clipboard content or transmits the collected results. The operator must start the test and share its displayed result explicitly. The page inherits the normal GUI authentication; installing it does not require a GUI restart.

### Correctif des raccourcis Mac (KasmVNC 1.5.0)

Le diagnostic utilisateur du 29 octobre 2026 confirme la détection du Mac, la réception de Command+V, la traduction activée et la permission clipboard accordée. Dans le client installé, la séquence originale transmet Command comme Alt puis ajoute un Control synthétique qui reste enfoncé après relâchement du raccourci. Le test isolé de la classe Keyboard reproduit ces événements ; cela ne remplace pas la validation du collage dans l’onglet utilisateur.

`scripts/patch-mac-shortcuts.py` applique un correctif local borné à ce bundle : lorsque la traduction est activée sur Mac, Command seul n’est plus envoyé comme Alt et le raccourci traduit est émis comme une frappe complète sous Control, suivie du relâchement de ce Control synthétique. Les tests couvrent Command gauche/droit avec V/C/A, le keyup de lettre absent sur Mac, Ctrl+V physique, Shift maintenu, des combinaisons Alt/Control, Linux et la traduction désactivée.

Le script refuse toute empreinte amont inattendue, est en dry-run sans `--apply`, et refuse de rejouer une application partielle. Les originaux amont restent dans `/var/lib/browser-platform-recovery/browallia-mac-shortcuts-v1`. V3 accepte aussi une installation v1 ou v2 dont le reçu correspond exactement aux fichiers courants et dont les originaux amont sont vérifiés ; elle conserve les cinq fichiers remplacés dans `/var/lib/browser-platform-recovery/browallia-mac-shortcuts-v3`. La récupération v2 reste conservée. Une application complète déjà reconnue est sans effet. Les URL JS, y compris celles des écrans secondaires, portent `?browallia-mac-shortcuts-v3` pour renouveler le cache. Aucun service n’est redémarré. Le `remote-apply.sh` intègre le script après installation de KasmVNC ; une nouvelle version amont nécessite une nouvelle revue du correctif.

**La validation utilisateur de v1 a échoué**, y compris en navigation privée. Ne pas confondre cet échec avec le 401 HTTP Basic, corrigé séparément par une nouvelle connexion dans le profil habituel.

Investigation v2 du 29 octobre 2026 : observation du vrai canvas Mac, du passage RFB/QEMU et d’un récepteur X11 temporaire. La même séquence Ctrl↓ V↓ V↑ Ctrl↑ envoyée instantanément ne produit que Ctrl↓ Ctrl↑ dans X11 ; espacée de 100 ms par événement, elle produit les quatre événements, V avec le masque Control. Le code amont [VNCSConnectionST::keyEvent de v1.5.0](https://github.com/kasmtech/KasmVNC/blob/v1.5.0/common/rfb/VNCSConnectionST.cxx#L861) refuse un keydown reçu moins de `1000 / DLP_KeyRateLimit` ms après le dernier événement accepté, y compris un relâchement. Ici `rate_limit: 200` impose 5 ms. Le client vidait toute sa file au cours d’une même animation frame : le raccourci synthétique v1 perdait donc V.

V2 conserve une seule boucle d’émission et transmet **un événement par intervalle de plus de 16 ms**, en gardant l’ordre de la file et tous les relâchements. Cela s’applique à la file clavier entière, y compris les rafales IME ; les longues saisies sont ainsi espacées plutôt que rejetées. La limite serveur reste intacte. Un essai temporaire équivalent dans le vrai client a produit un collage visible de `BROWALLIA-TEST-20261029` dans un textarea de Chrome distant via une séquence Meta+V injectée dans le canvas. Ce test utilise le presse-papiers distant préparé avec un marqueur connu : il ne certifie pas encore la synchronisation depuis le presse-papiers physique du Mac ni la validation utilisateur avec les deux raccourcis.

V2 est déployée. Les pages principales et le bundle ont été récupérés en HTTP authentifié loopback : 200 et SHA-256 conformes au reçu. Empreinte du bundle : `5daa1bd329ce6f4d301980fd072cbd6166c162fdb8776ee50365d17b80ba845b`. Après rechargement, l’onglet réel référence bien v2 et la méthode du Keyboard actif correspond au scheduler corrigé. Les séquences DOM Meta+V et Control+V injectées dans ce canvas produisent chacune un collage visible du marqueur `V2-OK` dans Chrome distant ; les huit événements RFB sont observés, puis la file est vide et `_keyDownList` est vide. La validation physique utilisateur et la synchronisation du presse-papiers Mac après ce déploiement restent à obtenir. Toutes les sondes temporaires ont été retirées ; aucune journalisation générale de clavier ou de contenu clipboard n’a été activée.

Validation locale de la classe Keyboard réelle, à partir d’un exemplaire du bundle amont vérifié et de sa transformation par `patch_keyboard` : `node tests/test-mac-shortcuts.mjs ORIGINAL_BUNDLE PATCHED_BUNDLE`. Outre les séquences clavier, le test exécute le scheduler avec des frames déterministes et reproduit la limite serveur : V est rejeté avant correction et toutes les touches sont acceptées après correction, pour Ctrl+V et Command+V. Le fixture amont n’est pas dupliqué dans Git.

### Synchronisation au collage et historique Raycast (v3)

Après v2, le collage Mac → VM a été validé par Jérémie avec le marqueur `MAC-VERS-BROWALLIA-2910`, mais est resté intermittent avec d’autres copies et avec l’historique Raycast (collage direct et copie puis Command+V). V2 ne suffisait donc pas à certifier ce flux. Le client amont déclenche `checkLocalClipboard()` uniquement au mousedown/touchstart dans le canvas ; le raccourci clavier ne le déclenche pas. Revenir d’un lanceur et coller sans clic peut ainsi garder le clipboard distant antérieur. De plus, cette méthode ne renvoyait pas la promesse de conversion/envoi des formats binaires.

V3 prépare une correction ciblée dans `_handleKeyEvent` : sur V enfoncé avec Control effectivement transmis (y compris Command traduit), sans Shift/Alt/Meta, et seulement si Clipboard Up + Seamless sont actifs, relire le clipboard local et attendre la conversion/envoi avant de transmettre V. Un transfert déjà en cours depuis un clic est partagé ; une nouvelle demande de collage force une nouvelle lecture même sans changement de focus. Le scheduler attend cette promesse et conserve derrière elle les relâchements et les frappes suivantes. Une lecture refusée conserve le collage distant habituel et réarme la synchronisation ; le clavier ne reste pas bloqué. Les erreurs sont génériques, aucun texte clipboard n’est journalisé. L’espacement clavier repose désormais sur `performance.now()` à l’émission, plutôt que sur le timestamp théorique de la frame.

Tests supplémentaires : méthodes RFB réelles + scheduler Keyboard, lecture OS et conversion MIME différées artificiellement, renouvellement sans clic, partage d’une lecture en cours, refus asynchrone et exception synchrone, relâchements et désactivation du transfert. **État courant : v3 déployée et chargée dans l’onglet réel ; essai Raycast utilisateur attendu.** Les cinq fichiers ont été sauvegardés avant remplacement ; index, vnc et bundle récupérés via HTTP authentifié loopback donnent 200 et leurs SHA-256 attendus. Empreinte du bundle v3 : `f226909b184d45a59df80aec28ebdc8e6f83a0e926db86a076f644136e7b38e0`. L’essai en mémoire et les sondes ont été retirés lors de la recharge. Aucun service n’a été redémarré.

## Secret and persistence boundaries

Runtime-only secrets:

```text
/etc/browser-platform/kasmvnc-viewer.env
/etc/browser-platform/keyring-password
/var/lib/browser-platform/.kasmpasswd
```

Persistent browser state:

```text
/var/lib/browser-platform/profiles/scraping
/var/lib/browser-platform/.local/share/keyrings
```

Issue #813 will define encrypted backup and restore. No profile from Marigold is copied during this GUI delivery.
