// OFFLINE reference state machine, NOT an installed extension or CDP filter.
// Authority inputs must eventually come from trusted extension events, never the agent.
import { randomUUID } from 'node:crypto';

export class GroupGate {
  #grant;
  #limit;
  #epoch = 0;
  #tabs = new Map();
  #pending = new Set();
  #tickets = new WeakMap();
  constructor(limit = 4) {
    if (!Number.isSafeInteger(limit) || limit < 1 || limit > 20) throw Error('budget');
    this.#limit = limit;
  }
  // Test seam representing an explicit human grant; no UI consent is simulated.
  grantFromHuman(identity) {
    if (!identity || Object.keys(identity).sort().join() !== 'browser,group,profile,window' ||
        !['browser', 'profile'].every(k => typeof identity[k] === 'string' && identity[k].length) ||
        !['window', 'group'].every(k => Number.isSafeInteger(identity[k]) && identity[k] >= 0)) throw Error('identity');
    this.revoke();
    this.#grant = Object.freeze({ ...identity });
  }
  revoke() {
    this.#epoch++;
    this.#grant = undefined;
    this.#tabs.clear();
    this.#pending.clear();
  }
  // Authoritative membership event. Removal invalidates even an old queued command
  // if the same tab is later moved back into the same group.
  observe(tab) {
    if (!Number.isSafeInteger(tab?.id)) throw Error('tab');
    const prior = this.#tabs.get(tab.id);
    const matches = this.#grant && Object.keys(this.#grant).every(k => tab[k] === this.#grant[k]);
    if (!matches) { this.#tabs.delete(tab.id); return; }
    // Admission bound covers all authorized tabs, not just agent-created ones.
    // Human membership is not undone; overflow tabs simply receive no authority.
    if (!prior && this.#tabs.size >= this.#limit) return;
    const owned = prior?.owned ?? false;
    this.#tabs.set(tab.id, { ...tab, owned, revision: randomUUID() });
  }
  // Trusted lifecycle event, not an agent-facing method.
  remove(id) { this.#tabs.delete(id); }
  prepare(command) {
    if (!command || Object.keys(command).sort().join() !== 'action,tabId' ||
        !['url', 'snapshot', 'close-owned'].includes(command.action)) throw Error('capability');
    const tab = this.#tabs.get(command.tabId);
    if (!this.#grant || !tab || (command.action === 'close-owned' && !tab.owned)) throw Error('scope');
    const ticket = Object.freeze({});
    this.#tickets.set(ticket, { epoch: this.#epoch, revision: tab.revision, ...command });
    return ticket;
  }
  dispatch(ticket, trustedAdapter) {
    const data = this.#tickets.get(ticket);
    this.#tickets.delete(ticket);
    const tab = this.#tabs.get(data?.tabId);
    if (!data || !this.#grant || data.epoch !== this.#epoch || !tab || tab.revision !== data.revision) throw Error('stale');
    // Synchronous dispatch reduces, but CANNOT remove, Chrome's external TOCTOU race.
    // Adapter deliberately absent in this POC; no arbitrary CDP params cross this gate.
    return trustedAdapter(Object.freeze({ action: data.action, tabId: data.tabId }));
  }
  reserveCreation() {
    if (!this.#grant) throw Error('scope');
    if (this.#tabs.size + this.#pending.size >= this.#limit) throw Error('budget');
    const token = Object.freeze({});
    this.#pending.add(token);
    return Object.freeze({ token, active: false, ...this.#grant });
  }
  completeCreation(token, tab) {
    if (!this.#pending.delete(token)) throw Error('stale');
    // Global group budget: manual admissions may consume capacity after reservation.
    // Reject admission; caller must quarantine the created tab and only clean it up
    // if it can independently prove agent ownership. Never delete a user tab.
    if (this.#tabs.size + this.#pending.size >= this.#limit) throw Error('budget');
    if (!this.#grant || !tab || !Number.isSafeInteger(tab.id) || this.#tabs.has(tab.id) ||
        !Object.keys(this.#grant).every(k => tab[k] === this.#grant[k])) throw Error('scope');
    this.#tabs.set(tab.id, { ...tab, owned: true, revision: randomUUID() });
  }
  cancelCreation(token) { this.#pending.delete(token); }
}
