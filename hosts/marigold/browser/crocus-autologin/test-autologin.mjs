// Tests hors ligne : node hosts/marigold/browser/crocus-autologin/test-autologin.mjs
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';

const code = readFileSync(new URL('./autologin.js', import.meta.url), 'utf8');

function run({ search = '', realms = ['pam', 'pve', 'tailscale'], authOK = false, storage = {}, loginVisible = true }) {
  const calls = { logon: 0, value: null };
  const store = { getById: (id) => (realms.includes(id) ? { id } : null) };
  const combo = { getStore: () => store, setValue: (v) => { calls.value = v; } };
  const win = {
    $className: 'PVE.window.LoginWindow',
    isVisible: () => loginVisible,
    down: () => combo,
    getViewModel: () => ({ notify() {} }),
    getController: () => ({ onLogon() { calls.logon += 1; } }),
  };
  const auth = new URLSearchParams(search);
  const window = {
    location: { search },
    sessionStorage: { getItem: (k) => storage[k] ?? null, setItem: (k, v) => { storage[k] = v; } },
    setInterval: () => 0,
    Ext: { ComponentQuery: { query: () => [win] } },
    Proxmox: { Utils: {
      authOK: () => authOK,
      getOpenIDRedirectionAuthorization: () => (auth.has('code') && auth.has('state') ? {} : undefined),
    } },
  };
  const tick = () => vm.runInNewContext(code, { window, URLSearchParams });
  tick();
  return { calls, storage, win, tick };
}

// 1. Écran de login : choisit tailscale et lance une seule fois.
{
  const r = run({});
  assert.equal(r.calls.value, 'tailscale');
  assert.equal(r.calls.logon, 1);
  assert.equal(r.storage.crocusAutologinAttempts, '1');
}
// 2. ?manuel : rien.
assert.equal(run({ search: '?manuel' }).calls.logon, 0);
// 3. Retour OIDC : rien, Proxmox termine.
assert.equal(run({ search: '?code=x&state=y' }).calls.logon, 0);
// 4. Deux échecs déjà comptés : écran normal.
assert.equal(run({ storage: { crocusAutologinAttempts: '2' } }).calls.logon, 0);
// 5. Realms pas encore chargés : attend.
assert.equal(run({ realms: [] }).calls.logon, 0);
// 6. Connecté : compteur remis à zéro, aucun lancement.
{
  const r = run({ loginVisible: false, authOK: true, storage: { crocusAutologinAttempts: '2' } });
  assert.equal(r.calls.logon, 0);
  assert.equal(r.storage.crocusAutologinAttempts, '0');
}
// 7. Manifest : uniquement l'origine Crocus, aucune permission.
{
  const m = JSON.parse(readFileSync(new URL('./manifest.json', import.meta.url), 'utf8'));
  assert.equal(m.manifest_version, 3);
  assert.equal(m.permissions, undefined);
  assert.equal(m.host_permissions, undefined);
  assert.deepEqual(m.content_scripts.flatMap((c) => c.matches), ['https://host.tailnet.example/*']);
}
console.log('OK 7/7');
