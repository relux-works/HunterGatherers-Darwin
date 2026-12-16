import { t, currentLanguage } from './locale.js';
import { TableChannel } from './net/table-channel.js';
import { TableVoice } from './net/table-voice.js';

const reactions = ['hello', 'nice', 'thanks', 'wait'];
const PREF_KEY = 'tundra.table.preferences.v1';
import { el, label, replaceChildren } from './table-dom.js';
import { renderVoicePanel } from './table-voice-view.js';

export class TableTalk {
  constructor(onPin, formatCoordinate) {
    this.formatCoordinate = formatCoordinate;
    this.onPin = onPin;
    this.tab = 'chat';
    this.read = null;
    this.notice = '';
    this.hidden = new Set();
    this.reply = null;
    this.editRevision = 0;
    this.submitted = null;
    this.dialog = el('dialog', 'table-talk');
    this.dialog.id = 'table-talk';
    this.dialog.setAttribute('aria-labelledby', 'table-talk-title');
    this.dialog.innerHTML = `<header class="talk-head"><div><span class="talk-code"></span><h2 id="table-talk-title"></h2></div><button type="button" class="talk-x" data-talk="close">×</button></header>
      <nav class="talk-tabs" role="tablist"><button type="button" data-talk="chat"></button><button type="button" data-talk="voice"></button></nav>
      <section class="talk-messages" role="tabpanel" id="talk-chat-pane"><p class="talk-status" role="status"></p><ol class="talk-log" role="list"></ol><div class="talk-announcements" role="log" aria-live="polite" aria-atomic="false" aria-relevant="additions"></div><p class="talk-empty"></p>
        <div class="talk-quick"></div><div class="talk-replying"><span></span><button type="button" data-talk="clear-reply"></button></div><form class="talk-form"><label class="talk-pin"><span></span><select id="table-pin"></select></label>
        <div class="talk-compose"><input id="table-message" type="text" maxlength="560" autocomplete="off"><button type="submit" class="primary" data-talk="send"></button></div></form>
        <p class="talk-cache-note"></p><div class="talk-pending"><span></span><button data-talk="retry"></button><button data-talk="discard"></button></div><details class="talk-options"><summary></summary><ul></ul></details></section>
      <section class="talk-audio" role="tabpanel" id="talk-voice-pane"><h3></h3><p class="talk-privacy"></p><ul class="talk-people" aria-live="polite"></ul>
        <div class="talk-voice-actions"><button type="button" class="primary" data-talk="join"></button><button type="button" data-talk="mic"></button><button type="button" data-talk="ptt"></button><button type="button" data-talk="deaf"></button><button type="button" data-talk="unlock"></button><button type="button" data-talk="leave"></button></div>
        <label class="talk-volume"><span></span><input id="voice-volume" type="range" min="0" max="100" step="5" value="80"></label></section>
      <p class="talk-error" role="status"></p>`;
    this.bar = el('div', 'table-live-bar');
    this.bar.hidden = true;
    this.bar.innerHTML =
      '<button data-talk="open-voice"></button><button data-talk="bar-mic"></button>';
    this.media = el('div', 'talk-media');
    this.media.hidden = true;
    document.body.append(this.dialog, this.bar, this.media);
    this.channel = new TableChannel(() => this.render(), undefined);
    this.voice = new TableVoice(() => this.render(), this.media);
    const quick = this.q('.talk-quick');
    for (const reaction of reactions) {
      const button = el('button');
      button.type = 'button';
      button.dataset.reaction = reaction;
      quick.append(button);
    }
    this.dialog.addEventListener('click', (e) => this.click(e));
    this.bar.addEventListener('click', (e) => this.click(e));
    this.q('.talk-tabs').addEventListener('keydown', (e) => {
      if (!['ArrowLeft', 'ArrowRight', 'Home', 'End'].includes(e.key)) return;
      e.preventDefault();
      this.open(
        e.key === 'Home'
          ? 'chat'
          : e.key === 'End'
            ? 'voice'
            : this.tab === 'chat'
              ? 'voice'
              : 'chat'
      );
    });
    this.dialog.addEventListener('close', () => this.render());
    this.dialog.addEventListener('click', (e) => {
      if (e.target === this.dialog) {
        const r = this.dialog.getBoundingClientRect();
        if (e.clientX < r.left || e.clientX > r.right || e.clientY < r.top || e.clientY > r.bottom)
          this.close();
      }
    });
    this.q('#table-message').addEventListener('input', () => this.editRevision++);
    this.q('#table-pin').addEventListener('change', () => this.editRevision++);
    this.q('.talk-form').addEventListener('submit', (e) => {
      e.preventDefault();
      this.compose();
    });
    const hold = this.q('[data-talk=ptt]');
    hold.addEventListener('pointerdown', (e) => {
      if (e.button !== 0 || hold.disabled) return;
      e.preventDefault();
      hold.setPointerCapture(e.pointerId);
      this.voice.startHold();
    });
    for (const type of ['pointerup', 'pointercancel', 'lostpointercapture'])
      hold.addEventListener(type, () => this.voice.endHold());
    hold.addEventListener('keydown', (e) => {
      if ([' ', 'Enter'].includes(e.key)) {
        e.preventDefault();
        if (!e.repeat) this.voice.startHold();
      }
    });
    hold.addEventListener('keyup', (e) => {
      if ([' ', 'Enter'].includes(e.key)) {
        e.preventDefault();
        this.voice.endHold();
      }
    });
    hold.addEventListener('blur', () => this.voice.endHold());
    this.q('.talk-people').addEventListener('input', (e) => {
      const id = e.target.dataset.peerVolume;
      if (id) {
        this.voice.setPeerLevel(id, Number(e.target.value) / 100);
        this.savePrefs();
      }
    });
    this.q('#voice-volume').addEventListener('input', (e) => {
      this.voice.setVolume(Number(e.target.value) / 100);
      this.savePrefs();
    });
    document.addEventListener('click', (e) => {
      const pin = e.target.closest('[data-room-pin]');
      if (pin) {
        this.open('chat');
        this.q('#table-pin').value = pin.dataset.roomPin;
        this.q('#table-message').focus();
      } else if (e.target.closest('[data-table-open]')) this.open('chat');
    });
  }

