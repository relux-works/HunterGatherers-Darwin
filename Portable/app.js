import { seasons, seasonName, primeSeason, indexSeasonalTiles, atelierTile, seasonalAnchors, seasonWildlife, tokenPath } from './visuals/atelier.js';
import { loadPaintedClues, paintedFamily } from './visuals/painted-clues.js';
import './pwa-status.js';
import { configureDiagnostics } from './diagnostics.js';
import { countLabel, localizePage, setLanguage, t as msg } from './locale.js';
import {
  createGame,
  applyMove,
  legalPlacements,
  legalActions,
  exportGame,
  restoreGame
} from './engine/index.js';
import { RoomClient } from './net/client.js';
import { TableTalk } from './table-talk.js';
import { BoardView } from './board-view.js';
import { frontier, roleIcon, roleName } from './placement-ui.js';
import {
  colors,
  icon,
  fillIcons,
  paintPack,
  tileArtwork,
  northernPreview,
  drawRotated,
  rotatedAnchor
} from './visuals/art.js';
import { classicSkins, classicTile } from './visuals/classic-skins.js';
import { loadNorthernPreview, northernTile } from './visuals/tile-images.js';
import {
  esc,
  modeName,
  panel,
  closePanel,
  guide,
  settings,
  credits,
  licenseNotice,
  roomPersistence,
  roomRecovery,
  connectionNotice,
  setup,
  lobby as renderLobby,
  confirmPanel
} from './panels.js';

const $ = (selector) => document.querySelector(selector);
const SAVE = 'tundra.local.v1',
  PREF = 'tundra.preferences.v1';
function read(key) {
  try {
    return localStorage.getItem(key);
  } catch {
    return null;
  }
}
function write(key, value) {
  try {
    localStorage.setItem(key, value);
    return true;
  } catch {
    return false;
  }
}
function preferences() {
  try {
    return JSON.parse(read(PREF) || '{}') || {};
  } catch {
    return {};
  }
}
const storedPreferences = preferences();
const prefs = {
  mode: 'tundra-clans',
  tilt: false,
  hints: true,
  endpoint: '',
  skin: 'woodcut',
  classicDeck: 'new-horizons',
  earlySkin: storedPreferences.classicDeck === 'ancient-trails' && storedPreferences.skin === 'trail-map'
    ? 'trail-map' : 'first-light',
  ...storedPreferences
};
setLanguage(prefs.language, navigator.languages || [navigator.language]);
localizePage();
const roots = { local: $('#home-screen'), game: $('#game-screen') };
const offlineHome = document.createComment('offline indicator');
$('#offline').before(offlineHome);
const clanKeys = ['clan.cedar', 'clan.willow', 'clan.larch', 'clan.juniper', 'clan.alder'];
const form = {
  tab: 'local',
  roomTab: 'host',
  name: '',
  names: clanKeys.map(msg),
  count: 2,
  code: '',
  endpoint: prefs.endpoint || '',
  deck: prefs.classicDeck
};
let firstLightAnchors;
let tiles,
  definitions,
  local,
  room,
  client,
  board,
  active = null,
  modal = null,
  startupInvite = '',
  preview = null,
  action = null,
  rotation = 0;
const catalogs = new Map();
let localDeck = 'new-horizons';
let saved = read(SAVE),
  localConfirmation = null,
  saveError = '',
  pending = false,
  transition = '',
  toastTimer,
  loadError = '';
let turnGeneration = 0,
  renderedGame = null,
  freeCells = new Map();
let choices = [],
  actions = [],
  game = null,
  lastScreen = 'home';
let savedMarkup;
const tableTalk = new TableTalk((position) => {
  if (!room?.game) return;
  openOnline();
  board?.focusPin(position);
}, coords);
configureDiagnostics(() => ({
  game: active === 'online' ? room?.game : local,
  deck: active === 'online' ? 'new-horizons' : localDeck,
  active,
  room,
  local,
  stored: read(SAVE),
  browserOnline: navigator.onLine
}));
const roles = {
  gatherer: 'role.gatherer',
  hunter: 'role.hunter',
  fisher: 'role.fisher',
  hut: 'role.hut',
  recall: 'role.recall',
  pass: 'role.pass'
};
const reasons = {
  forest: 'terrain.forest',
  river: 'terrain.river',
  'hunting-trap': 'score.trap',
  logboat: 'special.logboat',
  'water-system': 'score.water',
  grassland: 'score.hunt',
  'winter-camp': 'score.camp'
};
const control = (cmd, body, cls = 'secondary', disabled = false) =>
  '<button type="button" class="' +
  cls +
  '" data-do="' +
  cmd +
  '" ' +
  (disabled ? 'disabled' : '') +
  '>' +
  body +
  '</button>';
