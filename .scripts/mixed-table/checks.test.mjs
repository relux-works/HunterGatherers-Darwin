import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { createGame, applyMove, exportGame, legalPlacements } from '../../Portable/engine/index.js';
import {
  Device,
  adbPort,
  app,
  component,
  passedInstrumentation,
  serialArgument
} from './device.mjs';
import { verifyMatch } from './run.mjs';
import { Children } from './processes.mjs';

// Selection and instrumentation receipts fail closed on missing targets, remote servers,
// JUnit assumptions, crash receipts and an unrelated successful test.
test('only an explicit device, a local adb server and the named passing case are accepted', () => {
  assert.equal(serialArgument(['--serial', 'emulator-5554']), 'emulator-5554');
  for (const args of [[], ['--serial'], ['--serial', '-d'], ['--serial', 'x', '--all']])
    assert.throws(() => serialArgument(args));
  assert.equal(adbPort({ ADB_SERVER_SOCKET: 'tcp:127.0.0.1:15471' }), 15471);
  for (const env of [
    { ADB_SERVER_SOCKET: 'tcp:192.0.2.1:5037' },
    { ANDROID_ADB_SERVER_ADDRESS: '192.0.2.1' },
    { ANDROID_ADB_SERVER_PORT: '65536' }
  ])
    assert.throws(() => adbPort(env));
  const fields =
    'INSTRUMENTATION_STATUS: class=org.tundraclans.game.NativeOnlineTest\nINSTRUMENTATION_STATUS: test=joinBrowserTable\n';
  const ok =
    fields +
    'INSTRUMENTATION_STATUS_CODE: 1\n' +
    fields +
    'INSTRUMENTATION_STATUS_CODE: 0\nOK (1 test)\nINSTRUMENTATION_CODE: -1';
  assert.ok(passedInstrumentation({ code: 0, text: ok }));
  for (const text of [
    ok.replace('CODE: 0', 'CODE: -3'),
    ok.replace('CODE: -1', 'CODE: 0'),
    ok + '\nFAILURES!!!',
    ok.replaceAll('joinBrowserTable', 'joinBrowserTableOther'),
    ok.replaceAll('NativeOnlineTest', 'AnotherTest'),
    ok.replace('NativeOnlineTest', 'AnotherTest'),
    ok.replace('CODE: 1\n' + fields, 'CODE: 1\n'),
    ok.replace(
      fields + 'INSTRUMENTATION_STATUS_CODE: 0',
      fields.replace('joinBrowserTable', 'different') + 'INSTRUMENTATION_STATUS_CODE: 0'
    )
  ])
    assert.equal(passedInstrumentation({ code: 0, text }), false);
});

function control(respond) {
  const d = new Device('adb', 5037, 'explicit', {}, {}),
    commands = [];
  d.run = async (args, label) => {
    commands.push([args, label]);
    return respond(label, args);
  };
  return { d, commands };
}

// An existing room or process prevents every device mutation; an allocated reverse is
// removed only while its destination still matches the check's private listener.
test('occupied seats and foreign forwards/processes are preserved', async () => {
  for (const [seat, process, pattern] of [
    ['occupied', '', /already has a seat/],
    ['empty', '73 (qa) S ' + Array(18).fill('0').join(' ') + ' 80', /running/]
  ]) {
    const { d, commands } = control(
      (label) =>
        ({
          'Selected device': 'device',
          'Instrumentation lookup': 'instrumentation:' + component + ' (target=' + app + ')',
          'Private QA-seat presence check': seat,
          'Read QA process identity': process
        })[label]
    );
    await assert.rejects(d.preflight(), pattern);
    assert.ok(!commands.some(([args]) => args.includes('reverse') || args.includes('instrument')));
  }
  for (const [mapped, removed] of [
    [42000, true],
    [42001, false]
  ]) {
    const { d, commands } = control((label) =>
      label.includes('cleanup') ? 'usb tcp:33000 tcp:' + mapped : ''
    );
    d.reverse = { devicePort: 33000, hostPort: 42000 };
    await d.release();
    assert.equal(
      commands.some(([args]) => args.includes('--remove')),
      removed
    );
  }
  const { d, commands } = control(() => '101 (qa) S ' + Array(18).fill('0').join(' ') + ' 33');
  let stopped = false;
  d.instrument = {
    child: { exitCode: 0, signalCode: null },
    stop() {
      stopped = true;
    }
  };
  d.remote = { pid: '101', tick: '32' };
  await d.stop();
  assert.ok(stopped);
  assert.ok(!commands.some(([args]) => args.includes('kill')));
});

