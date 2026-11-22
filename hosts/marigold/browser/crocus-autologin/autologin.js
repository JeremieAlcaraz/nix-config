// Crocus Proxmox auto-login (infra#914).
// Sur l'écran de login Proxmox, choisit le realm OIDC `tailscale` et lance
// la connexion comme un clic sur Login. Aucune donnée n'est lue ni envoyée :
// Proxmox et tsidp font tout le travail.
(function () {
  'use strict';

  const REALM = 'tailscale';
  const MAX_ATTEMPTS = 2; // tentatives sans succès avant d'abandonner
  const KEY = 'crocusAutologinAttempts'; // sessionStorage : propre à l'onglet
  const POLL_MS = 500;

  const params = new URLSearchParams(window.location.search);
  if (params.has('manuel')) return; // connexion manuelle (root@pam, etc.)

  const attempts = () => Number(window.sessionStorage.getItem(KEY) || 0);
  const setAttempts = (n) => window.sessionStorage.setItem(KEY, String(n));

  function loginWindow(Ext) {
    return Ext.ComponentQuery.query('window').find(
      (w) => w.$className === 'PVE.window.LoginWindow' && w.isVisible(),
    );
  }

  function tick() {
    const Ext = window.Ext;
    const Proxmox = window.Proxmox;
    if (!Ext || !Ext.ComponentQuery || !Proxmox || !Proxmox.Utils) return;

    // Retour de tsidp (?code=&state=) : Proxmox termine la connexion lui-même.
    if (Proxmox.Utils.getOpenIDRedirectionAuthorization() !== undefined) return;

    const win = loginWindow(Ext);
    if (!win) {
      // Connecté : on remet le compteur d'échecs à zéro.
      if (Proxmox.Utils.authOK()) setAttempts(0);
      return;
    }
    if (win.crocusAutologinDone) return; // déjà lancé pour cette fenêtre
    if (attempts() >= MAX_ATTEMPTS) return; // échecs répétés : écran normal

    const combo = win.down('pmxRealmComboBox');
    if (!combo || !combo.getStore().getById(REALM)) return; // realms pas encore chargés

    win.crocusAutologinDone = true;
    setAttempts(attempts() + 1);
    combo.setValue(REALM);
    win.getViewModel().notify(); // applique le mode OpenID (champs masqués)
    win.getController().onLogon();
  }

  window.setInterval(tick, POLL_MS);
  tick();
})();
