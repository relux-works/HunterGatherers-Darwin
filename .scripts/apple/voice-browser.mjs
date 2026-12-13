// The pipe belongs to this one disposable Chrome child. No debugging socket, console,
// network trace, profile output or browser-supplied error text is exposed.
import { setTimeout as pause } from 'node:timers/promises';

export async function activateSyntheticPage(browser, url, stage) {
  const destination = new URL(url);
  if (destination.protocol !== 'http:' || destination.hostname !== '127.0.0.1' ||
      !destination.port || destination.username || destination.password || destination.search ||
      destination.hash || !['/source', '/receiver'].includes(destination.pathname))
    throw Error('navigation');
  const input = browser.stdio[3], output = browser.stdio[4];
  const pending = new Map();
  let serial = 0, tail = '', ended = false;
  function close() {
    ended = true;
    for (const { reject } of pending.values()) reject(Error('browser-pipe'));
    pending.clear();
  }
  input.on('error', close);
  output.on('error', close);
  output.on('end', close);
  output.setEncoding('utf8');
  output.on('data', (chunk) => {
    if (ended) return;
    tail += chunk;
    if (tail.length > 1024 * 1024) return close();
    let end;
    while ((end = tail.indexOf('\0')) !== -1) {
      const frame = tail.slice(0, end);
      tail = tail.slice(end + 1);
      let row;
      try { row = JSON.parse(frame); } catch { return close(); }
      const reply = pending.get(row.id);
      if (!reply) continue;
      pending.delete(row.id);
      if (row.error && reply.method === 'Runtime.evaluate' && row.error.code === -32000 &&
          /(?:Execution context was destroyed|Cannot find context|Inspected target navigated)/i.test(row.error.message))
        reply.resolve({ result: { value: null } });
      else if (row.error) reply.reject(Error('browser-pipe'));
      else reply.resolve(row.result);
    }
  });
  async function command(method, params = {}, sessionId) {
    if (ended) throw Error('browser-pipe');
    const id = ++serial;
    let timer;
    try {
      return await new Promise((resolve, reject) => {
        pending.set(id, { method, resolve, reject });
        timer = setTimeout(() => reject(Error('browser-pipe')), 8_000);
        input.write(JSON.stringify({ id, method, params, sessionId }) + '\0');
      });
    } finally { clearTimeout(timer); pending.delete(id); }
  }
  stage('browser-pipe');
  const { targetId } = await command('Target.createTarget', { url: 'about:blank' });
  const { sessionId } = await command('Target.attachToTarget', { targetId, flatten: true });
  stage('navigation');
  await command('Page.enable', {}, sessionId);
  const navigation = await command('Page.navigate', { url }, sessionId);
  if (navigation.errorText) throw Error('navigation');
  stage('page-module');
  const expression = `(() => {
    if (location.href !== ${JSON.stringify(url)}) return null;
    const button = document.querySelector('#start[data-ready]');
    if (!button) return null;
    const b = button.getBoundingClientRect();
    return [b.x + b.width / 2, b.y + b.height / 2];
  })()`;
  const until = Date.now() + 15_000;
  while (Date.now() < until) {
    const reply = await command('Runtime.evaluate', { expression, returnByValue: true }, sessionId);
    const point = reply.result?.value;
    if (Array.isArray(point) && point.length === 2 && point.every(Number.isFinite)) {
      stage('activation');
      const event = { x: point[0], y: point[1], button: 'left', clickCount: 1 };
      await command('Input.dispatchMouseEvent', { ...event, type: 'mousePressed' }, sessionId);
      await command('Input.dispatchMouseEvent', { ...event, type: 'mouseReleased' }, sessionId);
      return;
    }
    await pause(80);
  }
  throw Error('page-module');
}
