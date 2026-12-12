import net from 'node:net';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { randomUUID } from 'node:crypto';
import { access } from 'node:fs/promises';
import { setTimeout as sleep } from 'node:timers/promises';
import { CheckFailure, deadline } from './processes.mjs';

export const app = 'org.tundraclans.game.onlineqa';
export const component = app + '.test/androidx.test.runner.AndroidJUnitRunner';
export const testCase = 'org.tundraclans.game.NativeOnlineTest#joinBrowserTable';

export function serialArgument(args) {
  if (
    args.length !== 2 ||
    args[0] !== '--serial' ||
    !/^[a-zA-Z0-9][a-zA-Z0-9._:-]{0,127}$/.test(args[1])
  ) {
    throw new CheckFailure('Usage: node .scripts/mixed-table/run.mjs --serial DEVICE_SERIAL');
  }
  return args[1];
}

export function adbPort(env) {
  if (env.ADB_SERVER_SOCKET && !/^tcp:127\.0\.0\.1:[1-9]\d{0,4}$/.test(env.ADB_SERVER_SOCKET)) {
    throw new CheckFailure('The adb server must use a literal local loopback socket');
  }
  if (env.ANDROID_ADB_SERVER_ADDRESS && env.ANDROID_ADB_SERVER_ADDRESS !== '127.0.0.1') {
    throw new CheckFailure('The adb server must be local');
  }
  const port = Number(
    env.ADB_SERVER_SOCKET?.split(':').at(-1) || env.ANDROID_ADB_SERVER_PORT || 5037
  );
  if (!Number.isInteger(port) || port < 1 || port > 65535)
    throw new CheckFailure('Invalid local adb port');
  return port;
}

function instrumentationStatuses(text) {
  const events = [];
  let fields = {};
  for (const line of text.split(/\r?\n/)) {
    const field = /^INSTRUMENTATION_STATUS: (class|test)=(.*)$/.exec(line);
    if (field) fields[field[1]] = field[2];
    const end = /^INSTRUMENTATION_STATUS_CODE: (-?\d+)$/.exec(line);
    if (end) {
      events.push({ ...fields, code: Number(end[1]) });
      fields = {};
    }
  }
  return events;
}

const matchesMethod = (event) =>
  event.class === 'org.tundraclans.game.NativeOnlineTest' && event.test === 'joinBrowserTable';

export function startedInstrumentation(text) {
  return instrumentationStatuses(text).some((event) => event.code === 1 && matchesMethod(event));
}

export function passedInstrumentation({ code, text }) {
  const events = instrumentationStatuses(text);
  const lifecycle = events.filter((event) => event.code === 0 || event.code === 1);
  return (
    code === 0 &&
    lifecycle.length === 2 &&
    lifecycle[0].code === 1 &&
    lifecycle[1].code === 0 &&
    lifecycle.every(matchesMethod) &&
    events.every((event) => event.code >= 0) &&
    /^OK \(1 tests?\)\s*$/m.test(text) &&
    /^INSTRUMENTATION_CODE: -1\s*$/m.test(text) &&
    !/FAILURES!!!|INSTRUMENTATION_FAILED|Process crashed/.test(text)
  );
}

export function ownsReverse(list, devicePort, hostPort) {
  return list.split(/\r?\n/).some((line) => {
    const fields = line.trim().split(/\s+/);
    return fields.at(-2) === 'tcp:' + devicePort && fields.at(-1) === 'tcp:' + hostPort;
  });
}

async function installedAdb(env) {
  if (env.ADB_BIN) return env.ADB_BIN;
  const sdk = env.ANDROID_HOME || env.ANDROID_SDK_ROOT;
  if (sdk) {
    const candidate = path.join(sdk, 'platform-tools', 'adb');
    await access(candidate);
    return candidate;
  }
  return 'adb';
}

export class Device {
  constructor(binary, port, serial, children, options) {
    this.binary = binary;
    this.base = ['-H', '127.0.0.1', '-P', String(port), '-s', serial];
    this.children = children;
    this.options = options;
    this.port = port;
    this.serial = serial;
  }