  q(selector) {
    return this.dialog.querySelector(selector);
  }

  update(client, view) {
    const changed = this.view?.tableId !== view?.tableId || this.view?.memberId !== view?.memberId;
    this.switching = true;
    this.view = view;
    this.client = client;
    if (changed) {
      this.voice.leave();
      this.notice = '';
      this.read = null;
      this.resetAnnouncements();
      this.logKey = null;
      this.prefsKey = null;
      this.editRevision++;
      this.submitted = null;
      this.reply = null;
      this.hidden.clear();
      this.voice.levels = {};
      this.voice.mutedPeers.clear();
      this.voice.volume = 0.8;
      if (view?.tableId) {
        try {
          const prefs = JSON.parse(localStorage.getItem(PREF_KEY) || 'null');
          if (prefs?.key === view.tableId + '/' + view.memberId) {
            this.hidden = new Set(prefs.hidden);
            this.voice.mutedPeers = new Set(prefs.muted);
            this.voice.levels = Object.fromEntries(
              Object.entries(prefs.levels || {}).filter(
                ([id, value]) =>
                  /^m-[0-9a-f]{32}$/.test(id) && Number.isFinite(value) && value >= 0 && value <= 1
              )
            );
            this.voice.volume = Number.isFinite(prefs.volume)
              ? Math.max(0, Math.min(1, prefs.volume))
              : 0.8;
            this.read = Number.isSafeInteger(prefs.read) ? prefs.read : null;
          }
        } catch {
          /* Preferences can remain in memory. */
        }
      }
      this.q('#table-message').value = '';
      this.q('#table-pin').textContent = '';
      this.pinKey = null;
      if (!view) this.close();
    } else if (!view?.connected && this.voice.state !== 'left') this.voice.leave();
    this.voice.setRoster(view);
    this.channel.update(client, view);
    this.switching = false;
    this.render();
  }

