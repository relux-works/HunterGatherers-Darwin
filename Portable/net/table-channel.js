const KEEP = 160;
const CACHE_KEY = 'tundra.table.chat.v1';
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

function validEvent(e) {
  if (
    !e ||
    !Number.isSafeInteger(e.seq) ||
    e.seq <= 0 ||
    typeof e.id !== 'string' ||
    typeof e.memberId !== 'string' ||
    typeof e.name !== 'string' ||
    !Number.isSafeInteger(e.at) ||
    e.at <= 0 ||
    e.at >= 8.64e15 ||
    (e.replyTo !== undefined &&
      (!Number.isSafeInteger(e.replyTo) || e.replyTo >= e.seq || e.replyTo < 1))
  )
    return false;
  switch (e.type) {
    case 'text':
      return typeof e.text === 'string' && [...e.text].length <= 280;
    case 'pin':
      return (
        [e.x, e.y].every((n) => Number.isSafeInteger(n) && Math.abs(n) <= 512) &&
        (e.text === undefined || typeof e.text === 'string')
      );
    case 'reaction':
      return ['hello', 'nice', 'thanks', 'wait'].includes(e.reaction);
    default:
      return false;
  }
}
function ordered(previous, incoming) {
  const events = new Map(previous.map((event) => [event.seq, event]));
  for (const event of incoming) events.set(event.seq, event);
  return [...events.values()].sort((a, b) => a.seq - b.seq).slice(-KEEP);
}
function advance(cursor, events) {
  for (const event of events) if (event.seq === cursor + 1) cursor++;
  return cursor;
}

function limitCaches(storage, keep) {
  if (!storage || !Number.isInteger(storage.length)) return;
  const entries = [];
  for (let i = 0; i < storage.length; i++) {
    const key = storage.key(i);
    if (!key?.startsWith(CACHE_KEY + '.') || key === keep) continue;
    try {
      entries.push([key, JSON.parse(storage.getItem(key))?.updated || 0]);
    } catch {
      entries.push([key, 0]);
    }
  }
  entries.sort((a, b) => b[1] - a[1]);
  for (const [key] of entries.slice(3)) storage.removeItem(key);
}

function id() {
  const values = crypto.getRandomValues(new Uint8Array(16));
  return Array.from(values, (n) => n.toString(16).padStart(2, '0')).join('');
}

export class TableChannel {
  constructor(onChange, storage, tabStorage) {
    this.onChange = onChange;
    try {
      this.storage = storage ?? globalThis.localStorage;
    } catch {
      this.storage = null;
    }
    try {
      this.pendingStorage = tabStorage ?? globalThis.sessionStorage ?? this.storage;
    } catch {
      this.pendingStorage = this.storage;
    }
    this.binding = null;
    this.serial = 0;
    this.head = 0;
    this.events = [];
    this.pending = null;
    this.online = false;
    this.resetCount = 0;
    this.receiptStamp = 0;
    this.receipts = [];
    this.state = 'offline';
  }

  update(client, view) {
    const key =
      view?.tableId && view?.memberId
        ? (client?.session?.endpoint || '') + '|' + view.tableId + '/' + view.memberId
        : null;
    if (key !== this.binding || client !== this.client) {
      this.stop();
      this.binding = key;
      this.cacheKey = key ? CACHE_KEY + '.' + key : null;
      this.pendingKey = key ? 'tundra.table.pending.v1.' + key : null;
      this.pendingInMemory = false;
      this.cache = 'stored';
      this.lastWrite = null;
      this.client = client;
      this.events = [];
      this.receipts = [];
      this.head = 0;
      this.pending = null;
      this.sending = false;
      if (key) {
        try {
          limitCaches(this.storage, this.cacheKey);
          const saved = JSON.parse(this.storage?.getItem(this.cacheKey) || 'null');
          if (
            saved?.key === key &&
            Array.isArray(saved.events) &&
            saved.events.every(validEvent) &&
            Number.isSafeInteger(saved.head)
          ) {
            this.events = saved.events.slice(-KEEP);
            this.head = saved.head;
          }
        } catch {
          /* The server can restore a valid history. */
        }
      }
      if (this.pendingKey) {
        try {
          const pending = JSON.parse(this.pendingStorage?.getItem(this.pendingKey) || 'null');
          if (
            pending?.version === 1 &&
            typeof pending.id === 'string' &&
            Number.isSafeInteger(pending.base)
          )
            this.pending = pending;
        } catch {
          /* The in-memory channel can still reconcile confirmed server history. */
        }
      }
      this.onChange();
    }
    if (this.online && client?.epoch !== this.roomEpoch) this.stop();
    this.roomEpoch = client?.epoch;
    const online = Boolean(key && view.connected && !view.terminal);
    if (online && !this.online) {
      this.online = true;
      this.state = 'loading';
      this.poll(++this.serial);
    } else if (!online && this.online) this.stop();
  }

  stop() {
    this.serial++;
    this.online = false;
    this.sending = false;
    this.controller?.abort();
    this.sendController?.abort();
    this.state = 'offline';
    this.onChange();
  }

  persist() {
    if (!this.cacheKey) return;
    const record = {
      key: this.binding,
      head: this.head,
      events: this.events,
      epoch: this.roomEpoch
    };
    const content = JSON.stringify(record);
    if (this.lastWrite === content) return;
    try {
      if (!this.storage) throw Error('Storage unavailable');
      const prior = JSON.parse(this.storage.getItem(this.cacheKey) || 'null');
      if (
        prior &&
        prior.epoch === record.epoch &&
        Number.isSafeInteger(prior.head) &&
        Array.isArray(prior.events) &&
        prior.events.every(validEvent)
      ) {
        record.events = ordered(prior.events, record.events);
        record.head = advance(Math.max(prior.head, record.head), record.events);
      }
      this.storage.setItem(this.cacheKey, JSON.stringify({ ...record, updated: Date.now() }));
      this.lastWrite = content;
      this.cache = 'stored';
    } catch {
      this.cache = 'memory';
    }
  }