function toast(text) {
  clearTimeout(toastTimer);
  $('#notice').textContent = text;
  toastTimer = setTimeout(() => {
    $('#notice').textContent = '';
  }, 4400);
}
function persistPrefs() {
  if (!write(PREF, JSON.stringify(prefs))) toast(msg('error.preferences'));
}
function setMode(mode) {
  prefs.mode = mode === 'hg-classic' ? 'hg-classic' : 'tundra-clans';
  document
    .querySelectorAll('[data-pack]')
    .forEach((x) => x.setAttribute('aria-pressed', String(x.dataset.pack === prefs.mode)));
}
function dismiss() {
  startupInvite = '';
  localConfirmation = null;
  modal = null;
  closePanel();
}
function tell(message) {
  const target = $('#form-error');
  if (target && $('#panel').open) target.textContent = message;
  else toast(message);
}
const networkErrors = [
  [/restored an earlier confirmed board/i, 'room.restoredCheckpoint'],
  [/online play needs browser storage/i, 'room.noStorage'],
  [/six.character|room code/i, 'error.code'],
  [/room has closed/i, 'room.closed'],
  [/room not found|unknown room/i, 'error.notFound'],
  [/all rooms are occupied/i, 'room.max'],
  [/reconnect to the room before leaving/i, 'room.leaveOffline'],
  [/full|started|in progress/i, 'error.full'],
  [/name/i, 'error.name'],
  [/https|address|url/i, 'error.endpoint'],
  [/original seat|seat is no longer|seat has left/i, 'room.credentials'],
  [/origin not enabled/i, 'room.origin'],
  [/too many/i, 'room.rate'],
  [/only the host/i, 'room.hostOnly'],
  [/leave your current room/i, 'room.seated'],
  [/illegal move/i, 'room.illegal'],
  [/previous move|busy/i, 'error.busy'],
  [/turn/i, 'error.turn'],
  [/reconnect/i, 'room.reconnect'],
  [/stale|revision|changed/i, 'error.changed']
];
function networkMessage(e) {
  return msg(networkErrors.find(([pattern]) => pattern.test(e.message))?.[1] || 'error.connection');
}
function makeClient(endpoint) {
  return new RoomClient({
    endpoint: endpoint || undefined,
    tiles,
    onError: (e) => {
      if ((active === 'online' || modal === 'lobby') && room?.connected) tell(networkMessage(e));
    },
    onChange: (view) => {
      room = view;
      tableTalk.update(client, view);
      if (!view) {
        if (active === 'online' || modal === 'lobby') home();
        refreshSaved();
        return;
      }
      if (modal === 'lobby') {
        if (view.game) openOnline();
        else lobby(view);
      } else if (active === 'online' && view.game) mountGame();
      refreshSaved();
      tableTalk.render();
    }
  });
}
function refreshSaved() {
  const rows = [];
  if (local) {
    const title = local.phase === 'finished' ? msg('save.finished') : msg('save.resume');
    rows.push(
      '<div class="save-row"><span class="save-title">' +
        icon('tiles') +
        '<strong>' +
        title +
        '</strong><small>' +
        esc(modeName(local.mode)) +
        ' · ' +
        countLabel(local.board.length, 'tiles') +
        '</small></span>' +
        control('resume', `${msg('action.open')} ` + icon('arrow')) +
        '</div>'
    );
  }
  if (saveError)
    rows.push(
      '<div class="save-row"><span class="save-title">' +
        esc(msg(saveError)) +
        '</span>' +
        control('forget', msg('save.delete'), 'quiet') +
        '</div>'
    );
  if (room)
    rows.push(
      '<div class="save-row"><span class="save-title">' +
        icon('network') +
        `<strong>${msg('room.name')} ` +
        esc(room.code) +
        '</strong><small>' +
        (room.connected ? msg('room.online') : msg('room.last')) +
        '</small></span>' +
        control('room', `${msg('action.open')} ` + icon('arrow')) +
        '</div>'
    );
  const area = $('#saved-area');
  const markup = rows.join('');
  if (markup === savedMarkup) return;
  savedMarkup = markup;
  const previous = area.contains(document.activeElement) && document.activeElement.dataset.do;
  area.innerHTML = markup;
  area.hidden = !rows.length;
  if (previous) {
    const next = [...area.querySelectorAll('button')].find(
      (button) => button.dataset.do === previous
    );
    (next || roots.local.querySelector('[data-do="setup"]')).focus({ preventScroll: true });
  }
}
function home() {
  const priorMode = active;
  const leavingBoard =
    lastScreen === 'game' &&
    (document.activeElement === document.body ||
      roots.game.contains(document.activeElement) ||
      $('#panel').contains(document.activeElement));
  tableTalk.camp();
  dismiss();
  board?.destroy();
  board = null;
  active = null;
  game = null;
  transition = '';
  roots.game.hidden = true;
  roots.local.hidden = false;
  offlineHome.after($('#offline'));
  roots.game.textContent = '';
  $('#nav-home').classList.add('active');
  document.title = 'Tundra Clans';
  refreshSaved();
  if (lastScreen !== 'home') scrollTo(0, 0);
  lastScreen = 'home';
  document.body.classList.remove('game-open');
  if (leavingBoard) {
    const resume = $('#saved-area').querySelector(
      priorMode === 'online' ? '[data-do="room"]' : '[data-do="resume"]'
    );
    (resume || roots.local.querySelector('[data-do="setup"]')).focus();
  }
}
function showSetup() {
  const waiting = modal === 'setup-loading' && $('#panel').open;
  if (loadError || !tiles) {
    if (waiting && !loadError) return;
    modal = loadError ? 'setup-error' : 'setup-loading';
    const retry = loadError
      ? '<div class="step-actions">' + control('retry-tiles', msg('action.retry'), 'primary') + '</div>'
      : '';
    panel(
      msg(loadError ? 'data.title' : 'setup.new'),
      '<p role="status">' + esc(msg(loadError || 'data.loading')) + '</p>' + retry,
      loadError ? '[data-do="retry-tiles"]' : '[data-do="close"]'
    );
    return;
  }
  modal = 'setup';
  setup(form, prefs.mode, !!local || !!saveError, !!room);
  if (waiting) $('#panel-title').focus();
}
function syncForm() {
  const f = $('#setup-form');
  if (!f) return;
  const values = new FormData(f);
  for (let i = 0; i < 5; i++) if (values.has('p' + i)) form.names[i] = String(values.get('p' + i));
  if (values.has('name')) form.name = String(values.get('name'));
  if (values.has('code')) form.code = String(values.get('code')).trim().toUpperCase();
  if (values.has('endpoint')) form.endpoint = String(values.get('endpoint')).trim();
  if (values.has('count')) form.count = Number(values.get('count'));
  if (values.has('deck')) form.deck = String(values.get('deck'));
}
// A missing record is a real state. Only undefined means the browser denied a read.
function durableSave() {
  try { return localStorage.getItem(SAVE); } catch { return undefined; }
}
function adoptLocal(value) {
  saved = value;
  local = null;
  saveError = '';
  if (value !== null) {
    try { local = restoreLocal(value); } catch { saveError = 'error.record'; }
  }
}
function refreshLocal(value, interrupted) {
  if (interrupted) dismiss();
  adoptLocal(value);
  if (active === 'local') {
    if (local) mountGame();
    else home();
  }
  refreshSaved();
  if (interrupted) {
    if (!active) {
      const row = $('#saved-area [data-do="resume"], #saved-area [data-do="forget"]');
      (row || roots.local.querySelector('[data-do="setup"]')).focus({preventScroll:true});
    }
    toast(msg('notice.saveChanged'));
  }
}
function confirmLocal(action, title, body, label) {
  const current = durableSave();
  if (current !== undefined && current !== saved) {
    refreshLocal(current, true);
    return;
  }
  localConfirmation = { action, value: saved };
  modal = 'confirm';
  confirmPanel(title, body, action, label);
}
function saveLocal(state, expected, deck) {
  const serialized = JSON.stringify({ ...exportGame(state), deck });
  const current = durableSave();
  if (current !== undefined && current !== expected) {
    refreshLocal(current, true);
    return false;
  }
  if (current !== undefined && write(SAVE, serialized)) {
    saved = serialized;
    saveError = '';
  } else {
    toast(msg('error.save'));
  }
  return true;
}
function restoreLocal(serialized) {
  if (serialized.length > 128000) throw Error(msg('error.size'));
  const record = JSON.parse(serialized);
  const deck = record.deck || 'new-horizons';
  const catalog = catalogs.get(deck);
  if (!catalog) throw Error(msg('error.deck'));
  const state = restoreGame(record, catalog.doc);
  localDeck = deck;
  return state;
}
function activeDeck() {
  return active === 'online' ? 'new-horizons' : active === 'local' ? localDeck : prefs.classicDeck;
}
function artMode() {
  return game?.mode || (active === 'online' && room?.mode) || prefs.mode;
}
function artDeck() {
  return active || artMode() === 'hg-classic' ? activeDeck() : 'new-horizons';
}
function skinChoices(deck) {
  if (deck === 'ancient-trails') return classicSkins(deck);
  const originals =
    artMode() === 'tundra-clans'
      ? [{ id: 'northern', name: msg('skin.northern') }]
      : classicSkins(deck);
  return originals.concat(seasons.map((id) => ({ id, name: seasonName(id) })));
}
function archiveSkin() {
  return classicSkins('new-horizons').some((s) => s.id === prefs.skin) ? prefs.skin : 'woodcut';
}
function selectedSkin(deck) {
  if (deck === 'ancient-trails')
    return prefs.earlySkin === 'trail-map' ? 'trail-map' : 'first-light';
  if (artMode() === 'tundra-clans')
    return seasons.includes(prefs.tundraSkin) ? prefs.tundraSkin : 'northern';
  return seasons.includes(prefs.classicSeason) ? prefs.classicSeason : archiveSkin();
}
function selectedSeason() {
  const skin = selectedSkin(artDeck());
  return seasons.includes(skin) ? skin : null;
}
function roleMarkup(role, tileID = game?.board[game.board.length - 1]?.id) {
  const season = board?.presentedSeason;
  const activeArt = season && tileID && board.seasonalTiles.has(tileID);
  const src = activeArt && tokenPath(season, role, game?.current);
  return src
    ? '<img class="play-glyph" data-figure="' + role + '" alt="" src="' + src + '">'
    : roleIcon(role);
}