  savePrefs() {
    if (!this.view?.tableId) return;
    try {
      localStorage.setItem(
        PREF_KEY,
        JSON.stringify({
          key: this.view.tableId + '/' + this.view.memberId,
          read: this.read,
          hidden: [...this.hidden],
          muted: [...this.voice.mutedPeers],
          levels: this.voice.levels,
          volume: this.voice.volume
        })
      );
    } catch {
      /* Browser storage is optional for local display preferences. */
    }
  }

  open(tab = 'chat') {
    if (!this.view?.tableId) return;
    if (!this.dialog.open || this.tab !== tab) this.resetAnnouncements();
    if (this.tab === 'voice' && tab === 'chat') this.voice.endHold();
    this.tab = tab;
    this.notice = '';
    if (!this.dialog.open) this.dialog.showModal();
    this.render();
    this.q('[data-talk=' + tab + ']')?.focus();
  }

  close() {
    this.voice.endHold();
    if (this.dialog.open) this.dialog.close();
  }
  camp() {
    this.close();
    if (this.voice.state !== 'left') this.voice.leave();
  }

  async click(event) {
    const button = event.target.closest('button');
    if (!button || button.disabled) return;
    const cmd = button.dataset.talk;
    if (button.dataset.reaction) {
      const draftVersion = this.editRevision,
        reply = this.reply;
      if (
        await this.send({
          type: 'reaction',
          reaction: button.dataset.reaction,
          ...(this.reply ? { replyTo: this.reply } : {})
        })
      ) {
        if (this.editRevision === draftVersion && this.reply === reply) this.reply = null;
        this.render();
      }
      return;
    }
    if (button.dataset.reply) {
      this.editRevision++;
      this.reply = Number(button.dataset.reply);
      this.render();
      this.q('#table-message').focus();
      return;
    }
    if (button.dataset.hideMember) {
      const id = button.dataset.hideMember;
      if (this.hidden.has(id)) this.hidden.delete(id);
      else this.hidden.add(id);
      this.logKey = null;
      this.prefsKey = null;
      this.resetAnnouncements();
      this.savePrefs();
      this.render();
      return;
    }
    if (button.dataset.muteMember) {
      this.voice.flipPeerMute(button.dataset.muteMember);
      this.savePrefs();
      return;
    }
    if (button.dataset.pinX !== undefined) {
      this.close();
      this.onPin({ x: Number(button.dataset.pinX), y: Number(button.dataset.pinY) });
      return;
    }
    switch (cmd) {
      case 'chat':
      case 'voice':
        this.open(cmd);
        break;
      case 'close':
        this.close();
        break;
      case 'retry':
        if (await this.send()) this.clearSubmitted(this.submitted);
        break;
      case 'clear-reply':
        this.editRevision++;
        this.reply = null;
        this.render();
        break;
      case 'discard':
        this.channel.discardPending();
        this.notice = '';
        this.render();
        break;
      case 'join':
        await this.voice.join(this.client);
        break;
      case 'open-voice':
        this.open('voice');
        break;
      case 'mic':
      case 'bar-mic':
        await this.voice.toggleMic();
        break;
      case 'deaf':
        await this.voice.toggleDeaf();
        break;
      case 'leave':
        this.voice.leave();
        break;
      case 'unlock':
        await this.voice.unlock();
        break;
    }
  }

  clearSubmitted(draft) {
    if (
      !draft ||
      draft.binding !== this.channel.binding ||
      draft.revision !== this.editRevision ||
      this.q('#table-message').value !== draft.text ||
      this.q('#table-pin').value !== draft.pin ||
      this.reply !== draft.reply
    )
      return;
    this.q('#table-message').value = '';
    this.q('#table-pin').value = '';
    this.reply = null;
    this.submitted = null;
    this.render();
  }

