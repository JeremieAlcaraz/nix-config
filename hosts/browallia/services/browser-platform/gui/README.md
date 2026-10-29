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

Le script refuse toute empreinte amont inattendue, est en dry-run sans `--apply`, conserve les cinq fichiers originaux dans `/var/lib/browser-platform-recovery/browallia-mac-shortcuts-v1`, et refuse de rejouer une application partielle. Une application complète déjà reconnue est sans effet. Il ajoute une version aux URL JS, y compris celles des écrans secondaires, pour renouveler le cache. Il ne redémarre aucun service. Le `remote-apply.sh` l’intègre après installation de KasmVNC ; une nouvelle version amont nécessite une nouvelle revue du correctif.

Déploiement ponctuel vérifié : les pages principales et le bundle corrigé ont été récupérés via HTTP authentifié en loopback avec réponse 200 et SHA-256 conforme au reçu. Le test utilisateur ⌘V après rechargement reste requis pour confirmer la résolution du symptôme.

Validation locale de la classe Keyboard réelle, à partir d’un exemplaire du bundle amont vérifié et de sa transformation par `patch_keyboard` : `node tests/test-mac-shortcuts.mjs ORIGINAL_BUNDLE PATCHED_BUNDLE`. Le fixture amont n’est pas dupliqué dans Git.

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