  static async select(serial, children, options, environment) {
    const port = adbPort(environment);
    // Avoid starting an unrequested shared adb server.
    const socket = net.createConnection({ host: '127.0.0.1', port });
    try {
      await deadline(
        new Promise((resolve, reject) => {
          socket.once('connect', resolve);
          socket.once('error', reject);
        }),
        1500,
        'Local adb server'
      );
    } catch {
      throw new CheckFailure('Start the local adb server before selecting a device');
    } finally {
      socket.destroy();
    }
    return new Device(await installedAdb(environment), port, serial, children, options);
  }

  run(args, label) {
    return this.children.run(this.binary, [...this.base, ...args], {
      ...this.options,
      label,
      interruptible: false,
      timeout: 12_000
    });
  }

  async lock() {
    let acquired;
    const ready = new Promise((resolve) => {
      acquired = resolve;
    });
    const tool = fileURLToPath(new URL('./lock.py', import.meta.url));
    const handle = this.children.start('python3', ['-I', tool, String(this.port), this.serial], {
      ...this.options,
      input: true,
      interruptible: false,
      label: 'Coordinate selected device',
      timeout: 450_000,
      onOutput: (text) => {
        if (text.trim() === 'locked') acquired(true);
      }
    });
    try {
      await deadline(
        Promise.race([
          ready,
          handle.done.then((out) => {
            throw new CheckFailure(
              out.text.trim() === 'busy'
                ? 'Another mixed-table check owns this device'
                : 'Could not lock the selected device'
            );
          })
        ]),
        5000,
        'Lock selected device'
      );
      this.lease = handle;
    } catch (error) {
      handle.stop();
      await handle.done.catch(() => {});
      throw error;
    }
  }

  async unlock() {
    if (!this.lease) return;
    const handle = this.lease;
    this.lease = null;
    handle.child.stdin.end();
    const result = await deadline(handle.done, 3000, 'Release selected device lock');
    if (result.code !== 0) throw new CheckFailure('Device coordination lock exited abnormally');
  }

  async preflight() {
    if ((await this.run(['get-state'], 'Selected device')) !== 'device')
      throw new CheckFailure('Selected device is unavailable');
    const registrations = await this.run(
      ['shell', 'pm', 'list', 'instrumentation', app],
      'Instrumentation lookup'
    );
    if (
      !registrations
        .split(/\r?\n/)
        .includes('instrumentation:' + component + ' (target=' + app + ')')
    ) {
      throw new CheckFailure(
        'Install the separate onlineqa app and instrumentation on this lab device first'
      );
    }
    const inspect = `run-as ${app} sh -c 'for f in shared_prefs/native-rooms-v1.xml shared_prefs/native-rooms-v1.xml.bak; do if [ -e "$f" ]; then if [ ! -r "$f" ]; then exit 2; fi; grep -q "name=\\"seat\\"" "$f"; r=$?; case $r in 0) echo occupied; exit 0;; 1) :;; *) exit 2;; esac; fi; done; echo empty'`;
    const preflight = await this.run(['shell', inspect], 'Private QA-seat presence check');
    if (preflight !== 'empty')
      throw new CheckFailure(
        'Selected onlineqa already has a seat; use a different empty test profile'
      );
    if (await this.identity())
      throw new CheckFailure('Selected onlineqa is running; choose a dedicated idle test profile');
  }

  async acquire(hostPort) {
    const remote = 'tcp:' + hostPort;
    const before = await this.run(['reverse', '--list'], 'Check existing reverses');
    if (before.split(/\r?\n/).some((line) => line.trim().split(/\s+/).at(-2) === remote)) {
      throw new CheckFailure('The selected device already uses the temporary host port');
    }
    let failure;
    try {
      await this.run(
        ['reverse', '--no-rebind', remote, remote],
        'Allocate device loopback reverse'
      );
      this.reverse = { devicePort: hostPort, hostPort };
    } catch (error) {
      failure = error;
    }
    const after = await this.run(['reverse', '--list'], 'Verify allocated reverse');
    if (ownsReverse(after, hostPort, hostPort)) this.reverse = { devicePort: hostPort, hostPort };
    else throw new CheckFailure('Allocated reverse could not be verified');
    if (failure) throw failure;
    return 'http://127.0.0.1:' + hostPort + '/';
  }

