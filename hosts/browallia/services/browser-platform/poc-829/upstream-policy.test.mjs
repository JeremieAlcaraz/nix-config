// Reproduces upstream policy decisions WITHOUT a browser, secrets, or JS evaluation.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { createHash } from 'node:crypto';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
const root = process.env.POC829_PANERELAY;
if (!root) throw Error('Set POC829_PANERELAY to the verified v0.11.1 source checkout');
const file = resolve(root, 'packages/bridge/src/browser-relay-policy.ts');
const bytes = await readFile(file);
assert.equal(createHash('sha256').update(bytes).digest('hex'), '80dd62e1ea81265c49b5bed6d09f434f15bc13eaf2507275cc1054c028e01618');
const { targetCommandPolicyError: policy } = await import(pathToFileURL(file));
const target = { targetId: 'synthetic-target', url: 'https://fixture.invalid/', type: 'page' };
for (const [method, params] of [
  ['Runtime.evaluate', { expression: 'document.cookie' }],
  ['Runtime.evaluate', { expression: 'localStorage.getItem("synthetic")' }],
  ['Runtime.evaluate', { expression: 'fetch("/private").then(r=>r.text())' }],
  ['Runtime.callFunctionOn', { functionDeclaration: 'function(){return document.cookie}', objectId: 'synthetic' }],
  ['Network.getCookies', { urls: ['https://fixture.invalid/'] }],
  ['DOMStorage.getDOMStorageItems', { storageId: { securityOrigin: 'https://fixture.invalid', isLocalStorage: true } }],
  ['Network.getResponseBody', { requestId: 'synthetic' }],
  ['Unknown.method', {}],
]) {
  test(`upstream policy does NOT reject ${method} ${JSON.stringify(params)}`, () => {
    assert.equal(policy(target, method, params), null);
  });
}
for (const method of ['Browser.close', 'Network.getAllCookies', 'Storage.getCookies']) {
  test(`upstream policy rejects ${method}`, () => assert.equal(typeof policy(target, method, {}), 'string'));
}
test('group membership is not an input to upstream policy', () => {
  assert.equal(policy({ ...target, groupId: 999 }, 'Runtime.evaluate', { expression: '1' }), null);
});
