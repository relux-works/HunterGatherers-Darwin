import assert from 'node:assert/strict';
import { PassThrough, Writable } from 'node:stream';
import test from 'node:test';
import { activateSyntheticPage } from './voice-browser.mjs';

const page = 'http://127.0.0.1:8123/source';
function pipe(respond) {
  const receive = new PassThrough();
  const send = new Writable({
    write(chunk, _, done) {
      const request = JSON.parse(chunk.toString().slice(0, -1));
      const reply = JSON.stringify({ id: request.id, ...respond(request) }) + '\0';
      receive.write(reply.slice(0, 3));
      receive.write(reply.slice(3));
      done();
    }
  });
  return { stdio: [null, null, null, send, receive] };
}

// Only this fixture's exact IPv4 loopback pages can receive browser input.
test('foreign destinations are refused before opening a pipe', async () => {
  for (const url of ['https://example.invalid/source', 'http://localhost:8123/source',
    'http://127.0.0.1:8123/other', page + '?x', page + '#x',
    'http://person@127.0.0.1:8123/source']) {
    await assert.rejects(activateSyntheticPage({}, url, () => {}), { message: 'navigation' });
  }
});

// An initial about:blank execution context can go away while Chrome commits the page.
// Input is dispatched only after the armed button in the correct tab has a real center.
test('visible armed document receives exactly one press and release', async () => {
  const steps = [], buttons = [];
  let attempts = 0;
  const browser = pipe(({ method, params, sessionId }) => {
    if (method === 'Target.createTarget') return { result: { targetId: 'target' } };
    if (method === 'Target.attachToTarget') return { result: { sessionId: 'own-page' } };
    assert.equal(sessionId, 'own-page');
    if (method === 'Page.enable') return { result: {} };
    if (method === 'Page.navigate') { assert.equal(params.url, page); return { result: {} }; }
    if (method === 'Runtime.evaluate') {
      assert.ok(params.expression.includes(JSON.stringify(page)));
      return attempts++ === 0
        ? { error: { code: -32000, message: 'Execution context was destroyed.' } }
        : { result: { result: { value: [30, 20] } } };
    }
    assert.equal(method, 'Input.dispatchMouseEvent');
    assert.deepEqual([params.x, params.y, params.button], [30, 20, 'left']);
    buttons.push(params.type);
    return { result: {} };
  });
  await activateSyntheticPage(browser, page, (step) => steps.push(step));
  assert.deepEqual(steps, ['browser-pipe', 'navigation', 'page-module', 'activation']);
  assert.deepEqual(buttons, ['mousePressed', 'mouseReleased']);
});
