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
export function panel(title, body, focus) {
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
export function guide(mode) {
  panel(
    msg('guide.title'),
    `<p class="panel-lead">${msg('guide.intro')}</p>
    <ol class="guide-list"><li><strong>${msg('guide.join')}</strong> ${msg('guide.joinBody')}</li>
    <li><strong>${msg('guide.claim')}</strong> ${msg('guide.claimBody')}</li>
    <li><strong>${msg('guide.grow')}</strong> ${msg('guide.growBody')}</li></ol>
    <details open><summary>${msg('guide.roles')}</summary><p><strong>${msg('role.gatherer')}</strong> ${msg('guide.gatherer')}</p><p><strong>${msg('role.fisher')}</strong> ${msg('guide.fisher')}</p><p><strong>${msg('role.hunter')}</strong> ${msg('guide.hunter')}</p><p><strong>${msg('role.hut')}</strong> ${msg('guide.hut')}</p></details>
    <details><summary>${msg('guide.special')}</summary><p>${msg('guide.specialBody')}</p></details>
    <details${mode === 'tundra-clans' ? ' open' : ''}><summary>${msg('guide.camp')}</summary><p>${msg('guide.campBody')}</p></details>
    <details><summary>${msg('guide.controls')}</summary><p>${msg('guide.controlsBody')}</p></details>`
  );
}
export function settings(prefs, skins, selectedSkin, deck) {
  panel(
    msg('action.settings'),
    `<label class="setting"><div><strong>${msg('settings.tilt')}</strong><small>${msg('settings.tiltBody')}</small></div><input id="pref-tilt" type="checkbox" ${prefs.tilt ? 'checked' : ''}></label>
    <label class="setting"><div><strong>${msg('settings.hints')}</strong><small>${msg('settings.hintsBody')}</small></div><input id="pref-hints" type="checkbox" ${prefs.hints ? 'checked' : ''}></label>
    <label class="field"><strong>${msg('settings.art')}</strong><select id="pref-skin">${skins.map((s) => '<option value="' + esc(s.id) + '" ' + (s.id === selectedSkin ? 'selected' : '') + '>' + esc(s.id === 'first-light' ? msg('skin.dawn') : s.id === 'trail-map' ? msg('skin.trails') : s.name) + '</option>').join('')}</select><span class="field-help">${deck === 'ancient-trails' ? msg('settings.early') : msg('settings.current')}</span></label>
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
export function lobby(view) {
  panel(
    msg('lobby.title'),
    `${roomPersistence(view)}<p class="panel-lead">${modeName(view.mode)} ${msg('lobby.forFriends')}</p><p class="network-code">${esc(view.code)}</p>
    <div class="button-row">${show(icon('copy') + msg('lobby.copy'), 'copy-code')}${show(msg('lobby.share'), 'share')}</div>
    ${view.tableId ? '<button type="button" class="talk-launch" data-table-open>' + msg('table.open') + ' <span data-table-badge hidden></span></button>' : ''}
    <h3 class="panel-sub">${msg('lobby.players')}</h3>${view.players.map((p, i) => `<div class="lobby-seat"><span><span class="player-color" style="background:${colors[i]}"></span> ${esc(p.name)}${i === view.seat ? ` ${msg('lobby.you')}` : ''}</span><small>${p.connected ? msg('lobby.present') : msg('lobby.away')}</small></div>`).join('')}
    <p class="field-help">${!view.connected ? connectionNotice(view, 'lobby.offline') : view.host ? msg('lobby.ready') : msg('lobby.wait')}</p>
    <p class="field-error" id="form-error" role="alert"></p><div class="step-actions">${view.host ? `<button class="primary" data-do="start-room" ${!view.connected || view.players.length < 2 ? 'disabled' : ''}>${msg('action.start')}</button>` : ''}${view.terminal ? '' : show(msg('room.leave'), 'leave-room', 'quiet')}</div>${roomRecovery(view)}`
  );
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
