import { t } from './locale.js';
import { el, label } from './table-dom.js';

// Keep microphone controls and per-peer sliders mounted while speaker state is changing.
export function renderVoicePanel(dialog, v, view) {
  const q = (selector) => dialog.querySelector(selector);

  const available = view?.voiceAvailable && Boolean(globalThis.RTCPeerConnection),
    joined = v.state !== 'left',
    connected = v.state === 'connected';
  label(q('.talk-audio h3'), t(joined ? 'voice.' + v.state : 'voice.invite'));
  label(
    q('.talk-privacy'),
    t(!available ? 'voice.unavailable' : !view?.connected ? 'voice.away' : 'voice.privacy')
  );
  for (const [command, key, show, disabled] of [
    ['join', 'voice.start', !joined, !available || !view?.connected],
    [
      'mic',
      v.microphone ? 'voice.mute' : v.micStarting ? 'voice.micStarting' : 'voice.unmute',
      joined,
      !connected || v.micBusy || v.deaf
    ],
    [
      'ptt',
      v.holding ? 'voice.release' : 'voice.ptt',
      joined,
      !connected || v.deaf || (!v.holding && (v.micBusy || v.microphone))
    ],
    ['deaf', v.deaf ? 'voice.hear' : 'voice.deaf', joined, !connected],
    ['unlock', 'voice.unlock', joined && v.playbackBlocked, false],
    ['leave', 'voice.leave', joined, false]
  ]) {
    const b = q('[data-talk=' + command + ']');
    label(b, t(key));
    b.hidden = !show;
    b.disabled = disabled;
  }
  q('[data-talk=mic]').dataset.live = String(v.microphone);
  q('[data-talk=mic]').setAttribute('aria-pressed', String(v.microphone));
  q('[data-talk=deaf]').setAttribute('aria-pressed', String(v.deaf));
  const level = q('.talk-volume');
  level.hidden = !joined;
  label(level.firstElementChild, t('voice.level'));
  level.lastElementChild.disabled = v.deaf;
  level.lastElementChild.value = String(Math.round(v.volume * 100));
  const people = q('.talk-people'),
    present = new Set();
  for (const person of v.people) {
    present.add(person.id);
    let item = [...people.children].find((p) => p.dataset.member === person.id);
    if (!item) {
      item = el('li', 'talk-person');
      item.dataset.member = person.id;
      const line = el('div', 'talk-person-line');
      line.append(el('i', 'talk-led'), el('span'), el('small'));
      item.append(line);
      if (!person.local) {
        const controls = el('div', 'talk-peer-level'),
          mute = el('button', 'talk-peer-button');
        mute.dataset.muteMember = person.id;
        const slider = el('input');
        slider.type = 'range';
        slider.min = '0';
        slider.max = '100';
        slider.step = '5';
        slider.dataset.peerVolume = person.id;
        controls.append(mute, slider);
        item.append(controls);
      }
      people.append(item);
    }
    item.dataset.mic = String(person.mic);
    item.dataset.speaking = String(person.speaking);
    item.style.setProperty('--voice-energy', String(Math.min(1, Math.max(0, person.level || 0))));
    label(item.querySelector('span'), person.name + (person.local ? ' · ' + t('voice.you') : ''));
    label(
      item.querySelector('small'),
      t(person.speaking ? 'voice.speaking' : person.mic ? 'voice.live' : 'voice.listening')
    );
    const mute = item.querySelector('button'),
      slider = item.querySelector('input');
    if (mute) {
      const off = v.mutedPeers.has(person.id);
      label(mute, t(off ? 'voice.hearPeer' : 'voice.mutePeer'));
      mute.setAttribute('aria-pressed', String(off));
      mute.setAttribute(
        'aria-label',
        t(off ? 'voice.hearPeer' : 'voice.mutePeer') + ' · ' + person.name
      );
      slider.setAttribute('aria-label', t('voice.personVolume') + ' · ' + person.name);
      slider.value = String(Math.round((v.levels[person.id] ?? 1) * 100));
      slider.disabled = off || v.deaf;
    }
  }
  for (const item of [...people.children]) if (!present.has(item.dataset.member)) item.remove();
}