function displayAnchors() {
  return game?.mode === 'hg-classic' && activeDeck() === 'ancient-trails' && selectedSkin('ancient-trails') === 'first-light'
    ? firstLightAnchors : undefined;
}
function showSettings() {
  const deck = artDeck();
  modal = 'settings';
  settings(prefs, skinChoices(deck), selectedSkin(deck), deck, artMode());
  drawTrailPreview(deck);
}
function drawTrailPreview(deck) {
  const preview = $('#panel canvas[data-trail-preview]');
  const def = catalogs.get(deck)?.definitions.get('REG_RIVER_CURVE_NW_FOREST_ES_MENHIR_DEER_01');
  if (preview && def)
    preview.getContext('2d').drawImage(classicTile(def, { skin: 'trail-map' }), 0, 0, 96, 96);
}

let handPaint, rolePaint;
function currentRolePaint() {
  const id = game?.board[game.board.length - 1]?.id;
  return board?.seasonalTiles.has(id) ? board.presentedSeason : null;
}
function drawHand() {
  const hand = $('#hand');
  if (!hand || !game || !definitions?.has(game.hand)) {
    handPaint = null;
    return;
  }
  const image = artwork(definitions.get(game.hand), hand.clientWidth * (devicePixelRatio || 1));
  if (handPaint?.canvas === hand && handPaint.image === image && handPaint.rotation === rotation) return;
  handPaint = { canvas: hand, image, rotation, id: game.hand };
  const c = hand.getContext('2d');
  c.clearRect(0, 0, hand.width, hand.height);
  drawRotated(c, image, 0, 0, hand.width, rotation);
}
function artReady() {
  board?.invalidate();
}
function artFrame() {
  if (game?.phase === 'action' && rolePaint !== currentRolePaint()) updateHUD();
  else drawHand();
}
function artwork(def, pixelSize, limit) {
  const season = board?.presentedSeason;
  if (season) {
    const layer = atelierTile(season, def, pixelSize, artReady, limit);
    if (layer) return layer;
  }
  return game?.mode === 'hg-classic'
    ? classicTile(def, {
        deck: activeDeck(),
        skin:
          activeDeck() === 'ancient-trails' && !firstLightAnchors
            ? 'trail-map'
            : selectedSeason()
              ? archiveSkin()
              : selectedSkin(activeDeck()),
        pixelSize,
        onReady: artReady
      })
    : northernTile(def, pixelSize, artReady, northernPreview, tileArtwork);
}