  async compose() {
    const input = this.q('#table-message'),
      pin = this.q('#table-pin').value,
      text = input.value.trim();
    if ((!text && !pin) || [...text].length > 280) {
      this.notice = 'table.invalid';
      this.render();
      return;
    }
    const contents = pin
      ? {
          type: 'pin',
          x: Number(pin.split(',')[0]),
          y: Number(pin.split(',')[1]),
          ...(text ? { text } : {})
        }
      : { type: 'text', text };
    if (this.channel.pending || this.channel.sending) return;
    const draft = {
      binding: this.channel.binding,
      revision: this.editRevision,
      text: input.value,
      pin,
      reply: this.reply
    };
    this.submitted = draft;
    if (await this.send({ ...contents, ...(this.reply ? { replyTo: this.reply } : {}) }))
      this.clearSubmitted(draft);
  }

  async send(contents) {
    this.notice = '';
    try {
      await this.channel.send(contents);
      return true;
    } catch (error) {
      this.notice =
        error.status === 429
          ? 'table.rate'
          : error.status >= 400
            ? 'table.rejected'
            : 'table.offline';
      return false;
    } finally {
      this.render();
    }
  }

  render() {
    if (this.switching || !this.channel || !this.voice) return;
    const head = this.channel.head;
    if ((this.read === null || this.read > head) && this.channel.state === 'ready')
      this.read = head;
    if (this.dialog.open && this.tab === 'chat' && this.read !== head) {
      this.read = head;
      this.savePrefs();
    }
    const unread =
      this.read === null
        ? 0
        : this.channel.events.filter(
            (e) =>
              e.seq > this.read &&
              e.memberId !== this.view?.memberId &&
              !this.hidden.has(e.memberId)
          ).length;
    for (const badge of document.querySelectorAll('[data-table-badge]')) {
      label(badge, unread > 0 ? String(Math.min(99, unread)) : '');
      if (badge.hidden !== !unread) badge.hidden = !unread;
    }
    const mic = this.voice.microphone,
      joined = this.voice.state !== 'left';
    this.bar.hidden = !joined || this.dialog.open;
    document.body.classList.toggle('table-voice-active', !this.bar.hidden);
    label(
      this.bar.firstElementChild,
      t(
        mic
          ? 'voice.live'
          : this.voice.error === 'voice.micStopped'
            ? 'voice.micStopped'
            : 'voice.quiet'
      )
    );
    this.bar.dataset.mic = String(mic);
    label(
      this.bar.lastElementChild,
      t(mic ? 'voice.mute' : this.voice.micStarting ? 'voice.micStarting' : 'voice.unmute')
    );
    this.bar.lastElementChild.setAttribute('aria-pressed', String(mic));
    this.bar.lastElementChild.disabled =
      this.voice.micBusy || this.voice.deaf || this.voice.state !== 'connected';
    if (!this.dialog.open) return;
    const lang = currentLanguage(),
      online = this.channel.online && this.channel.state === 'ready';
    this.q('#table-talk-title').textContent = t('table.title');
    this.q('.talk-code').textContent = this.view?.code || '';
    const close = this.q('[data-talk=close]');
    close.setAttribute('aria-label', t('table.close'));
    for (const tab of ['chat', 'voice']) {
      const b = this.q('[data-talk=' + tab + ']');
      label(b, t('table.' + tab));
      b.setAttribute('role', 'tab');
      b.setAttribute('aria-selected', String(tab === this.tab));
      b.setAttribute('aria-controls', 'talk-' + tab + '-pane');
      b.tabIndex = tab === this.tab ? 0 : -1;
    }
    this.q('.talk-messages').hidden = this.tab !== 'chat';
    this.q('.talk-audio').hidden = this.tab !== 'voice';
    const status = this.q('.talk-status');
    status.hidden = online;
    const statusKey =
      this.view?.terminal || this.channel.state === 'left'
        ? 'table.readOnly'
        : this.channel.state === 'loading'
          ? 'table.loading'
          : this.channel.state === 'unavailable'
            ? 'table.unavailable'
            : 'table.offline';
    label(status, t(statusKey));
    this.timeline(lang);
    if (this.tab === 'chat') this.announceNewMessages();
    const empty = this.q('.talk-empty');
    empty.hidden = this.channel.events.some((e) => !this.hidden.has(e.memberId));
    label(empty, t('table.empty'));
    for (const btn of this.q('.talk-quick').children) {
      label(btn, t('table.' + btn.dataset.reaction));
      btn.disabled = !online || this.channel.sending || !!this.channel.pending;
    }
    const input = this.q('#table-message');
    input.placeholder = t('table.placeholder');
    input.setAttribute('aria-label', t('table.placeholder'));
    const send = this.q('[data-talk=send]');
    send.disabled = !online || !!this.channel.pending || this.channel.sending;
    label(send, t('table.send'));
    const pins = this.q('#table-pin'),
      board = this.view?.game?.board || [];
    this.q('.talk-pin').hidden = !board.length;
    label(this.q('.talk-pin span'), t('table.pin'));
    const pinKey = [lang, this.view?.tableId, board.length].join(':');
    if (pinKey !== this.pinKey) {
      this.pinKey = pinKey;
      const selected = pins.value;
      replaceChildren(pins, new Option(t('table.noPin'), ''));
      for (const tile of [...board].reverse())
        pins.add(new Option(this.formatCoordinate(tile), tile.x + ',' + tile.y));
      if ([...pins.options].some((o) => o.value === selected)) pins.value = selected;
    }
    const cacheNote = this.q('.talk-cache-note');
    cacheNote.hidden = this.channel.cache !== 'memory' && !this.channel.pendingInMemory;
    label(cacheNote, t('table.memory'));
    this.q('.talk-pending').hidden = !this.channel.pending || this.channel.sending;
    label(this.q('.talk-pending span'), t('table.pending'));
    for (const [cmd, key] of [
      ['retry', 'table.retry'],
      ['discard', 'table.cancel']
    ])
      label(this.q('[data-talk=' + cmd + ']'), t(key));
    this.q('[data-talk=retry]').disabled = !online || this.channel.sending;
    this.preferencesView();
    const target = this.channel.events.find(
      (e) => e.seq === this.reply && !this.hidden.has(e.memberId)
    );
    if (this.reply && !target) this.reply = null;
    this.q('.talk-replying').hidden = !target;
    if (target) label(this.q('.talk-replying span'), t('table.reply') + ' · ' + target.name);
    label(this.q('[data-talk=clear-reply]'), t('table.clearReply'));
    renderVoicePanel(this.dialog, this.voice, this.view);
    const reason = this.tab === 'voice' ? this.voice.error : this.notice;
    this.q('.talk-error').hidden = !reason;
    label(this.q('.talk-error'), reason ? t(reason) : '');
  }

