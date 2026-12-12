import { spawn } from 'node:child_process';
import { setTimeout as sleep } from 'node:timers/promises';

export class CheckFailure extends Error {}

// Subprocess diagnostics can contain headers or device/session records. Retain bounded output
// for explicit receipt parsing; report a stage and exit status to the operator.
export class Children {
  active = new Set();

  start(command, args, options) {
    const {
      label,
      timeout = 60_000,
      onOutput,
      input = false,
      interruptible = true,
      ...spawnOptions
    } = options;
    const child = spawn(command, args, {
      ...spawnOptions,
      stdio: [input ? 'pipe' : 'ignore', 'pipe', 'pipe']
    });
    child.stdin?.on('error', () => {}); // Early lock-helper exit is reported by the child receipt.
    let text = '',
      stopped = false,
      force;
    const stop = () => {
      if (stopped || child.exitCode !== null || child.signalCode !== null) return;
      stopped = true;
      child.kill('SIGTERM');
      force = setTimeout(() => {
        if (child.exitCode === null && child.signalCode === null) child.kill('SIGKILL');
      }, 2_000);
      force.unref();
    };
    const timer = setTimeout(stop, timeout);
    const collect = (chunk) => {
      text = (text + chunk.toString()).slice(-262144);
      if (onOutput) onOutput(text);
    };
    child.stdout.on('data', collect);
    child.stderr.on('data', collect);
    const handle = { child, stop, interruptible };
    this.active.add(handle);
    handle.done = new Promise((resolve, reject) => {
      const cleanup = () => {
        clearTimeout(timer);
        clearTimeout(force);
        this.active.delete(handle);
      };
      child.once('error', () => {
        cleanup();
        reject(new CheckFailure(label + ' could not start'));
      });
      child.once('close', (code, signal) => {
        cleanup();
        resolve({ code, signal, text });
      });
    });
    // A child's failure can be observed while the browser is waiting for its first message.
    handle.done.catch(() => {});
    return handle;
  }

  async run(command, args, options) {
    const result = await this.start(command, args, options).done;
    if (result.code !== 0) throw new CheckFailure(options.label + ' exited unsuccessfully');
    return result.text.trim();
  }

  async close() {
    const active = [...this.active];
    for (const handle of active) handle.stop();
    await Promise.allSettled(active.map((h) => h.done));
  }
}

export function deadline(promise, ms, label) {
  const timer = new AbortController();
  return Promise.race([
    promise,
    sleep(ms, null, { signal: timer.signal }).then(() => {
      throw new CheckFailure(label + ' timed out');
    })
  ]).finally(() => timer.abort());
}
