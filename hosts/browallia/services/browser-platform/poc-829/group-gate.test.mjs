import { test } from 'node:test';
import assert from 'node:assert/strict';
import { GroupGate } from './group-gate.mjs';
const identity = { browser: 'chromium-instance-A', profile: 'lab-A', window: 1, group: 7 };
const tab = (id = 10, patch = {}) => ({ ...identity, id, ...patch });
function fixture(limit) {
  const gate = new GroupGate(limit);
  gate.grantFromHuman(identity);
  gate.observe(tab());
  return gate;
}
test('no grant exposes no command or creation', () => {
  const g = new GroupGate(); g.observe(tab());
  assert.throws(() => g.prepare({ action: 'url', tabId: 10 }), /scope/);
  assert.throws(() => g.reserveCreation(), /scope/);
});
test('trusted membership allows a bounded intent, never raw CDP', () => {
  const g = fixture();
  const ticket = g.prepare({ action: 'snapshot', tabId: 10 });
  assert.deepEqual(g.dispatch(ticket, x => x), { action: 'snapshot', tabId: 10 });
  assert.throws(() => g.dispatch(ticket, () => {}), /stale/);
  assert.throws(() => g.dispatch({}, () => {}), /stale/);
});
for (const [key, value] of Object.entries({ browser: 'canary-instance-B', profile: 'other', window: 2, group: 8 })) {
  test(`exact ${key} identity; same origin does not grant access`, () => {
    const g = fixture(); g.observe(tab(11, { [key]: value, url: 'https://same.test' }));
    assert.throws(() => g.prepare({ action: 'url', tabId: 11 }), /scope/);
  });
}
for (const mutation of ['revoke', 'leave-return', 'remove-recreate', 'new-grant']) {
  test(`queued command rejected after ${mutation}`, () => {
    const g = fixture(); const t = g.prepare({ action: 'url', tabId: 10 });
    if (mutation === 'revoke') g.revoke();
    if (mutation === 'leave-return') { g.observe(tab(10, { group: 8 })); g.observe(tab()); }
    if (mutation === 'remove-recreate') { g.remove(10); g.observe(tab()); }
    if (mutation === 'new-grant') { g.grantFromHuman(identity); g.observe(tab()); }
    assert.throws(() => g.dispatch(t, () => assert.fail('must not dispatch')), /stale/);
  });
}
for (const action of ['Runtime.evaluate', 'Runtime.callFunctionOn', 'cookies', 'storage', 'Network.getResponseBody', 'Browser.close', 'move-tab', 'activate', 'click', 'fill']) {
  test(`unimplemented/unsafe capability ${action} denied`, () => {
    assert.throws(() => fixture().prepare({ action, tabId: 10 }), /capability/);
  });
}
test('extra params cannot smuggle code into a safe action', () => {
  assert.throws(() => fixture().prepare({ action: 'snapshot', tabId: 10, expression: 'document.cookie' }), /capability/);
});
test('creation budget includes pending requests; inactive only; ownership required', () => {
  const g = fixture(2); const r = g.reserveCreation();
  assert.equal(r.active, false);
  assert.throws(() => g.reserveCreation(), /budget/);
  assert.throws(() => g.prepare({ action: 'url', tabId: 11 }), /scope/);
  g.completeCreation(r.token, tab(11));
  assert.throws(() => g.prepare({ action: 'close-owned', tabId: 10 }), /scope/);
  assert.deepEqual(g.dispatch(g.prepare({ action: 'close-owned', tabId: 11 }), x => x), { action: 'close-owned', tabId: 11 });
});
test('revocation during creation invalidates completion even after regrant', () => {
  const g = fixture(); const r = g.reserveCreation(); g.revoke(); g.grantFromHuman(identity);
  assert.throws(() => g.completeCreation(r.token, tab(11)), /stale/);
});
test('out-of-group completion and duplicate ownership are rejected', () => {
  const g = fixture(); const r = g.reserveCreation();
  assert.throws(() => g.completeCreation(r.token, tab(11, { group: 8 })), /scope/);
  const s = g.reserveCreation(); assert.throws(() => g.completeCreation(s.token, tab()), /scope/);
});
test('popup without authoritative membership never inherits access', () => {
  assert.throws(() => fixture().prepare({ action: 'url', tabId: 99 }), /scope/);
});
test('global budget is rechecked after manual admission races creation', () => {
  const g = fixture(2); const r = g.reserveCreation();
  g.observe(tab(12));
  assert.throws(() => g.completeCreation(r.token, tab(11)), /budget/);
  assert.throws(() => g.prepare({ action: 'url', tabId: 11 }), /scope/);
  assert.throws(() => g.completeCreation(r.token, tab(11)), /stale/);
});
test('public property cannot change private budget; invalid budget rejected', () => {
  const g = fixture(1); g.limit = 999;
  assert.throws(() => g.reserveCreation(), /budget/);
  for (const n of [0, -1, 21, NaN, Infinity, 1.5, '4']) assert.throws(() => new GroupGate(n), /budget/);
});
test('known limitation: membership can change inside external dispatch', () => {
  const g = fixture(); const t = g.prepare({ action: 'url', tabId: 10 });
  const observed = g.dispatch(t, () => { g.observe(tab(10, { group: 8 })); return 'dispatched'; });
  assert.equal(observed, 'dispatched'); // evidence of TOCTOU, NOT a safety assertion
});