function startLocal(expected = saved) {
  try {
    const players = form.names.slice(0, form.count).map((x) => x.trim());
    if (players.some((x) => !x)) throw Error(msg('error.names'));
    const deck = prefs.mode === 'hg-classic' ? form.deck : 'new-horizons';
    const catalog = catalogs.get(deck);
    if (!catalog) throw Error(msg('error.install'));
    const next = createGame({
      mode: prefs.mode,
      players,
      seed: crypto.getRandomValues(new Uint32Array(1))[0],
      tiles: catalog.doc
    });
    if (!saveLocal(next, expected, deck)) return;
    local = next;
    localDeck = deck;
    if (prefs.mode === 'hg-classic') {
      prefs.classicDeck = deck;
      persistPrefs();
    }
    openLocal();
  } catch (e) {
    tell(e.message);
  }
}
function openLocal() {
  if (!local) return;
  dismiss();
  active = 'local';
  transition = '';
  mountGame(true);
}
function lobby(view) {
  if (renderLobby(view, client?.requestBusy === true)) tableTalk.render();
}
function openOnline() {
  if (!room) return;
  dismiss();
  if (room.game) {
    active = 'online';
    transition = '';
    mountGame(true);
  } else {
    modal = 'lobby';
    lobby(room);
  }
}
async function newRoom() {
  if (!form.name.trim()) {
    tell(msg('error.clan'));
    return;
  }
  const submit = $('#setup-form button[type=submit]');
  if (submit) submit.disabled = true;
  try {
    client?.disconnect();
    client = makeClient(form.endpoint);
    prefs.endpoint = form.endpoint;
    persistPrefs();
    if (form.roomTab === 'host') await client.host({ mode: prefs.mode, name: form.name.trim() });
    else await client.join({ code: form.code, name: form.name.trim() });
    openOnline();
  } catch (e) {
    tell(networkMessage(e));
  } finally {
    if (submit?.isConnected) submit.disabled = false;
  }
}
const ownTurn = () => active === 'local' || (room?.connected && room.seat === game?.current);
function tileName(id) {
  const t = definitions?.get(id);
  if (!t) return '';
  if (t.deck === 'START') return msg('tile.start');
  if (t.deck === 'MENHIR') return msg('tile.menhir');
  return msg('tile.land');
}
function coords(p) {
  return '(' + p.x + ', ' + -p.y + ')';
}
function validPreview() {
  return (
    !!preview &&
    choices.some((p) => p.x === preview.x && p.y === preview.y && p.rotation === preview.rotation)
  );
}
function locationChoices() {
  const seen = new Set();
  return choices.filter((p) => {
    const key = p.x + ',' + p.y;
    if (seen.has(key)) return false;
    seen.add(key);
    return true;
  });
}
function chooseCell(x, y, angle = rotation, stamp = turnGeneration, reveal = false) {
  if (
    stamp !== turnGeneration ||
    !ownTurn() ||
    pending ||
    game?.phase !== 'place' ||
    !Number.isInteger(angle) ||
    angle < 0 ||
    angle > 3 ||
    !freeCells.has(x + ',' + y)
  )
    return false;
  preview = { x, y, rotation: angle };
  rotation = angle;
  if (reveal) board?.reveal(preview);
  updateHUD();
  return true;
}
function selectAction(id, reveal = true) {
  if (!ownTurn() || pending || game?.phase !== 'action' || !actions.some((a) => a.id === id))
    return;
  action = id;
  if (reveal) board?.reveal(actions.find((a) => a.id === id && a.anchor));
  updateHUD();
}
function step(dir) {
  if (!ownTurn() || pending) return;
  if (game.phase === 'action') {
    const i = actions.findIndex((a) => a.id === action);
    selectAction(actions[(i + dir + actions.length) % actions.length]?.id);
    return;
  }
  const all = locationChoices();
  const sameAngle = choices.filter((p) => p.rotation === rotation);
  const locations = sameAngle.length ? sameAngle : all;
  if (!locations.length) return;
  const i = locations.findIndex((p) => preview && p.x === preview.x && p.y === preview.y);
  const p = locations[(i + dir + locations.length) % locations.length];
  chooseCell(p.x, p.y, rotation, turnGeneration, true);
}
function rotate(delta = 1) {
  if (game?.phase !== 'place' || !ownTurn() || pending) return;
  rotation = (rotation + delta + 4) % 4;
  if (preview) preview = { ...preview, rotation };
  updateHUD();
}
function pick(x, y, world) {
  if (!game || pending) return;
  const t = game.board.find((t) => t.x === x && t.y === y);
  if (!ownTurn() || game.phase === 'finished') {
    if (t) inspectTile(t);
    return;
  }
  if (game.phase === 'place') {
    if (!chooseCell(x, y) && t) inspectTile(t);
    return;
  }
  if (game.phase !== 'action' || !t) return;
  const choose = actions
    .filter((a) => a.anchor && a.x === x && a.y === y)
    .map((a) => {
      const positions = board?.seasonalTiles.has(t.id) ? seasonalAnchors(t.id) : displayAnchors()?.[t.id];
      const p = rotatedAnchor(positions?.[a.connection] || a.anchor, t.rotation);
      return { a, d: Math.hypot(world.x - x - p.x, world.y - y - p.y) };
    })
    .sort((a, b) => a.d - b.d);
  if (choose.length && choose[0].d < 0.33) {
    const same = choose.filter((a) => Math.abs(a.d - choose[0].d) < 0.005);
    const i = same.findIndex((s) => s.a.id === action);
    selectAction(same[(i + 1) % same.length].a.id);
  } else inspectTile(t);
}
const features = {
  FOREST: 'terrain.forest',
  GRASSLAND: 'terrain.meadow',
  RIVER_SEGMENT: 'terrain.arm',
  LAKE: 'terrain.lake'
};
const animals = {
  MAMMOTH: 'animal.mammoth',
  DEER: 'animal.deer',
  AUROCHS: 'animal.aurochs',
  TIGER: 'animal.tiger'
};
const specials = {
  PIT_TRAP: 'special.pit',
  HUNTING_TRAP: 'special.trap',
  WILDFIRE: 'special.fire',
  LOGBOAT: 'special.logboat',
  RAFT: 'special.raft',
  SHAMAN: 'special.shaman'
};
function inspectTile(t) {
  const def = definitions.get(t.id);
  if (!def) return;
  const list = def.connections
    .map((c) => {
      const assets = c.assets || {}, season = (board?.seasonalTiles.has(def.id) ||
        (handPaint?.id === def.id && paintedFamily(handPaint.image) === board?.presentedSeason)) && board?.presentedSeason,
        names = (assets.animals || []).map((a) => season && animals[a] ? seasonWildlife(season,a.toLowerCase()) : animals[a] ? msg(animals[a]) : a);
      if (assets.fish) names.push((season ? seasonWildlife(season,def.has_lake ? 'fish' : 'riverfish')+' ×' : msg('asset.fish')) + ' ' + assets.fish);
      if (assets.mushrooms) names.push(`${msg('asset.mushrooms')} ` + assets.mushrooms);
      if (assets.menhir) names.push(msg('asset.menhir'));
      return (
        '<li><strong>' +
        esc(features[c.type] ? msg(features[c.type]) : c.type) +
        '</strong>' +
        (names.length ? ' · ' + esc(names.join(', ')) : '') +
        '</li>'
      );
    })
    .join('');
  modal = 'tile';
  panel(
    tileName(t.id),
    `<p class="panel-lead">${msg('board.square')} ` +
      coords(t) +
      (specials[def.special] ? ' · ' + msg(specials[def.special]) : '') +
      '</p><ul class="guide-list">' +
      list +
      '</ul>' +
      (t.occupant
        ? '<p>' +
          esc(msg(roles[t.occupant.role])) +
          ' · ' +
          esc(game.players[t.occupant.player].name) +
          '</p>'
        : '') +
      (active === 'online' &&
      room?.tableId &&
      game.board.some((tile) => tile.x === t.x && tile.y === t.y && tile.id === t.id)
        ? '<button type="button" class="talk-launch" data-room-pin="' +
          t.x +
          ',' +
          t.y +
          '">' +
          msg('table.pin') +
          '</button>'
        : '')
  );
}
function boardLayout() {
  roots.game.innerHTML = `<div class="game-head"><div class="game-heading">${control('home', icon('camp'), 'icon-btn game-return')}<div><h1 class="game-title" id="table-name"></h1><div class="table-context"><span id="table-meta" class="subtle"></span><span class="game-offline-slot"></span></div></div></div><div class="board-tools">${active === 'online' && room?.tableId ? '<button type="button" class="talk-launch" data-table-open>' + msg('table.open') + ' <span data-table-badge hidden></span></button>' : ''}${control('guide', icon('book'), 'icon-btn')}${control('game-menu', icon('menu'), 'icon-btn')}</div></div>
    <div id="connection-state"></div><div class="game-layout"><div class="board-wrap"><canvas id="board" class="board-canvas" tabindex="0" data-i18n-aria-label="board.access" aria-label="${msg('board.access')}"></canvas><div class="board-caption" id="board-caption"></div><div class="camera-tools">${control('zoom-out', icon('minus'), '')}${control('zoom-in', icon('plus'), '')}${control('fit', icon('fit'), '')}${control('show-active', icon('tiles'), '')}</div></div>
    <aside class="hud"><div id="turn-panel" class="hud-block" aria-live="polite"></div><div class="hud-block score-box"><h2 data-i18n="board.clans">${msg('board.clans')}</h2><div id="scores"></div></div></aside></div>`;
  $('.game-offline-slot').append($('#offline'));
  boardLabels();
  board = new BoardView($('#board'), definitions, {
    pick,
    rotate,
    confirm: commit,
    step,
    stage: chooseCell,
    selectRole: selectAction,
    clearRole: () => {
      action = null;
      updateHUD();
    },
    inspect: (p) => {
      const tile = game?.board.find((t) => t.x === p.x && t.y === p.y);
      if (tile) inspectTile(tile);
    },
    center: () => board?.centerAt(preview || game?.board[game.board.length - 1]),
    unstage: () => {
      if (!pending && ownTurn() && game?.phase === 'place') {
        preview = null;
        updateHUD();
      }
    }
  });
}
function boardLabels() {
  for (const [cmd, label] of Object.entries({
    home: msg('action.camp'),
    guide: msg('action.guide'),
    'game-menu': msg('action.menu'),
    'zoom-out': msg('board.zoomOut'),
    'zoom-in': msg('board.zoomIn'),
    fit: msg('board.fit'),
    'show-active': msg('tile.showActive')
  })) {
    const e = roots.game.querySelector('[data-do="' + cmd + '"]');
    e.setAttribute('aria-label', label);
    e.title = label;
  }
}
function mountGame(reset = false) {
  game = active === 'local' ? local : room?.game;
  if (!game) return;
  definitions = catalogs.get(activeDeck()).definitions;
  const token = JSON.stringify([
    active,
    game.seed,
    game.moves.length,
    game.phase,
    game.current,
    game.hand,
    active === 'online' ? [room.tableId, client?.epoch, room.seat, room.connected] : null
  ]);
  if (game !== renderedGame || token !== transition) {
    renderedGame = game;
    turnGeneration++;
    transition = token;
    preview = null;
    action = null;
    rotation = 0;
  }
  if (!board) {
    roots.local.hidden = true;
    roots.game.hidden = false;
    $('#nav-home').classList.remove('active');
    boardLayout();
    reset = true;
  }
  board.definitions = definitions;
  document.body.classList.add('game-open');
  const enteringBoard = lastScreen !== 'game';
  if (enteringBoard) scrollTo(0, 0);
  lastScreen = 'game';
  document.title = modeName(game.mode) + ` ${msg('board.page')}`;
  $('#table-name').textContent = modeName(game.mode);
  $('#table-meta').textContent =
    (active === 'online' ? `${msg('room.name')} ` + room.code : msg('board.local')) +
    ' · ' +
    countLabel(game.players.length, 'clans');
  $('#connection-state').innerHTML =
    active === 'online'
      ? (!room.connected
          ? `<div class="status-line" role="status">${connectionNotice(room, 'room.disconnected')}</div>`
          : '') + roomPersistence(room)
      : '';
  choices = ownTurn() ? legalPlacements(game) : [];
  actions = ownTurn() ? legalActions(game) : [];
  freeCells = game.phase === 'place' && ownTurn() ? frontier(game.board) : new Map();
  $('.game-layout').classList.toggle('game-finished', game.phase === 'finished');
  $('.score-box').hidden = game.phase === 'finished';
  $('#scores').innerHTML = game.players
    .map(
      (p, i) =>
        '<div class="score-row"><span class="player-color" style="background:' +
        colors[i] +
        '"></span><span>' +
        esc(p.name) +
        '</span><strong class="score-num">' +
        p.score +
        '</strong></div>'
    )
    .join('');
  updateHUD();
  if (reset) {
    board.fit();
    if (game.phase === 'action' && ownTurn()) board.expandForRoles();
  }
  if (enteringBoard && !document.querySelector('dialog[open]'))
    $('#board').focus({ preventScroll: true });
}
function finalStandings() {
  const ordered = game.players
    .map((player, seat) => ({ player, seat }))
    .sort((a, b) => b.player.score - a.player.score || a.seat - b.seat);
  let rank = 0;
  const rows = ordered.map(({ player, seat }, index) => {
    if (!index || ordered[index - 1].player.score !== player.score) rank = index + 1;
    return '<tr><td>' + rank + '</td><th scope="row"><span class="player-color" style="background:' +
      colors[seat] + '"></span>' + esc(player.name) + '</th><td>' + player.score + '</td></tr>';
  }).join('');
  return '<table class="standings"><caption class="speech-only">' + msg('turn.results') +
    '</caption><thead><tr><th scope="col">' + msg('end.rank') + '</th><th scope="col">' +
    msg('end.clan') + '</th><th scope="col">' + msg('end.points') +
    '</th></tr></thead><tbody>' + rows + '</tbody></table>';
}