  resetAnnouncements() {
    this.announcementCursor = null;
    this.q('.talk-announcements').textContent = '';
  }

  // The visible list may be rebuilt for history recovery, translations or muted players.
  // Announce only newly confirmed, contiguous messages while the conversation is open.
  announceNewMessages() {
    const live = this.q('.talk-announcements');
    live.setAttribute('aria-label', t('table.chat'));
    if (this.channel.state !== 'ready') return;
    const { head, roomEpoch } = this.channel;
    const previous = this.announcementCursor;
    if (previous && previous.epoch === roomEpoch && previous.head === head) return;
    this.announcementCursor = { epoch: roomEpoch, head };
    if (!previous || previous.epoch !== roomEpoch || head < previous.head) {
      live.textContent = '';
      return;
    }
    const updates = [];
    for (const event of this.channel.events) {
      if (event.seq <= previous.head || event.seq > head || this.hidden.has(event.memberId))
        continue;
      const parts = [event.name];
      if (event.type === 'pin') parts.push(this.formatCoordinate(event));
      if (event.type === 'reaction') parts.push(t('table.' + event.reaction));
      else if (event.text) parts.push(event.text);
      updates.push(el('p', '', parts.join(' · ')));
    }
    if (updates.length) replaceChildren(live, ...updates);
  }