  async release() {
    if (!this.reverse) return;
    const { devicePort, hostPort } = this.reverse;
    const list = await this.run(['reverse', '--list'], 'Check reverse before cleanup');
    if (ownsReverse(list, devicePort, hostPort)) {
      await this.run(['reverse', '--remove', 'tcp:' + devicePort], 'Remove owned reverse');
    }
    this.reverse = null;
  }

  async identity() {
    // The test process shares the dedicated target UID. A PID and monotonic process start tick
    // identify the same process even if its number is later reused.
    const script = `p=$(pidof ${app}); case "$p" in "") exit 0;; *[!0-9]*) exit 2;; esac; run-as ${app} cat /proc/$p/stat`;
    const stat = await this.run(['shell', script], 'Read QA process identity');
    if (!stat) return null;
    const end = stat.lastIndexOf(') ');
    if (end < 1) throw new CheckFailure('Cannot identify the selected QA process');
    const pid = stat.slice(0, stat.indexOf(' ')),
      tick = stat.slice(end + 2).split(/\s+/)[19];
    if (!/^\d+$/.test(pid) || !/^\d+$/.test(tick))
      throw new CheckFailure('Invalid QA process identity');
    return { pid, tick };
  }

  async start(endpoint, code, active = () => {}) {
    if (!/^http:\/\/127\.0\.0\.1:[1-9]\d{0,4}\/$/.test(endpoint) || !/^[A-Z2-9]{6}$/.test(code))
      throw new CheckFailure('Invalid local table');
    if (
      !this.reverse ||
      endpoint !== 'http://127.0.0.1:' + this.reverse.devicePort + '/' ||
      !ownsReverse(
        await this.run(['reverse', '--list'], 'Check reverse before launch'),
        this.reverse.devicePort,
        this.reverse.hostPort
      )
    ) {
      throw new CheckFailure('The selected device reverse changed before instrumentation');
    }
    // Recheck custody after the build and web setup. A lab session may have opened a room meanwhile.
    await this.preflight();
    active();
    if (!this.lease || this.lease.child.exitCode !== null || this.lease.child.signalCode !== null) {
      throw new CheckFailure('Lost the selected device coordination lock');
    }
    let methodStarted = false;
    const args = [
      'shell',
      'am',
      'instrument',
      '-w',
      '-r',
      '-e',
      'class',
      testCase,
      '-e',
      'tundra_mixed_run',
      randomUUID(),
      '-e',
      'timeout_msec',
      '270000',
      '-e',
      'endpoint',
      endpoint,
      '-e',
      'code',
      code,
      component
    ];
    this.instrument = this.children.start(this.binary, [...this.base, ...args], {
      ...this.options,
      label: 'Android instrumentation',
      onOutput: (text) => {
        if (startedInstrumentation(text)) methodStarted = true;
      },
      interruptible: false,
      timeout: 285_000
    });
    const handle = this.instrument;
    this.tracking = (async () => {
      while (
        !this.remote &&
        this.instrument === handle &&
        handle.child.exitCode === null &&
        handle.child.signalCode === null
      ) {
        if (!methodStarted) {
          await sleep(100);
          continue;
        }
        const observed = await this.identity();
        if (
          observed &&
          this.instrument === handle &&
          handle.child.exitCode === null &&
          handle.child.signalCode === null
        ) {
          this.remote = observed;
          break;
        }
        await sleep(250);
      }
    })();
    this.tracking.catch(() => {});
    return handle;
  }

  async stop() {
    const handle = this.instrument;
    this.instrument = null;
    if (this.tracking) await this.tracking;
    if (!handle) return;
    try {
      const current = await this.identity();
      if (
        current &&
        this.remote &&
        current.pid === this.remote.pid &&
        current.tick === this.remote.tick
      ) {
        await this.run(
          ['shell', 'run-as', app, 'kill', '-TERM', current.pid],
          'Stop owned test process'
        );
      } else if (
        current &&
        !this.remote &&
        handle.child.exitCode === null &&
        handle.child.signalCode === null
      ) {
        throw new CheckFailure(
          'QA process identity could not be verified; the process was left intact'
        );
      }
    } finally {
      handle.stop();
    }
  }
}