function finalAwards(events) {
  const grouped = new Map();
  for (const event of events) {
    if (event.points <= 0 || !event.players?.length) continue;
    if (!grouped.has(event.reason)) grouped.set(event.reason, new Map());
    const details = grouped.get(event.reason);
    const seats = event.players.join(',');
    if (!details.has(seats)) details.set(seats, { players: event.players, awards: [] });
    details.get(seats).awards.push('+' + event.points);
  }
  if (!grouped.size) return '';
  const sections = [...grouped].map(([reason, details]) => {
    const label = reasons[reason] ? msg(reasons[reason]) : msg('end.award');
    const awards = [...details.values()].map(({ players, awards }) => {
      const names = players.map(seat => game.players[seat].name).join(', ');
      return '<dd>' + esc(names) + ' <span>' + awards.join(', ') + '</span></dd>';
    }).join('');
    return '<div><dt>' + esc(label) + '</dt>' + awards + '</div>';
  }).join('');
  const open = $('#turn-panel .final-awards')?.open ? ' open' : '';
  return '<details class="final-awards"' + open + '><summary>' + msg('end.lastAwards') +
    '</summary><dl>' + sections + '</dl></details>';
}

function updateHUD() {
  rolePaint = currentRolePaint();
  if (!board || !game) return;
  const current = game.players[game.current];
  const isMine = ownTurn();
  const controlsDisabled = !isMine || pending;
  const boardLabel =
    controlsDisabled || game.phase === 'finished'
      ? 'board.browse'
      : game.phase === 'action'
        ? 'board.chooseRole'
        : 'board.access';
  const canvas = $('#board');
  canvas.dataset.i18nAriaLabel = boardLabel;
  canvas.setAttribute('aria-label', msg(boardLabel));
  const label =
    active === 'online' && isMine
      ? msg('turn.yours')
      : game.phase === 'finished'
        ? msg('turn.results')
        : msg('turn.clan');
  let html =
    '<div class="hud-note">' +
    label +
    '</div><div class="turn-label"><span class="player-color" style="background:' +
    colors[game.current] +
    '"></span>' +
    esc(current.name) +
    '</div>';
  if (game.phase === 'finished') {
    const winners = game.winners.map((i) => game.players[i].name).join(', ');
    html =
      `<div class="hud-note">${msg('end.valley')}</div><h2 class="result-title">` +
      (game.winners.length > 1 ? msg('end.tie') : msg('end.win')) +
      ' · ' +
      esc(winners) +
      '</h2>' + finalStandings() + finalAwards(game.events || []) +
      control('home', msg('action.camp'), 'primary');
  } else if (!isMine) {
    html +=
      '<p class="help-inline">' + (!room?.connected ? msg('room.wait') : msg('turn.wait')) + '</p>';
  } else if (game.phase === 'place') {
    html +=
      '<div class="hand-row"><div class="hand-rig">' +
      '<button class="hand-rotate" type="button" data-do="rotate-left" aria-label="' +
      msg('tile.left') +
      '" title="' +
      msg('tile.left') +
      '">' +
      roleIcon('left') +
      '</button>' +
      '<button type="button" data-do="inspect-hand" class="tile-zoom" aria-label="' +
      msg('tile.inspect') +
      '"><canvas class="hand-tile" id="hand" width="320" height="320"></canvas></button>' +
      '<button class="hand-rotate" type="button" data-do="rotate" aria-label="' +
      msg('tile.right') +
      '" title="' +
      msg('tile.right') +
      '">' +
      roleIcon('right') +
      '</button></div>' +
      '<div class="hand-meta"><strong>' +
      esc(tileName(game.hand)) +
      '</strong><div class="hud-note">' +
      msg('turn.remaining') +
      ' ' +
      game.remaining +
      '</div></div></div>';
    if (prefs.hints) html += '<p class="help-inline">' + msg('tile.dragHint') + '</p>';
    html +=
      '<div class="step-actions">' +
      control('step', msg('action.step'), 'quiet', controlsDisabled) +
      '</div>';
    if (preview)
      html +=
        '<p class="hud-note" data-draft-state="' +
        (validPreview() ? 'fits' : 'mismatch') +
        '">' +
        (validPreview()
          ? msg('tile.fits')
          : choices.some((p) => p.x === preview.x && p.y === preview.y)
            ? msg('turn.mismatch')
            : msg('tile.neverFits')) +
        '<span class="speech-only"> ' +
        msg('tile.position') +
        ' ' +
        coords(preview) +
        ' · ' +
        rotation * 90 +
        '°</span></p>';
  } else {
    html +=
      `<div class="hud-note">${msg('turn.figures')} ` +
      current.meeples +
      ` ${msg('turn.huts')} ` +
      current.huts +
      '</div>';
    if (prefs.hints) html += `<p class="help-inline">${msg('turn.actionHint')}</p>`;
    html +=
      '<div class="action-tags">' +
      [...new Set(actions.map((a) => a.role))]
        .map((role) => {
          const matches = actions.filter((a) => a.role === role),
            single = matches.length === 1;
          const chosen =
            matches.some((a) => a.id === action) || (!action && board?.controls.filter === role);
          const attr = single
            ? 'data-action="' + esc(matches[0].id) + '"'
            : 'data-role-group="' + esc(role) + '"';
          return (
            '<button type="button" class="option" ' +
            attr +
            ' aria-pressed="' +
            chosen +
            '" ' +
            (controlsDisabled ? 'disabled' : '') +
            '>' +
            roleMarkup(role) +
            esc(roleName(role)) +
            '</button>'
          );
        })
        .join('') +
      '</div>';
  }
  if (game.phase !== 'finished' && game.events?.length)
    html +=
      '<p class="hud-note">' +
      game.events
        .filter((e) => e.points > 0)
        .map(
          (e) =>
            esc((e.players || []).map((i) => game.players[i]?.name).join(', ')) +
            ' +' +
            e.points +
            (reasons[e.reason] ? ' · ' + msg(reasons[e.reason]) : '')
        )
        .join('<br>') +
      '</p>';
  const focusElement = document.activeElement;
  const restoreAwards = focusElement?.matches('.final-awards summary');
  const restoreFocus = focusElement?.closest('#turn-panel') && {
    cmd: focusElement.dataset.do,
    id: focusElement.dataset.action,
    group: focusElement.dataset.roleGroup
  };
  $('#turn-panel').innerHTML = html;
  if (restoreAwards && $('#turn-panel .final-awards summary')) {
    $('#turn-panel .final-awards summary').focus({ preventScroll: true });
  } else if (restoreFocus) {
    const el = [...$('#turn-panel').querySelectorAll('button')].find(
      (e) =>
        (restoreFocus.id && e.dataset.action === restoreFocus.id) ||
        (restoreFocus.group && e.dataset.roleGroup === restoreFocus.group) ||
        (restoreFocus.cmd && e.dataset.do === restoreFocus.cmd)
    );
    const next =
      el && !el.disabled
        ? el
        : $(
            '#turn-panel [data-do="step"]:enabled, #turn-panel [data-role-group]:enabled, #turn-panel [data-action]:enabled, #turn-panel [data-do="home"]:enabled'
          ) || $('#board');
    next.focus({ preventScroll: true });
  }
  const hint = $('#board-caption');
  hint.textContent =
    game.phase === 'finished'
      ? msg('phase.final')
      : game.phase === 'action'
        ? msg('phase.action')
        : msg('phase.place');
  hint.hidden = !prefs.hints;
  board.update({
    game,
    placements: [...freeCells.values()],
    free: freeCells,
    rotation,
    stamp: turnGeneration,
    canPlace: isMine && !pending && game.phase === 'place',
    canAct: isMine && !pending && game.phase !== 'finished',
    locale: document.documentElement.lang,
    displayAnchors: displayAnchors(),
    season: selectedSeason(),
    roleMarkup,
    artReady,
    artFrame,
    actions,
    action,
    preview,
    valid: validPreview(),
    tilt: prefs.tilt,
    artwork
  });
}
async function commit() {
  if (pending || !game || !ownTurn()) return;
  const move =
    game.phase === 'place' && validPreview()
      ? { type: 'place', ...preview }
      : game.phase === 'action' && action
        ? { type: 'action', id: action }
        : null;
  if (!move) return;
  pending = true;
  try {
    if (active === 'online') {
      updateHUD();
      await client.move(move);
    } else {
      const next = applyMove(local, move);
      if (saveLocal(next, saved, localDeck)) local = next;
    }
  } catch (e) {
    tell(active === 'online' ? networkMessage(e) : msg('error.move'));
  } finally {
    pending = false;
    if (active) mountGame();
  }
}
function menu() {
  modal = 'game-menu';
  panel(
    msg('action.menu'),
    '<p class="panel-lead">' +
      esc(modeName(game.mode)) +
      (active === 'online' ? ` ${msg('board.room')} ` + esc(room.code) : ` ${msg('board.saved')}`) +
      '</p><div class="fields">' +
      control('close', msg('action.continue'), 'primary') +
      control('guide', icon('book') + msg('action.guide')) +
      control('settings', icon('settings') + msg('action.settings')) +
      (active === 'online' ? control('share', msg('room.share')) : '') +
      control('home', msg('action.home')) +
      (active === 'online' ? roomRecovery(room) : '') +
      '</div>'
  );
}
async function share(codeOnly) {
  const value = codeOnly ? room.code : room.invite;
  try {
    if (!codeOnly && navigator.share) {
      await navigator.share({
        title: 'Tundra Clans',
        text: `${msg('room.code')} ` + room.code,
        url: value
      });
      return;
    }
    if (!navigator.clipboard?.writeText) throw Error('unavailable');
    await navigator.clipboard.writeText(value);
    toast(codeOnly ? msg('notice.code') : msg('notice.link'));
  } catch (e) {
    if (e.name === 'AbortError') return;
    panel(
      msg('room.invite'),
      `<p>${msg('room.sendCode')} <strong>` +
        esc(room.code) +
        `</strong>.</p><label class="field">${msg('room.link')}<input type="text" readonly value="` +
        esc(value) +
        '"></label>'
    );
  }
}
document.addEventListener('click', async (e) => {
  const p = e.target.closest('[data-pack]');
  if (p) {
    setMode(p.dataset.pack);
    persistPrefs();
    return;
  }
  const t = e.target.closest('[data-setup-tab],[data-room-tab]');
  if (t) {
    syncForm();
    if (t.dataset.setupTab) form.tab = t.dataset.setupTab;
    if (t.dataset.roomTab) form.roomTab = t.dataset.roomTab;
    showSetup();
    return;
  }
  const roleGroup = e.target.closest('[data-role-group]');
  if (roleGroup) {
    board?.controls.filterRole(roleGroup.dataset.roleGroup, e.detail === 0);
    return;
  }
  const a = e.target.closest('[data-action]');
  if (a) {
    selectAction(a.dataset.action);
    return;
  }
  const el = e.target.closest('[data-do]');
  if (!el) return;
  e.preventDefault();
  if (el.dataset.do !== 'setup' && el.dataset.do !== 'retry-tiles') startupInvite = '';
  switch (el.dataset.do) {
    case 'home':
      home();
      break;
    case 'setup':
      if (tiles) startupInvite = '';
      showSetup();
      break;
    case 'guide':
      modal = 'guide';
      guide(game?.mode || prefs.mode, selectedSeason());
      break;
    case 'settings':
      showSettings();
      break;
    case 'credits':
      modal = 'credits';
      credits();
      break;
    case 'font-cormorant':
    case 'font-inter':
    case 'voice-notices':
      modal = 'font-notice';
      await licenseNotice(el.dataset.do);
      break;
    case 'close':
      dismiss();
      break;
    case 'resume':
      openLocal();
      break;
    case 'room':
      openOnline();
      break;
    case 'game-menu':
      menu();
      break;
    case 'replace-local':
      if (localConfirmation?.action === 'replace-local') startLocal(localConfirmation.value);
      break;
    case 'forget':
      confirmLocal('confirm-forget', msg('confirm.delete'), msg('confirm.deleteBody'), msg('action.delete'));
      break;
    case 'confirm-forget': {
      if (localConfirmation?.action !== 'confirm-forget') break;
      const current = durableSave();
      if (current === undefined) { tell(msg('error.delete')); break; }
      if (current !== localConfirmation.value) { refreshLocal(current, true); break; }
      try {
        localStorage.removeItem(SAVE);
        adoptLocal(null);
        home();
      } catch {
        tell(msg('error.delete'));
      }
      break;
    }
    case 'zoom-in':
      board?.zoom(1.25);
      break;
    case 'zoom-out':
      board?.zoom(0.8);
      break;
    case 'fit':
      board?.fit();
      break;
    case 'inspect-hand':
      if (game?.hand) {
        inspectTile({ id: game.hand, x: 0, y: 0 });
        $('#panel-content .panel-lead').textContent =
          msg('tile.hand') +
          (specials[definitions.get(game.hand)?.special]
            ? ' · ' + msg(specials[definitions.get(game.hand).special])
            : '');
      }
      break;
    case 'step':
      step(1);
      break;
    case 'confirm':
      await commit();
      break;
    case 'rotate-left':
      rotate(-1);
      break;
    case 'return-tile':
      if (ownTurn() && !pending && game?.phase === 'place') {
        preview = null;
        updateHUD();
      }
      break;
    case 'nearby-sites':
      board?.controls.showMenu(board.controls.openSite === 'all' ? null : 'all', true);
      break;
    case 'pass-here':
      if (
        ownTurn() &&
        !pending &&
        game?.phase === 'action' &&
        actions.some((a) => a.id === 'pass')
      ) {
        selectAction('pass', false);
        await commit();
      }
      break;
    case 'show-active':
      board?.centerAt(preview || game?.board[game.board.length - 1]);
      break;
    case 'rotate':
      rotate(1);
      break;
    case 'share':
      await share(false);
      break;
    case 'copy-code':
      await share(true);
      break;
    case 'start-room': {
      const current = client;
      const request = current.start();
      lobby(room);
      try {
        await request;
      } catch (err) {
        if (client === current && modal === 'lobby') tell(networkMessage(err));
      } finally {
        if (client === current && modal === 'lobby' && room) lobby(room);
      }
      break;
    }
    case 'forget-room':
      modal = 'confirm';
      confirmPanel(
        msg('room.confirmForget'),
        msg(room?.phase === 'finished' ? 'room.forgetBody' : 'room.forgetActive'),
        'confirm-forget-room',
        msg('room.forgetDevice')
      );
      break;
    case 'confirm-forget-room':
      try {
        client.forgetLocal();
        home();
      } catch (err) {
        tell(networkMessage(err));
      }
      break;
    case 'leave-room':
      if (room?.phase === 'playing') {
        home();
        break;
      }
      modal = 'confirm';
      confirmPanel(
        msg('confirm.leave'),
        room?.phase === 'lobby' ? msg('confirm.leaveLobby') : msg('room.forgetBody'),
        'confirm-leave',
        msg('action.leave')
      );
      break;
    case 'confirm-leave':
      if (room?.phase === 'playing') {
        home();
        break;
      }
      el.disabled = true;
      try {
        await client.leave();
        room = null;
        home();
      } catch (err) {
        if (room?.phase === 'lobby') {
          modal = 'lobby';
          lobby(room);
        }
        if (el.isConnected) el.disabled = false;
        tell(networkMessage(err));
      }
      break;
    case 'retry-tiles':
      if (modal === 'setup-error') {
        loadError = '';
        showSetup();
        void bootstrap();
      }
      break;
  }
});
document.addEventListener('change', (e) => {
  if (e.target.name === 'count') {
    syncForm();
    showSetup();
    return;
  }
  if (e.target.id === 'pref-language') {
    const oldNames = clanKeys.map(msg);
    prefs.language = setLanguage(e.target.value);
    form.names = form.names.map((name, i) => (name === oldNames[i] ? msg(clanKeys[i]) : name));
    localizePage();
    persistPrefs();
    if (board) {
      boardLabels();
      mountGame();
    }
    refreshSaved();
    showSettings();
    $('#pref-language')?.focus();
    return;
  }
  if (e.target.id === 'pref-skin' || e.target.name === 'pref-look') {
    const deck = artDeck();
    if (!skinChoices(deck).some(s=>s.id===e.target.value)) return;
    if (deck === 'ancient-trails') prefs.earlySkin = e.target.value;
    else if (artMode() === 'tundra-clans') prefs.tundraSkin = e.target.value;
    else if (seasons.includes(e.target.value)) prefs.classicSeason = e.target.value;
    else {
      delete prefs.classicSeason;
      prefs.skin = e.target.value;
    }
    primeSeason(selectedSeason(), artReady);
    persistPrefs();
    if (board) updateHUD();
    return;
  }
  if (e.target.id === 'pref-tilt' || e.target.id === 'pref-hints') {
    prefs[e.target.id === 'pref-tilt' ? 'tilt' : 'hints'] = e.target.checked;
    persistPrefs();
    if (board) updateHUD();
  }
});
document.addEventListener('submit', async (e) => {
  if (e.target.id !== 'setup-form') return;
  e.preventDefault();
  syncForm();
  if (form.tab === 'online') {
    await newRoom();
    return;
  }
  if (local || saveError) {
    confirmLocal('replace-local', msg('confirm.new'), msg('confirm.newBody'), msg('action.new'));
  } else startLocal();
});
$('#panel').addEventListener('cancel', () => {
  startupInvite = '';
  localConfirmation = null;
  modal = null;
});
$('#panel').addEventListener('click', (e) => {
  if (e.target === $('#panel')) {
    const r = e.target.getBoundingClientRect();
    if (e.clientX < r.left || e.clientX > r.right || e.clientY < r.top || e.clientY > r.bottom)
      dismiss();
  }
});
window.tundraBack = () => {
  if (tableTalk.dialog.open) {
    tableTalk.close();
    return true;
  }
  if ($('#panel').open && modal === 'font-notice') {
    modal = 'credits';
    credits();
    return true;
  }
  if ($('#panel').open) {
    dismiss();
    return true;
  }
  if (active) {
    home();
    return true;
  }
  return false;
};
let offlineCheck;
function connection() {
  clearTimeout(offlineCheck);
  const online = navigator.onLine;
  $('#offline').hidden = online;
  if (!online && (active === 'online' || modal === 'lobby') && room?.connected) {
    room = { ...room, connected: false };
    if (modal === 'lobby') lobby(room);
    else if (room.game) mountGame();
  }
  // An installed page launched offline may miss the subsequent online event.
  // Read only the browser's local signal, without assuming the room has reconnected.
  if (!online && document.visibilityState === 'visible')
    offlineCheck = setTimeout(connection, 2000);
}
for (const name of ['online', 'offline', 'pageshow', 'focus'])
  window.addEventListener(name, connection);