  timeline(lang) {
    const log = this.q('.talk-log'),
      events = this.channel.events.filter((e) => !this.hidden.has(e.memberId));
    const key = this.view?.tableId + ':' + lang + ':' + this.channel.resetCount;
    const previous = Number(log.lastElementChild?.dataset.seq) || 0;
    if (this.logKey !== key || (previous && !events.some((e) => e.seq === previous))) {
      log.textContent = '';
      this.logKey = key;
    }
    const last = Number(log.lastElementChild?.dataset.seq) || 0;
    if (!events.length || events[events.length - 1].seq === last) return;
    const atBottom = log.scrollHeight - log.scrollTop - log.clientHeight < 48;
    while (log.firstElementChild && Number(log.firstElementChild.dataset.seq) < events[0].seq)
      log.firstElementChild.remove();
    const time = new Intl.DateTimeFormat(lang, { hour: '2-digit', minute: '2-digit' });
    for (const event of events) {
      if (event.seq <= last) continue;
      const row = el('li', 'talk-line');
      row.dataset.seq = event.seq;
      if (event.memberId === this.view.memberId) row.classList.add('own');
      const heading = el('div', 'talk-author');
      heading.append(el('strong', '', event.name), el('time', '', time.format(new Date(event.at))));
      row.append(heading);
      if (event.replyTo) {
        const original = events.find((e) => e.seq === event.replyTo);
        const context = original
          ? original.name +
            ' · ' +
            (original.text ||
              (original.type === 'reaction' ? t('table.' + original.reaction) : t('table.pin')))
          : t('table.earlier');
        row.append(el('blockquote', 'talk-parent', context));
      }
      if (event.type === 'pin') {
        const pin = el(
          'button',
          'talk-coord',
          t('table.goPin') + ' ' + this.formatCoordinate(event)
        );
        pin.dataset.pinX = event.x;
        pin.dataset.pinY = event.y;
        row.append(pin);
      }
      if (event.type === 'reaction')
        row.append(el('p', 'talk-reaction', t('table.' + event.reaction)));
      else if (event.text) row.append(el('p', '', event.text));
      const reply = el('button', 'talk-reply', t('table.reply'));
      reply.dataset.reply = event.seq;
      reply.setAttribute('aria-label', t('table.reply') + ' · ' + event.name);
      row.append(reply);
      log.append(row);
    }
    if (atBottom || !last) log.scrollTop = log.scrollHeight;
  }

  preferencesView() {
    const opts = this.q('.talk-options');
    label(opts.firstElementChild, t('table.prefs'));
    const peers = (this.view?.players || []).filter((p) => p.id && p.id !== this.view.memberId);
    opts.hidden = !peers.length;
    const key = JSON.stringify([
      currentLanguage(),
      peers.map((p) => [p.id, p.name]),
      [...this.hidden]
    ]);
    if (this.prefsKey === key) return;
    this.prefsKey = key;
    const list = opts.querySelector('ul');
    list.textContent = '';
    for (const p of peers) {
      const row = el('li', 'talk-pref-row');
      row.append(el('span', '', p.name));
      const b = el(
        'button',
        'talk-peer-button',
        t(this.hidden.has(p.id) ? 'table.show' : 'table.hide')
      );
      b.dataset.hideMember = p.id;
      b.setAttribute('aria-pressed', String(this.hidden.has(p.id)));
      row.append(b);
      list.append(row);
    }
  }
}
