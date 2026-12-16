import { coldSeason, seasons, seasonWildlife, tokenPath } from './visuals/atelier.js';
import { currentLanguage, t as msg } from './locale.js';
import { icon, colors } from './visuals/art.js';
export const esc = (value) =>
  String(value ?? '').replace(
    /[&<>"']/g,
    (x) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[x]
  );
export const modeName = (mode) => (mode === 'hg-classic' ? 'HG Classic' : 'Tundra Clans');
const show = (text, action, style = 'secondary') =>
  '<button type="button" class="' + style + '" data-do="' + action + '">' + text + '</button>';
let mountedLobby;
export function panel(title, body, focus) {
  mountedLobby = null;
  const d = document.querySelector('#panel');
  document.querySelector('#panel-content').innerHTML =
    '<div class="panel-heading"><h2 class="panel-title" id="panel-title">' +
    esc(title) +
    `</h2><button class="icon-btn" data-do="close" aria-label="${msg('action.close')}">` +
    icon('close') +
    '</button></div>' +
    body;
  if (!d.open) d.showModal();
  if (focus) d.querySelector(focus)?.focus();
  else document.querySelector('#panel-title').setAttribute('tabindex', '-1');
}
export function closePanel() {
  const d = document.querySelector('#panel');
  if (d.open) d.close();
}
function seasonalGuide(scheme) {
  const keys = ['deer', 'aurochs', 'mammoth', 'tiger', 'fish', 'riverfish'];
  const labels = { tiger: 'guide.predator', fish: 'guide.lakeFish', riverfish: 'guide.riverFish' };
  const wildlife = keys
    .map(
      (key) =>
        '<li><img alt="" loading="lazy" src="atelier/wildlife/' +
        scheme +
        '-' +
        key +
        '.svg"><span>' +
        esc(seasonWildlife(scheme, key)) +
        (labels[key] ? '<small>' + msg(labels[key]) + '</small>' : '') +
        '</span></li>'
    )
    .join('');
  return (
    '<details><summary>' +
    msg('guide.wildlife') +
    ' · ' +
    msg('skin.' + scheme) +
    '</summary>' +
    '<ul class="field-specimens">' +
    wildlife +
    '</ul></details>'
  );
}
function marksGuide(scheme) {
  const palette = coldSeason(scheme) ? 'cold' : 'warm';
  const actions = [
    ['pit-trap', 'special.pit'],
    ['hunting-trap', 'special.trap'],
    ['wildfire', 'special.fire'],
    ['logboat', 'special.logboat'],
    ['raft', 'special.raft'],
    ['shaman', 'special.shaman']
  ];
  const items = actions.map(([key, label]) => [scheme + '-' + key, msg(label)]);
  items.push(
    [palette + '-menhir', msg('asset.menhir')],
    [palette + '-mushrooms', msg('guide.mushroomMark')]
  );
  return (
    '<ul class="field-specimens">' +
    items
      .map(
        ([id, label]) =>
          '<li><img alt="" loading="lazy" src="atelier/marks/' +
          id +
          '.svg"><span>' +
          esc(label) +
          '</span></li>'
      )
      .join('') +
    '</ul><p class="meadow-key"><img alt="" loading="lazy" src="atelier/marks/' +
    palette +
    '-meadow-diamond.svg"><img alt="" loading="lazy" src="atelier/marks/' +
    palette +
    '-meadow-peaks.svg"><span>' +
    msg('guide.meadowMarks') +
    '</span></p>'
  );
}
export function guide(mode, scheme = null) {
  const figures = ['gatherer', 'fisher', 'hunter', 'hut']
    .map((role) => {
      const description = '<strong>' + msg('role.' + role) + '</strong> ' + msg('guide.' + role);
      return scheme
        ? '<p class="field-figure"><img alt="" src="' +
            tokenPath(scheme, role, 0) +
            '"><span>' +
            description +
            '</span></p>'
        : '<p>' + description + '</p>';
    })
    .join('');
  panel(
    msg('guide.title'),
    `<p class="panel-lead">${msg('guide.intro')}</p>
    <ol class="guide-list"><li><strong>${msg('guide.join')}</strong> ${msg('guide.joinBody')}</li>
    <li><strong>${msg('guide.claim')}</strong> ${msg('guide.claimBody')}</li>
    <li><strong>${msg('guide.grow')}</strong> ${msg('guide.growBody')}</li></ol>
    <details open><summary>${msg('guide.roles')}</summary>${scheme ? '<p>' + msg('guide.' + scheme + 'Roles') + '</p>' : ''}${figures}</details>
    ${scheme ? seasonalGuide(scheme) : ''}
    <details><summary>${msg('guide.special')}</summary><p>${msg('guide.specialBody')}</p>${scheme ? marksGuide(scheme) : ''}</details>
    <details${mode === 'tundra-clans' ? ' open' : ''}><summary>${msg('guide.camp')}</summary><p>${msg('guide.campBody')}</p></details>
    <details><summary>${msg('guide.controls')}</summary><p>${msg('guide.controlsBody')}</p></details>`
  );
}

const previewID = 'REG_RIVER_CURVE_NW_FOREST_ES_MENHIR_DEER_01';
function artChooser(skins, selected, deck, mode) {
  if (deck === 'ancient-trails') {
    return (
      '<label class="field"><strong>' +
      msg('settings.art') +
      '</strong><select id="pref-skin">' +
      skins
        .map(
          (s) =>
            '<option value="' +
            s.id +
            '" ' +
            (s.id === selected ? 'selected' : '') +
            '>' +
            msg(s.id === 'first-light' ? 'skin.dawn' : 'skin.trails') +
            '</option>'
        )
        .join('') +
      '</select><span class="field-help">' +
      msg('settings.early') +
      '</span></label>'
    );
  }
  const cards = skins
    .map(({ id }) => {
      const source = seasons.includes(id)
        ? 'atelier/' + id + '/' + previewID + '.svg'
        : id === 'northern'
          ? 'northern/' + previewID + '.png'
          : 'classic/' + id + '/' + previewID + (id === 'woodcut' ? '.png' : '.svg');
      const sample =
        id === 'trail-map'
          ? '<canvas width="96" height="96" data-trail-preview aria-hidden="true"></canvas>'
          : '<img alt="" loading="lazy" decoding="async" src="' + source + '">';
      const name = msg(id === 'trail-map' ? 'skin.trails' : 'skin.' + id);
      return (
        '<label class="art-choice"><input type="radio" name="pref-look" value="' +
        id +
        '" ' +
        (id === selected ? 'checked' : '') +
        '><span class="art-choice-body">' +
        sample +
        '<strong>' +
        esc(name) +
        '</strong></span></label>'
      );
    })
    .join('');
  return (
    '<fieldset class="art-picker"><legend>' +
    msg('settings.art') +
    ' · ' +
    esc(modeName(mode)) +
    '</legend>' +
    '<div class="art-samples">' +
    cards +
    '</div><p class="field-help">' +
    msg('settings.lookScope') +
    '</p></fieldset>'
  );
}

export function settings(prefs, skins, selectedSkin, deck, mode) {
  panel(
    msg('action.settings'),
    `<label class="setting"><div><strong>${msg('settings.tilt')}</strong><small>${msg('settings.tiltBody')}</small></div><input id="pref-tilt" type="checkbox" ${prefs.tilt ? 'checked' : ''}></label>
    <label class="setting"><div><strong>${msg('settings.hints')}</strong><small>${msg('settings.hintsBody')}</small></div><input id="pref-hints" type="checkbox" ${prefs.hints ? 'checked' : ''}></label>
    ${artChooser(skins,selectedSkin,deck,mode)}
    <label class="field"><strong>${msg('settings.language')}</strong><select id="pref-language">
      <option lang="en" value="en" ${currentLanguage() === 'en' ? 'selected' : ''}>English</option>
      <option lang="ru" value="ru" ${currentLanguage() === 'ru' ? 'selected' : ''}>Русский</option>
    </select></label>
    <tundra-offline></tundra-offline><tundra-diagnostics></tundra-diagnostics>
    <div class="step-actions">${show(msg('action.done'), 'close', 'primary')}</div>`
  );
}
export function credits() {
  panel(
    msg('credits.title'),
    `<p class="panel-lead">${msg('credits.intro')}</p>
  <p><strong>${msg('credits.creators')}</strong></p>
  <p>${msg('credits.art')}</p>
  <p>${msg('credits.fonts')}</p>
  <div class="fields">${show(msg('credits.cormorant'), 'font-cormorant', 'text-btn')}${show(msg('credits.inter'), 'font-inter', 'text-btn')}${show(msg('credits.voiceSDK'), 'voice-notices', 'text-btn')}</div>`
  );
}
export async function licenseNotice(kind) {
  const notices = {
    'font-cormorant': ['credits.cormorant', './visuals/fonts/cormorantgaramond-OFL.txt'],
    'font-inter': ['credits.inter', './visuals/fonts/inter-OFL.txt'],
    'voice-notices': ['credits.voiceSDK', './vendor/LiveKit-NOTICES.txt']
  };
  const [title, resource] = notices[kind];
  panel(
    msg(title),
    show(icon('back') + msg('credits.back'), 'credits') +
      '<pre class="font-notice" id="font-notice"></pre>'
  );
  const element = document.getElementById('font-notice');
  element.textContent = msg('credits.reading');
  try {
    const response = await fetch(new URL(resource, import.meta.url));
    if (!response.ok) throw Error('Notice unavailable');
    element.textContent = await response.text();
  } catch {
    element.textContent = msg('credits.failed');
  }
}

export function roomPersistence(view) {
  if (!view || !['memory', 'checkpoint'].includes(view.persistence)) return '';
  const message = view.persistence === 'memory' ? 'room.memory' : 'room.checkpoint';
  return (
    '<div class="status-line" data-room-persistence="' +
    view.persistence +
    '" role="status">' +
    msg(message) +
    '</div>'
  );
}
export function connectionNotice(view, fallback) {
  if (view?.terminal === 'seat-lost') return msg('room.seatLost');
  if (view?.terminal === 'room-gone') return msg('room.gone');
  return msg(fallback);
}
export function roomRecovery(view) {
  if (!view || (view.phase === 'lobby' && !view.terminal)) return '';
  return (
    '<details data-room-recovery><summary>' +
    msg('room.advanced') +
    '</summary>' +
    show(msg('room.forgetDevice'), 'forget-room', 'text-btn') +
    '</details>'
  );
}
export function setup(form, mode, hasLocal, hasRoom) {
  const local = form.tab === 'local',
    joining = form.roomTab === 'join';
  const seg = (key, value, label, selected) =>
    '<button type="button" data-' +
    key +
    '="' +
    value +
    '" aria-pressed="' +
    selected +
    '">' +
    label +
    '</button>';
  const names = Array.from(
    { length: form.count },
    (_, i) =>
      `<label class="field">${msg('setup.clan')} ${i + 1}<input type="text" name="p${i}" value="${esc(form.names[i])}" maxlength="32" required></label>`
  ).join('');
  const rootAddress = location.hostname === 'appassets.androidplatform.net';
  let content = '';
  if (local)
    content = `${mode === 'hg-classic' ? `<label class="field">${msg('setup.deck')}<select name="deck"><option value="new-horizons" ` + (form.deck === 'new-horizons' ? 'selected' : '') + `>${msg('setup.current')}</option><option value="ancient-trails" ` + (form.deck === 'ancient-trails' ? 'selected' : '') + `>${msg('setup.early')}</option></select></label>` : ''}<label class="field">${msg('setup.seats')}<select name="count">${[2, 3, 4, 5].map((n) => `<option value="${n}" ${n === form.count ? 'selected' : ''}>${n}</option>`).join('')}</select></label><div class="names">${names}</div>`;
  else if (hasRoom) content = `<p>${msg('setup.seated')}</p>` + show(msg('setup.openRoom'), 'room');
  else
    content = `<div class="segmented">${seg('room-tab', 'host', msg('setup.host'), !joining)}${seg('room-tab', 'join', msg('setup.code'), joining)}</div>
    <p class="field-help">${joining ? msg('setup.joinHint') : msg('setup.hostHint')}${mode === 'hg-classic' ? ` ${msg('setup.networkDeck')}` : ''}</p>
    <label class="field">${msg('setup.name')}<input type="text" name="name" value="${esc(form.name)}" maxlength="32" required></label>
    ${joining ? `<label class="field">${msg('room.code')}<input type="text" name="code" value="${esc(form.code)}" maxlength="6" minlength="6" autocapitalize="characters" spellcheck="false" required></label>` : ''}
    <details ${rootAddress || form.endpoint ? 'open' : ''}><summary>${msg('setup.endpoint')}</summary><label class="field"><span class="field-help">${rootAddress ? msg('setup.endpointHint') : msg('setup.sameOrigin')}</span><input type="url" name="endpoint" placeholder="https://…" value="${esc(form.endpoint)}" ${rootAddress ? 'required' : ''}></label></details>`;
  panel(
    msg('setup.new'),
    `<p class="panel-lead">${msg('setup.rules')} <strong>${modeName(mode)}</strong></p><div class="segmented">${seg('setup-tab', 'local', msg('setup.local'), local)}${seg('setup-tab', 'online', msg('setup.online'), !local)}</div>
    <form id="setup-form"><div class="fields">${content}</div><p class="field-error" id="form-error" role="alert"></p>
    ${local && hasLocal ? `<p class="field-help">${msg('setup.replace')}</p>` : ''}
    ${local || !hasRoom ? `<div class="step-actions"><button type="submit" class="primary">${icon(local ? 'play' : 'network')}${local ? msg('setup.play') : joining ? msg('setup.join') : msg('setup.host')}</button></div>` : ''}</form>`
  );
}
export function lobby(view, starting) {
  const identity = JSON.stringify([view.invite, view.tableId, view.memberId, view.code, view.mode, currentLanguage()]);
  const opening = !document.querySelector('#panel').open || mountedLobby?.identity !== identity;
  if (opening) {
    panel(
      msg('lobby.title'),
      `<div data-lobby="persistence"></div><p class="panel-lead">${modeName(view.mode)} ${msg('lobby.forFriends')}</p><p class="network-code">${esc(view.code)}</p>
      <div class="button-row">${show(icon('copy') + msg('lobby.copy'), 'copy-code')}${show(msg('lobby.share'), 'share')}</div>
      ${view.tableId ? '<button type="button" class="talk-launch" data-table-open>' + msg('table.open') + ' <span data-table-badge hidden></span></button>' : ''}
      <h3 class="panel-sub">${msg('lobby.players')}</h3><div data-lobby="players"></div>
      <p class="field-help" data-lobby="notice" role="status"></p><p class="field-error" id="form-error" role="alert"></p>
      <div class="step-actions" data-lobby="actions"></div><div data-lobby="recovery"></div>`
    );
    mountedLobby = { identity, parts: {} };
  }

  // Compare rendered inputs, leaving live controls, disclosures, errors and Campfire unread state in place.
  const parts = {
    persistence: roomPersistence(view),
    players: view.players.map((p, i) => `<div class="lobby-seat"><span><span class="player-color" style="background:${colors[i]}"></span> ${esc(p.name)}${i === view.seat ? ` ${msg('lobby.you')}` : ''}</span><small>${p.connected ? msg('lobby.present') : msg('lobby.away')}</small></div>`).join(''),
    notice: !view.connected ? connectionNotice(view, 'lobby.offline') : msg(view.host ? 'lobby.ready' : 'lobby.wait'),
    actions: (view.host ? show(msg('action.start'), 'start-room', 'primary') : '') +
      (view.terminal ? '' : show(msg('room.leave'), 'leave-room', 'quiet')),
    recovery: roomRecovery(view)
  };
  for (const [part, html] of Object.entries(parts)) {
    if (mountedLobby.parts[part] === html) continue;
    document.querySelector(`#panel [data-lobby="${part}"]`).innerHTML = html;
    mountedLobby.parts[part] = html;
  }
  const start = document.querySelector('#panel [data-do="start-room"]');
  if (start) {
    const disabled = !view.connected || Boolean(view.terminal) || view.players.length < 2 || starting;
    if (starting && !start.hasAttribute('aria-busy')) start.setAttribute('aria-busy', 'true');
    else if (!starting && start.hasAttribute('aria-busy')) start.removeAttribute('aria-busy');
    if (start.disabled !== disabled) start.disabled = disabled;
  }
  return opening;
}
export function confirmPanel(title, message, action, label) {
  panel(
    title,
    '<p class="panel-lead">' +
      esc(message) +
      '</p><div class="step-actions">' +
      show(esc(label), action, 'primary') +
      show(msg('action.cancel'), 'close') +
      '</div>'
  );
}
