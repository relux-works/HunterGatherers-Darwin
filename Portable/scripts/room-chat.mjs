import fs from 'node:fs';
import path from 'node:path';

export const CHAT_LIMIT = 160;
const reactions = new Set(['hello', 'nice', 'thanks', 'wait']);

function reject(status, message) {
  throw Object.assign(new Error(message), { status });
}

function cleanText(value, required) {
  if (value === undefined && !required) return undefined;
  if (typeof value !== 'string') reject(400, 'Enter a chat message.');
  const text = value.normalize('NFC').trim();
  if (
    (!text && required) ||
    [...text].length > 280 ||
    /[\p{Cc}\u061c\u200e\u200f\u202a-\u202e\u2066-\u2069]/u.test(text)
  ) {
    reject(400, 'Messages allow 1–280 visible characters.');
  }
  return text || undefined;
}

function contents(message) {
  if (
    !message ||
    message.version !== 1 ||
    !/^[A-Za-z0-9_-]{8,80}$/.test(message.id || '') ||
    typeof message.id !== 'string' ||
    !Number.isSafeInteger(message.base) ||
    message.base < 0
  ) {
    reject(400, 'Invalid chat operation.');
  }
  switch (message.type) {
    case 'text':
      return { type: 'text', text: cleanText(message.text, true) };
    case 'reaction':
      if (!reactions.has(message.reaction)) reject(400, 'Unknown table reaction.');
      return { type: 'reaction', reaction: message.reaction };
    case 'pin': {
      if (![message.x, message.y].every((n) => Number.isSafeInteger(n) && Math.abs(n) <= 512)) {
        reject(400, 'Invalid board coordinate.');
      }
      const text = cleanText(message.text, false);
      return { type: 'pin', x: message.x, y: message.y, ...(text ? { text } : {}) };
    }
    default:
      reject(400, 'Unknown message type.');
  }
}

export function atomicJSON(file, value) {
  const temp = file + '.tmp';
  const handle = fs.openSync(temp, 'w', 0o600);
  try {
    fs.writeFileSync(handle, JSON.stringify(value));
    fs.fsyncSync(handle);
  } finally {
    fs.closeSync(handle);
  }
  fs.renameSync(temp, file);
}

export class ChatLog {
  constructor(dataDir, now = Date.now) {
    this.now = now;
    this.dir = path.join(dataDir, 'chat');
    this.tables = new Map();
    this.waiters = new Map();
  }

  file(id) {
    if (!/^[a-f0-9]{32}$/.test(id)) throw Error('Invalid internal table ID');
    return path.join(this.dir, id + '.json');
  }

  load(id) {
    if (this.tables.has(id)) return this.tables.get(id);
    let records;
    try {
      records = JSON.parse(fs.readFileSync(this.file(id), 'utf8'));
      if (
        records.version !== 1 ||
        !Array.isArray(records.entries) ||
        records.entries.length > CHAT_LIMIT
      ) {
        throw Error('Invalid chat log');
      }
      const ids = new Set();
      for (const [index, entry] of records.entries.entries()) {
        const event = entry.event;
        if (
          !event ||
          !Number.isSafeInteger(event.seq) ||
          event.seq < 1 ||
          !Number.isSafeInteger(event.at) ||
          event.at <= 0 ||
          event.at > 8.64e15 ||
          !/^m-[0-9a-f]{32}$/.test(event.memberId) ||
          typeof event.name !== 'string' ||
          entry.base >= event.seq ||
          (index && event.seq !== records.entries[index - 1].event.seq + 1) ||
          (event.replyTo !== undefined &&
            (!Number.isSafeInteger(event.replyTo) ||
              event.replyTo < 1 ||
              event.replyTo >= event.seq))
        ) {
          throw Error('Invalid chat entry');
        }
        contents({ ...event, version: 1, base: entry.base });
        const receipt = event.memberId + '/' + event.id;
        if (ids.has(receipt)) throw Error('Duplicate chat receipt');
        ids.add(receipt);
      }
    } catch (error) {
      if (error.code !== 'ENOENT')
        reject(503, 'Chat history needs recovery from the server backup.');
      records = { version: 1, entries: [] };
    }
    this.tables.set(id, records);
    return records;
  }

  history(id, after) {
    if (!Number.isSafeInteger(after) || after < -1) reject(400, 'Invalid chat cursor.');
    const { entries } = this.load(id);
    const head = entries.at(-1)?.event.seq || 0;
    const first = entries[0]?.event.seq || 1;
    const reset = after < first - 1 || after > head;
    return {
      version: 1,
      head,
      first,
      reset,
      events: entries.filter(({ event }) => reset || event.seq > after).map((r) => r.event)
    };
  }

  append(id, member, message, game) {
    const body = contents(message);
    if (message.replyTo !== undefined) {
      if (!Number.isSafeInteger(message.replyTo) || message.replyTo < 1)
        reject(400, 'Invalid reply reference.');
      body.replyTo = message.replyTo;
    }
    const { entries } = this.load(id);
    const existing = entries.find(
      (r) => r.event.id === message.id && r.event.memberId === member.id
    );
    const head = entries.at(-1)?.event.seq || 0;
    if (existing) {
      if (
        existing.base !== message.base ||
        ['type', 'text', 'reaction', 'x', 'y', 'replyTo'].some((k) => existing.event[k] !== body[k])
      )
        reject(409, 'Message identifier already belongs to another operation.');
      return { event: existing.event, head };
    }
    // A replay of an evicted ID still carries its original base and cannot be accepted as new.
    if (message.base < Math.max(0, head - CHAT_LIMIT) || message.base > head)
      reject(409, 'Chat history changed. Reload the conversation.');
    if (
      body.type === 'pin' &&
      !game?.board.some((tile) => tile.x === body.x && tile.y === body.y)
    ) {
      reject(422, 'Pin a tile that is on this board.');
    }
    if (body.replyTo && !entries.some((r) => r.event.seq === body.replyTo))
      reject(422, 'Reply to a recent message in this room.');
    const now = this.now();
    if (
      entries.filter((r) => r.event.memberId === member.id && now - r.event.at < 10_000).length >= 8
    ) {
      reject(429, 'Too many messages. Wait a few seconds.');
    }
    const event = {
      seq: head + 1,
      id: message.id,
      memberId: member.id,
      name: member.name,
      at: now,
      ...body
    };
    const updated = {
      version: 1,
      entries: [...entries.slice(1 - CHAT_LIMIT), { base: message.base, event }]
    };
    fs.mkdirSync(this.dir, { recursive: true, mode: 0o700 });
    atomicJSON(this.file(id), updated);
    this.tables.set(id, updated);
    this.wake(id);
    return { event, head: event.seq };
  }

  async wait(id, res, ms) {
    const pending = this.waiters.get(id) || new Set();
    if (pending.size >= 24) reject(429, 'Too many active chat connections.');
    this.waiters.set(id, pending);
    await new Promise((resolve) => {
      const done = () => {
        clearTimeout(timer);
        pending.delete(done);
        res.off('close', done);
        resolve();
      };
      const timer = setTimeout(done, ms);
      pending.add(done);
      res.once('close', done);
    });
    if (!pending.size) this.waiters.delete(id);
  }

  wake(id) {
    for (const done of this.waiters.get(id) || []) done();
  }

  lastActivity(id) {
    try {
      return fs.statSync(this.file(id), { throwIfNoEntry: false })?.mtimeMs || 0;
    } catch {
      return null;
    }
  }

  remove(id) {
    this.wake(id);
    this.tables.delete(id);
    fs.rmSync(this.file(id), { force: true });
  }
}