document.addEventListener('visibilitychange', connection);
window.addEventListener('storage', (e) => {
  if ((e.key !== SAVE && e.key !== null) || !tiles) return;
  const current = durableSave();
  if (current !== undefined && current !== saved) refreshLocal(current, localConfirmation !== null);
});
fillIcons();
document.querySelectorAll('[data-scene]').forEach((c) => paintPack(c, c.dataset.scene));
setMode(prefs.mode);
primeSeason(selectedSeason(), artReady);
home();
connection();
async function loadFirstLightAnchors() {
  try {
    const source = await fetch('./data/first-light-anchors.json');
    if (!source.ok) return;
    const map = await source.json();
    if (map.version !== 1 || !map.tiles) return;
    firstLightAnchors = map.tiles;
  } catch {
    // Older or partially available hosts can still serve the historical diagram.
    return;
  }
  if (board?.model && displayAnchors()) board.update({ ...board.model, displayAnchors: firstLightAnchors });
}
async function bootstrap() {
  try {
    const editions = await Promise.all(
      [
        ['new-horizons', 'tiles'],
        ['ancient-trails', 'tile_db']
      ].map(async ([id, name]) => {
        const response = await fetch('./data/' + name + '.json');
        if (!response.ok) throw Error('tiles');
        const doc = await response.json();
        return [id, { doc, definitions: new Map(doc.tiles.map((t) => [t.id, t])) }];
      })
    );
    for (const [id, edition] of editions) catalogs.set(id, edition);
    tiles = catalogs.get('new-horizons').doc;
    indexSeasonalTiles(tiles.tiles);
    loadNorthernPreview(tiles.tiles, artReady);
    definitions = catalogs.get('new-horizons').definitions;
    if (modal === 'settings') drawTrailPreview(artDeck());
    const current = durableSave();
    adoptLocal(current === undefined ? saved : current);
    refreshSaved();
    client = makeClient(form.endpoint);
    const restoring = client;
    const resuming = restoring.resume().catch(() => {
      if (client === restoring) toast(msg('error.roomRestore'));
    });
    if (!startupInvite && modal === 'setup-loading' && $('#panel').open) showSetup();
    await resuming;
    if (startupInvite) {
      const code = startupInvite;
      startupInvite = '';
      if (room?.code === code) openOnline();
      else {
        form.tab = 'online';
        form.roomTab = 'join';
        form.code = code;
        showSetup();
      }
    }
  } catch {
    loadError = 'error.firstRun';
    if (modal === 'setup-loading' && $('#panel').open) showSetup();
    else toast(msg(loadError));
  }
}
const code = new URLSearchParams(location.search).get('room') || '';
startupInvite = /^[A-Z2-9]{6}$/i.test(code) ? code.toUpperCase() : '';
void loadFirstLightAnchors();
void loadPaintedClues(() => board?.invalidate());
document.documentElement.setAttribute('data-runtime', 'ready');
bootstrap();