// All three senders, the reply reference, pin coordinates and the six recorded moves
// matter: a matching final board by itself must never qualify the full journey.
test('final record and transcript require all three authors, deduplicated reply and actual tile pin', async () => {
  const tiles = JSON.parse(
    await readFile(new URL('../../Specs/tile_db_new.json', import.meta.url))
  );
  let state = createGame({
    mode: 'tundra-clans',
    seed: 42,
    players: ['Web Pine', 'Android Birch', 'Swift Snow'],
    tiles
  });
  for (let n = 0; n < 3; n++) {
    const p = legalPlacements(state)[0];
    state = applyMove(applyMove(state, { type: 'place', x: p.x, y: p.y, rotation: p.rotation }), {
      type: 'action',
      id: 'pass'
    });
  }
  const { x, y } = state.board.at(-1),
    record = exportGame(state);
  const events = [
    { seq: 1, name: 'Android Birch', memberId: 'a', text: 'Greetings from Android' },
    { seq: 2, name: 'Swift Snow', memberId: 's', replyTo: 1, text: 'Greetings from Swift' },
    { seq: 3, name: 'Web Pine', memberId: 'w', text: 'Greetings from browser' },
    { seq: 4, name: 'Swift Snow', memberId: 's', text: 'Swift marker', type: 'pin', x, y }
  ];
  assert.equal(verifyMatch(record, tiles, events).moves, 6);
  assert.throws(() => verifyMatch(record, tiles, [...events, events[1]]), /reply/);
  assert.throws(
    () => verifyMatch(record, tiles, [...events.slice(0, 3), { ...events[3], x: x + 1 }]),
    /pin/
  );
  assert.throws(
    () =>
      verifyMatch(record, tiles, [events[0], { ...events[1], memberId: 'a' }, ...events.slice(2)]),
    /authors/
  );
});

// A lost allocation response can still be cleaned up when exactly one new reverse targets
// the private listener. Existing routes, including earlier routes to that port, stay intact.
test('reverse allocation preserves old routes on success and a lost acknowledgement', async () => {
  for (const lost of [false, true]) {
    const baseline = 'usb tcp:33220 tcp:43220';
    let list = baseline;
    const { d, commands } = control((label) => {
      if (label === 'Allocate device loopback reverse') {
        list += '\nusb tcp:43220 tcp:43220';
        if (lost) throw new Error('test dropped allocation receipt');
        return '';
      }
      return list;
    });
    if (lost) await assert.rejects(d.acquire(43220), /dropped/);
    else assert.equal(await d.acquire(43220), 'http://127.0.0.1:43220/');
    await d.release();
    const removed = commands
      .filter(([args]) => args.includes('--remove'))
      .map(([args]) => args.at(-1));
    assert.deepEqual(removed, ['tcp:43220']);
    assert.ok(
      commands.some(([args]) => args.join(' ') === 'reverse --no-rebind tcp:43220 tcp:43220')
    );
  }
});

// An initially empty lab app can become occupied during browser setup. Never start the
// instrumentation when the final custody read disagrees, even if this process holds the lock.
test('launch rechecks seat and process custody after setup', async () => {
  let occupancy = 'empty',
    starts = 0;
  const { d } = control(
    (label) =>
      ({
        'Check reverse before launch': 'usb tcp:43001 tcp:43001',
        'Selected device': 'device',
        'Instrumentation lookup': 'instrumentation:' + component + ' (target=' + app + ')',
        'Private QA-seat presence check': occupancy,
        'Read QA process identity': ''
      })[label]
  );
  d.reverse = { devicePort: 43001, hostPort: 43001 };
  d.lease = { child: { exitCode: null, signalCode: null } };
  d.children = {
    start() {
      starts++;
      throw Error('unexpected launch');
    }
  };
  await d.preflight();
  occupancy = 'occupied';
  await assert.rejects(d.start('http://127.0.0.1:43001/', 'ABCDEF'), /already has a seat/);
  assert.equal(starts, 0);
});

// A real OS lock is shared across checker processes regardless of their working directory.
// A competing run cannot acquire the same device until the original lease is released.
test('local device lease excludes a concurrent run and releases for the next run', async (t) => {
  const children = new Children(),
    serial = 'lock-control-' + process.pid;
  const options = { cwd: process.cwd(), env: { PATH: process.env.PATH } };
  const first = new Device('unused', 5037, serial, children, options);
  const second = new Device('unused', 5037, serial, children, options);
  t.after(async () => {
    await first.unlock();
    await second.unlock();
    await children.close();
  });
  await first.lock();
  await assert.rejects(second.lock(), /Another mixed-table check owns/);
  await first.unlock();
  await second.lock();
});