  reservePending(operation) {
    this.pending = operation;
    try {
      if (!this.pendingStorage) throw Error('Storage unavailable');
      const existing = JSON.parse(this.pendingStorage.getItem(this.pendingKey) || 'null');
      if (existing && existing.id !== operation.id) {
        this.pending = existing;
        this.onChange();
        return false;
      }
      this.pendingStorage.setItem(this.pendingKey, JSON.stringify(operation));
      this.pendingInMemory = false;
    } catch {
      this.pendingInMemory = true;
    }
    return true;
  }

  finishPending(id) {
    if (this.pending?.id !== id) return;
    try {
      if (JSON.parse(this.pendingStorage?.getItem(this.pendingKey) || 'null')?.id === id)
        this.pendingStorage.removeItem(this.pendingKey);
    } catch {
      /* Retrying a stale receipt is idempotent on the server. */
    }
    this.pending = null;
    this.pendingInMemory = false;
  }

  acceptReceipt(event) {
    const last = this.events[this.events.length - 1]?.seq ?? 0;
    if (event.seq < last && !this.events.some((e) => e.seq === event.seq)) this.resetCount++;
    this.events = ordered(this.events, [event]);
    this.head = advance(this.head, this.events);
    this.receipts.push({ event, stamp: ++this.receiptStamp });
    this.receipts = this.receipts.slice(-KEEP);
  }

  async poll(serial) {
    let delay = 400;
    let first = true;
    while (serial === this.serial && this.online) {
      this.controller = new AbortController();
      const timer = setTimeout(() => this.controller.abort(), 25_000);
      try {
        const requested = first ? -1 : this.head,
          observed = this.receiptStamp;
        const { chat } = await this.client.tableRequest('chat?after=' + requested, 'chat', {
          signal: this.controller.signal
        });
        if (serial !== this.serial) return;
        if (
          chat.version !== 1 ||
          !Array.isArray(chat.events) ||
          !chat.events.every(validEvent) ||
          !Number.isSafeInteger(chat.head)
        )
          throw Error('Unsupported chat history.');
        const reset = chat.reset || first;
        const start = reset ? chat.first : requested + 1;
        if (
          !Number.isSafeInteger(start) ||
          chat.events.some((event, i) => event.seq !== start + i) ||
          (chat.events.length
            ? chat.events[chat.events.length - 1].seq !== chat.head
            : !reset && requested !== chat.head)
        )
          throw Error('Incomplete chat response.');
        const oldLast = this.events[this.events.length - 1]?.seq ?? 0;
        const later = this.receipts.filter((r) => r.stamp > observed && r.event.seq > chat.head);
        if (
          reset ||
          chat.events.some((e) => e.seq < oldLast && !this.events.some((old) => old.seq === e.seq))
        )
          this.resetCount++;
        this.events = ordered(reset ? [] : this.events, [
          ...chat.events,
          ...later.map((r) => r.event)
        ]);
        this.head = advance(reset ? chat.head : Math.max(this.head, chat.head), this.events);
        this.receipts = this.receipts.filter(
          (r) => r.event.seq > chat.head && (!reset || r.stamp > observed)
        );
        this.state = 'ready';
        first = false;
        delay = 400;
        if (
          this.pending &&
          this.events.some(
            (e) => e.memberId === this.client.view.memberId && e.id === this.pending.id
          )
        )
          this.finishPending(this.pending.id);
        this.persist();
        this.onChange();
      } catch (error) {
        if (serial !== this.serial) return;
        this.state = [401, 403, 404].includes(error.status)
          ? 'left'
          : error.status === 503
            ? 'unavailable'
            : 'offline';
        this.onChange();
        if (this.state === 'left') return;
        await sleep(delay);
        delay = Math.min(delay * 2, 8_000);
        first = true;
      } finally {
        clearTimeout(timer);
      }
    }
  }

  async send(content) {
    if (!this.online || this.state !== 'ready' || this.sending) throw Error('offline');
    if (content && this.pending) throw Error('pending');
    if (content && !this.reservePending({ version: 1, id: id(), base: this.head, ...content }))
      throw Error('pending');
    if (!this.pending) return;
    const pending = this.pending,
      serial = this.serial,
      binding = this.binding,
      client = this.client,
      epoch = this.roomEpoch;
    this.persist();
    this.sending = true;
    this.onChange();
    const controller = new AbortController();
    this.sendController = controller;
    const timer = setTimeout(() => controller.abort(), 15_000);
    try {
      const { event } = await this.client.tableRequest('chat', 'event', {
        body: pending,
        signal: controller.signal
      });
      if (this.binding === binding && this.client === client && this.roomEpoch === epoch) {
        if (
          !validEvent(event) ||
          event.memberId !== this.client.view.memberId ||
          event.id !== pending.id
        )
          throw Error('Invalid chat acknowledgement.');
        this.acceptReceipt(event);
        this.finishPending(pending.id);
        this.persist();
        this.onChange();
      }
    } catch (error) {
      if (
        serial === this.serial &&
        error.status >= 400 &&
        error.status < 500 &&
        error.status !== 429
      )
        this.finishPending(pending.id);
      throw error;
    } finally {
      clearTimeout(timer);
      if (serial === this.serial) {
        this.sending = false;
        this.persist();
        this.onChange();
      }
    }
  }

  discardPending() {
    if (!this.sending) {
      this.finishPending(this.pending?.id);
      this.persist();
      this.onChange();
    }
  }
}
