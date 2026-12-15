import { seasonalAnchors } from './visuals/atelier.js';
import { t } from './locale.js';
import { trailMapAnchor } from './visuals/classic-skins.js';
import { drawRotated, rotatedAnchor } from './visuals/art.js';

const clamp = (n, low, high) => Math.max(low, Math.min(high, n));
const cellKey = (x, y) => x + ',' + y;
const roleNames = {
  hunter: 'role.hunter',
  gatherer: 'role.gatherer',
  fisher: 'role.fisher',
  hut: 'role.hut',
  recall: 'role.recall',
  pass: 'role.pass'
};
export const roleName = (role) => t(roleNames[role] || 'action.pass');

// The same normalized paths as the native table's CampRoleGlyph. The DOM and settled
// canvas pieces draw these lines at their own resolution.
const figurePaths = {
  fisher: 'M13 87Q44 15 77 15L81 66Q78 90 60 70M21 78L29 83',
  gatherer:
    'M10 45H90L76 83H25ZM32 43Q50 -5 68 43M20 62H81M38 48L42 78M64 48L59 78',
  hunter:
    'M24 60Q15 78 28 86Q34 75 24 60M41 56Q49 72 39 81Q32 72 41 56' +
    'M54 18Q45 36 58 44Q64 33 54 18M71 14Q79 30 69 39Q62 30 71 14',
  hut: 'M9 83L50 18L92 83ZM35 80L50 51L65 80M42 8L55 27M58 8L47 24'
};
const commandPaths = {
  recall: 'm8 4-6 6 6 6m-5-6h10c5 0 8 3 8 9',
  pass: 'm4 5 10 7-10 7V5Zm14 0v14',
  left: 'M9 5H3v6m1-5a8 8 0 1 1-1 10',
  right: 'M15 5h6v6m-1-5a8 8 0 1 0 1 10',
  confirm: 'm4 12 5 5L20 6',
  cancel: 'm6 6 12 12M18 6 6 18'
};
const owns = (object, key) => Object.prototype.hasOwnProperty.call(object, key);

export function roleIcon(key) {
  const figure = owns(figurePaths, key);
  if (!figure && !owns(commandPaths, key)) return '';
  const extent = figure ? 100 : 24;
  const path = figure ? figurePaths[key] : commandPaths[key];
  return `<svg class="play-glyph"${figure ? ` data-figure="${key}"` : ''} aria-hidden="true" focusable="false"
    viewBox="0 0 ${extent} ${extent}" fill="none" stroke="currentColor"
    stroke-width="${figure ? 7.5 : 1.8}" stroke-linecap="round" stroke-linejoin="round"><path d="${path}"/></svg>`;
}

const strokedGlyphs = new Map();
export function paintOccupant(c, x, y, role, color, scale = 1) {
  const figure = owns(figurePaths, role) ? role : 'gatherer';
  let stroke = strokedGlyphs.get(figure);
  if (!stroke) {
    stroke = new Path2D(figurePaths[figure]);
    strokedGlyphs.set(figure, stroke);
  }
  c.save();
  c.translate(x, y);
  c.scale(scale, scale);
  c.beginPath();
  c.arc(0, 0, 0.165, 0, Math.PI * 2);
  c.fillStyle = color;
  c.fill();
  c.lineWidth = 0.024;
  c.strokeStyle = '#233a30';
  c.stroke();
  c.scale(0.0028, 0.0028);
  c.translate(-50, -50);
  c.lineWidth = 7.5;
  c.lineCap = 'round';
  c.lineJoin = 'round';
  c.strokeStyle = '#162b23';
  c.stroke(stroke);
  c.restore();
}

// Reserve room for the painted symbols around each authored feature. Multiple animals
// and resource marks occupy a wider cluster, even though they share one rules anchor.
function paintedClues(def, rotation, positions) {
  const clues = [];
  for (const feature of def?.connections || []) {
    const assets = feature.assets || {};
    const count = (assets.animals?.length || 0) +
      Number(!!assets.fish) + Number(!!assets.mushrooms) + Number(!!assets.menhir);
    if (!count) continue;
    const point = positions?.[feature.id]
      || def.visual_anchors?.features?.find(a => a.connection_id === feature.id)
      || trailMapAnchor(feature);
    clues.push({
      ...rotatedAnchor(point, rotation),
      halfWidth: 0, halfHeight: 0,
      radius: 0.16 + 0.05 * Math.min(3, count - 1)
    });
  }
  return clues;
}
// Signed distance to a rounded rectangle. A degenerate rectangle with radius
// represents the fallback footprint around a terrain anchor.
function signedDistance(x, y, clue) {
  const dx = Math.abs(x - clue.x) - clue.halfWidth;
  const dy = Math.abs(y - clue.y) - clue.halfHeight;
  return Math.hypot(Math.max(0, dx), Math.max(0, dy)) + Math.min(0, Math.max(dx, dy));
}
const settledMarkers = new WeakMap();
export function occupantSpot(def, occupant, rotation, positions, boxes) {
  const cached = settledMarkers.get(occupant);
  if (cached && cached.def === def && cached.rotation === rotation &&
      cached.positions === positions && cached.boxes === boxes) return cached.result;
  const actual = rotatedAnchor(positions?.[occupant.connection] || occupant.anchor, rotation);
  const protectedSpots = boxes || paintedClues(def, rotation, positions);
  const result = settle(actual, protectedSpots);
  settledMarkers.set(occupant, {def, rotation, positions, boxes, result});
  return result;
}

function settle(actual, clues) {
  const radius = 0.165, pad = 0.005, edge = radius + pad;
  const limit = n => clamp(n, edge, 1 - edge);
  const clearanceAt = (p) => clues.reduce((nearest, clue) =>
    Math.min(nearest, signedDistance(p.x, p.y, clue) - clue.radius), Infinity);
  let marker = actual.x === limit(actual.x) && actual.y === limit(actual.y)
    ? actual : { x: limit(actual.x), y: limit(actual.y) };
  let best = Math.min(edge, clearanceAt(marker));
  let travel = Math.hypot(marker.x - actual.x, marker.y - actual.y);
  if (best >= edge) return { actual, marker, scale: 1 };

  function consider(x, y) {
    const p = { x: limit(x), y: limit(y) };
    const clearance = Math.min(edge, clearanceAt(p));
    const distance = Math.hypot(p.x - actual.x, p.y - actual.y);
    if (clearance > best || (clearance === best && distance < travel)) {
      marker = p;
      best = clearance;
      travel = distance;
    }
  }
  for (const shift of [0.06, 0.12, 0.18, 0.26, 0.36, 0.48]) {
    for (let i = 0; i < 16; i++) {
      const angle = Math.PI * i / 8;
      consider(actual.x + shift * Math.cos(angle), actual.y + shift * Math.sin(angle));
    }
  }
  if (best < edge) {
    // A dense illustration can leave a clear pocket between the radial candidates.
    for (let row = 0; row <= 24; row++) for (let col = 0; col <= 24; col++)
      consider(edge + (1 - 2 * edge) * col / 24, edge + (1 - 2 * edge) * row / 24);
  }
  // Some special illustrations fill the center. Only a settled, noninteractive
  // piece may shrink to the available clearance; map choices keep their full targets.
  return { actual, marker, scale: clamp((best - pad) / radius, 0.8, 1) };
}

export function frontier(board) {
  const occupied = new Set(board.map((p) => cellKey(p.x, p.y)));
  const free = new Map();
  for (const tile of board)
    for (const [dx, dy] of [
      [0, -1],
      [1, 0],
      [0, 1],
      [-1, 0]
    ]) {
      const x = tile.x + dx,
        y = tile.y + dy,
        key = cellKey(x, y);
      if (!occupied.has(key)) free.set(key, { x, y });
    }
  return free;
}

const area = (a, b) =>
  Math.max(0, Math.min(a.x + a.w, b.x + b.w) - Math.max(a.x, b.x)) *
  Math.max(0, Math.min(a.y + a.h, b.y + b.h) - Math.max(a.y, b.y));
export function toolPosition(tile, width, height, size, avoid, protectedRegions = []) {
  const gap = 5,
    midX = tile.x + tile.w / 2,
    midY = tile.y + tile.h / 2;
  const candidates = [];
  for (const distance of [gap, gap + Math.min(tile.h * 0.75, 58)]) {
    candidates.push(
      [midX - size.w / 2, tile.y + tile.h + distance],
      [midX - size.w / 2, tile.y - size.h - distance],
      [tile.x + tile.w + distance, midY - size.h / 2],
      [tile.x - size.w - distance, midY - size.h / 2]
    );
  }
  for (const obstacle of protectedRegions) {
    for (const [x, y] of [...candidates]) {
      candidates.push(
        [obstacle.x + obstacle.w + gap, y],
        [obstacle.x - size.w - gap, y],
        [x, obstacle.y - size.h - gap],
        [x, obstacle.y + obstacle.h + gap]
      );
    }
  }
  let best,
    lowest = Infinity;
  for (const [x, y] of candidates) {
    const rect = {
      x: clamp(x, 3, Math.max(3, width - size.w - 3)),
      y: clamp(y, 3, Math.max(3, height - size.h - 3)),
      ...size
    };
    const cost =
      protectedRegions.reduce((n, r) => n + area(rect, r), 0) * 100000 +
      area(rect, tile) * 1000 +
      avoid.reduce((n, r) => n + area(rect, r), 0) +
      Math.hypot(rect.x - x, rect.y - y) +
      0.08 * Math.hypot(rect.x + size.w / 2 - midX, rect.y + size.h / 2 - midY);
    if (cost < lowest) {
      best = rect;
      lowest = cost;
    }
  }
  return best;
}

function el(tag, className) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  return node;
}
function tool(cmd, key, label) {
  const node = el('button', 'map-tool');
  node.type = 'button';
  node.dataset.do = cmd;
  node.title = label;
  node.setAttribute('aria-label', label);
  node.innerHTML = roleIcon(key);
  return node;
}

// Keep long-lived keyboard targets and pointer hit boxes in the same viewport as the actual tile.
export class PlacementUI {
  constructor(board, callbacks) {
    this.board = board;
    this.callbacks = callbacks;
    this.layer = el('div', 'placement-layer');
    this.layer.dataset.placementLayer = '';
    this.spots = el('div', 'role-spots');
    this.strip = el('div', 'tile-tools');
    this.strip.setAttribute('role', 'group');
    this.picker = el('div', 'site-picker');
    this.picker.id = 'board-site-choices';
    this.picker.hidden = true;
    this.picker.setAttribute('role', 'group');
    this.layer.append(this.spots, this.strip, this.picker);
    board.canvas.parentElement.append(this.layer);
    this.root = board.canvas.closest('#game-screen');
    const hint = (event) => {
      const row = event.target.closest?.('#turn-panel [data-action],#turn-panel [data-role-group]');
      if (!row) return;
      this.hoverRole = row.dataset.roleGroup || null;
      this.hoverSpot =
        this.groups?.find((s) => s.choices.some((a) => a.id === row.dataset.action))?.id || null;
      board.invalidate();
    };
    board.listen(this.root, 'focusin', hint);
    board.listen(this.root, 'pointerover', hint);
    for (const event of ['focusout', 'pointerout'])
      board.listen(this.root, event, (e) => {
        if (e.target.closest?.('#turn-panel [data-action],#turn-panel [data-role-group]')) {
          this.hoverRole = null;
          this.hoverSpot = null;
          board.invalidate();
        }
      });
    board.listen(
      this.root,
      'pointerdown',
      (e) => {
        this.swallow = false;
        if (this.openSite && !e.target.closest('.site-picker,.role-token,.role-menu'))
          this.closeMenu();
      },
      { capture: true }
    );
    board.listen(this.root, 'pointerdown', (e) => {
      if (e.button === 0 && e.isPrimary && e.target.closest('[data-do="inspect-hand"]'))
        this.begin(e, 'hand');
    });
    board.listen(window, 'pointermove', (e) => this.move(e), {
      capture: true,
      passive: false
    });
    board.listen(window, 'pointerup', (e) => this.end(e), { capture: true });
    board.listen(
      window,
      'pointercancel',
      (e) => {
        if (this.drag?.id === e.pointerId) this.cancel();
      },
      { capture: true }
    );
    board.listen(this.root, 'lostpointercapture', (e) => {
      if (this.drag?.id === e.pointerId && e.target === this.root) this.cancel();
    });
    board.listen(window, 'blur', () => this.cancel());
    board.listen(document, 'visibilitychange', () => {
      if (document.hidden) this.cancel();
    });
    board.listen(
      window,
      'keydown',
      (e) => {
        if (e.key === 'Escape' && (this.drag || this.openSite)) {
          this.cancel();
          this.closeMenu(true);
          e.preventDefault();
          e.stopImmediatePropagation();
        }
      },
      { capture: true }
    );
    board.listen(
      this.root,
      'click',
      (e) => {
        if (
          this.swallow &&
          e.detail !== 0 &&
          performance.now() < this.swallow.until &&
          Math.hypot(e.clientX - this.swallow.x, e.clientY - this.swallow.y) < 12
        ) {
          this.swallow = false;
          e.preventDefault();
          e.stopImmediatePropagation();
        }
      },
      { capture: true }
    );
    board.listen(this.layer, 'click', (e) => {
      if (e.target.closest('[data-close-sites]')) {
        this.closeMenu(true);
        return;
      }
      const spot = e.target.closest('[data-spot]');
      if (spot) {
        this.activateSpot(spot.dataset.spot, e.detail === 0);
        return;
      }
      const role = e.target.closest('[data-map-role]');
      if (role) {
        this.filterRole(role.dataset.mapRole, e.detail === 0);
        return;
      }
      const option = e.target.closest('[data-role-choice]');
      if (option) this.selectSite(option.dataset.roleChoice, e.detail === 0);
    });
  }

  update(m) {
    const newChoice = this.stamp === m.stamp && this.lastChoice !== m.action ? m.action : null;
    this.lastChoice = m.action;
    const wasFocused = this.layer.contains(document.activeElement);
    const previous = document.activeElement?.dataset;
    const focusCmd = wasFocused ? previous?.do : null,
      focusRole = wasFocused ? previous?.roleChoice : null,
      focusSpot = wasFocused ? previous?.spot : null;
    if (this.drag && (!m.canPlace || this.drag.stamp !== m.stamp)) this.cancel();
    if (this.stamp !== m.stamp) {
      this.closeMenu();
      this.stamp = m.stamp;
      this.hoverSpot = null;
      this.hoverRole = null;
      this.filter = null;
    }
    const seasonalSites = new Map();
    if (this.board.presentedSeason && m.canAct && m.game.phase === 'action') {
      const visited = new Set();
      for (const choice of m.actions) {
        const key = cellKey(choice.x, choice.y);
        if (!choice.anchor || visited.has(key)) continue;
        visited.add(key);
        const tile = m.game.board.find(t => t.x === choice.x && t.y === choice.y);
        const positions = tile && this.board.seasonalTiles.has(tile.id) && seasonalAnchors(tile.id);
        if (positions) seasonalSites.set(tile.id, positions);
      }
    }
    const artworkKey = JSON.stringify([
      Boolean(m.displayAnchors),
      this.board.presentedSeason,
      [...seasonalSites.keys()]
    ]);
    const artChanged = this.artworkKey !== artworkKey;
    this.artworkKey = artworkKey;
    const key = JSON.stringify([
      m.stamp,
      m.canAct,
      m.action,
      m.locale,
      m.preview?.x,
      m.preview?.y,
      m.preview?.rotation,
      m.valid
    ]);
    if (this.key === key) {
      if (artChanged) this.updateSiteArt(m, seasonalSites);
      return;
    }
    this.key = key;
    this.strip.textContent = '';
    this.spots.textContent = '';
    this.groups = [];
    const board = this.board;
    if (m.game.phase === 'action' && m.canAct) {
      const sites = new Map();
      for (const choice of m.actions) {
        if (!choice.anchor) continue;
        const id = cellKey(choice.x, choice.y) + '/' + (choice.connection ?? choice.id);
        const tile = m.game.board.find((p) => p.x === choice.x && p.y === choice.y);
        if (!tile) continue;
        let site = sites.get(id);
        if (!site) {
          site = {
            id,
            x: choice.x,
            y: choice.y,
            choices: [],
            tile
          };
          sites.set(id, site);
        }
        site.choices.push(choice);
      }
      this.groups = [...sites.values()];
      for (const [index, site] of this.groups.entries()) {
        const b = el('button', 'role-token');
        b.type = 'button';
        b.dataset.spot = site.id;
        const roles = [...new Set(site.choices.map((o) => o.role))],
          label = roles.map(roleName).join(' / ');
        // Stable ordinals belong to physical sites, including when a role filter is active.
        const repeated = this.groups.some(
          (other) => other !== site && other.choices.some((choice) => roles.includes(choice.role))
        );
        site.spokenSite = repeated
          ? t('tile.spokenSite').replace('{index}', index + 1).replace('{total}', this.groups.length)
          : '';
        b.title = label;
        b.setAttribute('aria-label', site.spokenSite ? label + ', ' + site.spokenSite : label);
        const selected = site.choices.find((o) => o.id === m.action);
        b.setAttribute('aria-pressed', String(Boolean(selected)));
        if (roles.length > 1) {
          b.classList.add('mixed');
          b.setAttribute('aria-expanded', 'false');
          b.setAttribute('aria-controls', this.picker.id);
        }
        if (selected && roles.length > 1) b.setAttribute('aria-description', roleName(selected.role));
        for (const [event, value] of [
          ['pointerenter', site.id],
          ['pointerleave', null],
          ['focus', site.id],
          ['blur', null]
        ])
          b.addEventListener(event, () => {
            this.hoverSpot = value;
            board.invalidate();
          });
        this.spots.append(b);
        site.button = b;
      }
    }
    this.updateSiteArt(m, seasonalSites, newChoice);
    const p =
      m.game.phase === 'place' ? m.preview : m.game.phase === 'action' ? m.game.board[m.game.board.length - 1] : null;
    this.anchor = m.canAct ? p : null;
    this.strip.hidden = !this.anchor;
    this.strip.dataset.phase = m.game.phase;
    this.strip.setAttribute(
      'aria-label',
      this.anchor
        ? t('board.square') + ' ' + this.anchor.x + ', ' + -this.anchor.y
        : t('board.square')
    );
    if (this.anchor) {
      if (m.game.phase === 'place') {
        const left = tool('rotate-left', 'left', t('tile.left')),
          right = tool('rotate', 'right', t('tile.right'));
        const ok = tool('confirm', 'confirm', t('action.place'));
        ok.classList.add('main');
        ok.disabled = !m.valid;
        this.strip.append(left, ok, right, tool('return-tile', 'cancel', t('tile.return')));
      } else {
        const roles = el('button', 'map-tool role-menu');
        roles.type = 'button';
        roles.dataset.do = 'nearby-sites';
        roles.textContent = t('tile.roles');
        roles.setAttribute('aria-controls', this.picker.id);
        roles.setAttribute('aria-expanded', String(this.openSite === 'all'));
        const selected = m.actions.find((a) => a.id === m.action);
        const complete = tool(
          selected ? 'confirm' : 'pass-here',
          selected && selected.role !== 'pass' ? 'confirm' : 'pass',
          selected ? t('action.confirm') : t('tile.pass')
        );
        complete.classList.add('main');
        complete.textContent = selected ? t('tile.done') : t('tile.pass');
        const offersRoles = m.actions.some(option => option.role !== 'pass');
        if (offersRoles) this.strip.append(roles);
        this.strip.append(complete);
      }
    }
    if (
      this.openSite &&
      (this.openSite === 'all' || this.groups.some((s) => s.id === this.openSite))
    )
      this.showMenu(this.openSite);
    if (wasFocused) {
      const next = [...this.layer.querySelectorAll('button')].find(
        (b) =>
          !b.disabled &&
          !b.closest('[hidden]') &&
          ((focusCmd && b.dataset.do === focusCmd) ||
            (focusRole && b.dataset.roleChoice === focusRole) ||
            (focusSpot && b.dataset.spot === focusSpot))
      );
      (
        next ||
        this.root.querySelector(
          '#turn-panel [data-do=step]:enabled,#turn-panel [data-action]:enabled'
        ) ||
        board.canvas
      ).focus({ preventScroll: true });
    }
    this.position();
  }
  // Paint and anchors can arrive after keyboard navigation has started. Keep each interactive target attached.
  updateSiteArt(m, seasonalSites, newChoice) {
    for (const site of this.groups) {
      const { tile, choices, button } = site;
      const first = choices[0];
      const positions = seasonalSites.get(tile.id) || m.displayAnchors?.[tile.id];
      site.anchor = rotatedAnchor(positions?.[first.connection] || first.anchor, tile.rotation);
      const roles = [...new Set(choices.map((choice) => choice.role))];
      button.innerHTML = roles.map((role) => (m.roleMarkup || roleIcon)(role, tile.id)).join('');
      const selected = choices.find((choice) => choice.id === m.action);
      if (selected) {
        const glyph = button.children[roles.indexOf(selected.role)];
        if (roles.length > 1) glyph.classList.add('chosen-figure');
        if (selected.id === newChoice) glyph.classList.add('figure-picked');
      }
    }
    for (const button of this.picker.querySelectorAll('[data-map-role],[data-role-choice]')) {
      const role =
        button.dataset.mapRole || m.actions.find((choice) => choice.id === button.dataset.roleChoice)?.role;
      if (role) button.firstElementChild.outerHTML = (m.roleMarkup || roleIcon)(role);
    }
  }
  selectSite(id, focus) {
    this.closeMenu();
    this.callbacks.selectRole(id, false);
    if (focus)
      this.strip.querySelector('[data-do=confirm]:enabled')?.focus({ preventScroll: true });
  }
  activateSpot(id, focus) {
    const site = this.groups?.find((s) => s.id === id);
    if (!site || !this.board.model?.canAct) return;
    const matches = this.filter ? site.choices.filter((a) => a.role === this.filter) : site.choices;
    if (matches.length === 1) {
      this.selectSite(matches[0].id, focus);
    } else if (site.choices.length === 1) {
      this.selectSite(site.choices[0].id, focus);
    } else this.showMenu(this.openSite === id ? null : id, true);
  }
  filterRole(role, focus = false) {
    const m = this.board.model;
    if (!m?.canAct || m.game.phase !== 'action') return;
    const matches = m.actions.filter((a) => a.role === role);
    if (!matches.length) return;
    if (matches.length === 1) {
      this.filter = null;
      this.selectSite(matches[0].id, focus);
    } else {
      this.closeMenu();
      this.filter = role;
      this.callbacks.clearRole();
      if (focus) {
        const site = this.groups.find((s) => !s.button.hidden && s.choices.some((a) => a.role === role));
        (site?.button || this.board.canvas).focus({ preventScroll: true });
      }
    }
    this.board.invalidate();
  }
  syncDisclosure() {
    this.strip
      .querySelector('.role-menu')
      ?.setAttribute('aria-expanded', String(this.openSite === 'all'));
    for (const group of this.groups || [])
      if (group.choices.length > 1)
        group.button.setAttribute('aria-expanded', String(this.openSite === group.id));
  }
  closeMenu(restore = false) {
    const source = this.openSite;
    this.openSite = null;
    this.picker.hidden = true;
    this.picker.textContent = '';
    this.syncDisclosure();
    for (const button of this.strip.querySelectorAll('.occluded')) {
      button.classList.remove('occluded');
      button.removeAttribute('tabindex');
    }
    for (const { button } of this.groups || []) {
      button.disabled = false;
      button.classList.remove('occluded');
    }
    if (restore && source) {
      const trigger =
        source === 'all'
          ? this.strip.querySelector('.role-menu')
          : this.groups?.find((s) => s.id === source)?.button;
      (trigger && !trigger.hidden ? trigger : this.board.canvas).focus({ preventScroll: true });
    }
  }
  showMenu(id, focus = false) {
    if (!id) {
      this.closeMenu(focus);
      return;
    }
    const m = this.board.model;
    if (!m?.canAct || m.game.phase !== 'action') return;
    const site = this.groups.find((s) => s.id === id);
    const options = id === 'all' ? m.actions.filter((a) => a.role !== 'pass') : site?.choices;
    if (!options?.length) {
      this.closeMenu();
      return;
    }
    this.openSite = id;
    this.picker.textContent = '';
    const shown = id === 'all' ? [...new Map(options.map((a) => [a.role, a])).values()] : options;
    for (const choice of shown) {
      const b = el('button', 'map-role-option');
      b.type = 'button';
      if (id === 'all') b.dataset.mapRole = choice.role;
      else b.dataset.roleChoice = choice.id;
      b.innerHTML = (m.roleMarkup || roleIcon)(choice.role);
      const name = roleName(choice.role);
      b.append(document.createTextNode(name));
      if (site?.spokenSite) b.setAttribute('aria-label', name + ', ' + site.spokenSite);
      b.setAttribute('aria-pressed', String(m.action === choice.id));
      for (const [event, focus] of [
        ['pointerenter', true],
        ['pointerleave', false],
        ['focus', true],
        ['blur', false]
      ])
        b.addEventListener(event, () => {
          this.hoverSpot = focus
            ? this.groups.find((s) => s.choices.some((o) => o.id === choice.id))?.id
            : null;
          this.board.invalidate();
        });
      this.picker.append(b);
    }
    const dismiss = el('button', 'map-role-option close-sites');
    dismiss.type = 'button';
    dismiss.dataset.closeSites = '';
    dismiss.textContent = t('action.close');
    this.picker.append(dismiss);
    this.picker.setAttribute('aria-label', t('tile.roles'));
    this.picker.hidden = false;
    this.syncDisclosure();
    this.position();
    if (focus) this.picker.querySelector('button')?.focus({ preventScroll: true });
    this.board.invalidate();
  }
  rect(p) {
    const [x, y] = this.board.screen(p.x, p.y);
    return { x, y, w: this.board.size, h: this.board.size * this.board.tilt };
  }
  position() {
    const b = this.board,
      w = b.canvas.clientWidth,
      h = b.canvas.clientHeight,
      groups = this.groups || [];
    const placed = [];
    const camera = b.canvas.parentElement.querySelector('.camera-tools');
    const cameraBox = camera
      ? {
          x: camera.offsetLeft - 5,
          y: camera.offsetTop - 5,
          w: camera.offsetWidth + 10,
          h: camera.offsetHeight + 10
        }
      : null;
    let box;
    if (this.anchor) {
      const rect = this.rect(this.anchor);
      const visible = rect.x + rect.w > 0 && rect.x < w && rect.y + rect.h > 0 && rect.y < h;
      this.strip.hidden = !visible;
      if (visible) {
        const blockers = b.model.game.board
          .filter((p) => p.x !== this.anchor.x || p.y !== this.anchor.y)
          .map((p) => this.rect(p));
        if (cameraBox) blockers.push(cameraBox);
        for (const candidate of b.model.free.values()) {
          if (candidate.x === this.anchor.x && candidate.y === this.anchor.y) continue;
          const cell = this.rect(candidate);
          blockers.push({
            x: cell.x + cell.w * 0.34,
            y: cell.y + cell.h * 0.34,
            w: cell.w * 0.32,
            h: cell.h * 0.32
          });
        }
        const key = [
          rect.x,
          rect.y,
          rect.w,
          rect.h,
          w,
          h,
          this.strip.offsetWidth,
          this.strip.offsetHeight
        ].join('/');
        box =
          this.roleBox &&
          this.roleBox.w === this.strip.offsetWidth &&
          this.roleBox.h === this.strip.offsetHeight &&
          area(this.roleBox, rect) < 1 &&
          (!cameraBox || area(this.roleBox, cameraBox) < 1)
            ? this.roleBox
            : this.lastBox?.key === key
              ? this.lastBox.rect
              : toolPosition(
                  rect,
                  w,
                  h,
                  { w: this.strip.offsetWidth, h: this.strip.offsetHeight },
                  blockers,
                  cameraBox ? [cameraBox] : []
                );
        this.lastBox = { key, rect: box };
        this.strip.style.left = box.x + 'px';
        this.strip.style.top = box.y + 'px';
      }
    }
    const clues = [];
    const occupied = [];
    if (groups.length) {
      for (const tile of b.model.game.board) {
        const rect = this.rect(tile);
        if (rect.x + rect.w < -46 || rect.y + rect.h < -46 || rect.x > w + 46 || rect.y > h + 46) continue;
        occupied.push({ tile, rect });
        const localClues = b.clues.get(tile) || paintedClues(
          b.definitions.get(tile.id), tile.rotation, b.model.displayAnchors?.[tile.id]
        );
        for (const clue of localClues) {
          clues.push({
            x: rect.x + rect.w * clue.x, y: rect.y + rect.h * clue.y,
            halfWidth: rect.w * clue.halfWidth, halfHeight: rect.h * clue.halfHeight, radius: rect.w * clue.radius
          });
        }
      }
    }
    for (const site of groups) {
      const [x, y] = b.screen(site.x + site.anchor.x, site.y + site.anchor.y);
      const size = clamp(b.size * 0.4, 44, 46),
        radius = size / 2,
        step = size + 3;
      const candidates = [[x, y]];
      for (const ring of [0.58, 1.08, 1.6, 2.1])
        for (let i = 0; i < 12; i++) {
          const angle = (i * Math.PI) / 6;
          candidates.push([x + step * ring * Math.cos(angle), y + step * ring * Math.sin(angle)]);
        }
      let best,
        leastCover = Infinity,
        score = Infinity;
      for (const [px, py] of candidates) {
        if (px - radius < 2 || px + radius > w - 2 || py - radius < 2 || py + radius > h - 2)
          continue;
        const hit = { x: px - radius, y: py - radius, w: size, h: size };
        if (
          (box && area(hit, box) > 0) ||
          (cameraBox && area(hit, cameraBox) > 0) ||
          placed.some((p) => Math.hypot(p.x - px, p.y - py) < size + 1)
        )
          continue;
        const d = Math.hypot(px - x, py - y);
        const cover = clues.reduce(
          (n, c) => n + Math.max(0, radius + 2 + c.radius - signedDistance(px, py, c)), 0
        );
        const overlap = occupied.reduce(
          (n, t) => n + (t.tile === site.tile ? 0 : area(hit, t.rect)), 0
        );
        const offTile = size * size - area(hit, this.rect(site));
        const cost = offTile * 0.72 + overlap / size + d;
        if (cover < leastCover || (cover === leastCover && cost < score)) {
          leastCover = cover;
          score = cost;
          best = { x: px, y: py, anchorX: x, anchorY: y };
        }
      }
      site.draw = best;
      site.button.hidden = !best;
      site.button.classList.toggle(
        'matching-role',
        !!(this.hoverRole || this.filter) &&
          site.choices.some((a) => a.role === (this.hoverRole || this.filter))
      );
      if (!best) continue;
      placed.push(best);
      site.button.style.width = site.button.style.height = size + 'px';
      site.button.style.left = best.x + 'px';
      site.button.style.top = best.y + 'px';
    }
    const caption = b.canvas.parentElement.querySelector('.board-caption');
    const captionBox = caption
      ? {
          x: caption.offsetLeft,
          y: caption.offsetTop,
          w: caption.offsetWidth,
          h: caption.offsetHeight
        }
      : null;
    if (caption) caption.classList.toggle('obstructed', Boolean(box && area(captionBox, box) > 0));
    if (!box) {
      this.picker.hidden = true;
      return;
    }
    if (this.openSite) {
      this.picker.hidden = false;
      const site = groups.find((g) => g.id === this.openSite);
      const base = site?.draw ? { x: site.draw.x - 15, y: site.draw.y - 15, w: 30, h: 30 } : box;
      const protectedUI = [box, ...(cameraBox ? [cameraBox] : [])];
      const p = toolPosition(
        base,
        w,
        h,
        { w: this.picker.offsetWidth, h: this.picker.offsetHeight },
        [],
        protectedUI
      );
      this.picker.style.left = p.x + 'px';
      this.picker.style.top = p.y + 'px';
      for (const button of this.strip.querySelectorAll('button')) {
        const hit = {
          x: box.x + button.offsetLeft,
          y: box.y + button.offsetTop,
          w: button.offsetWidth,
          h: button.offsetHeight
        };
        const covered = area(hit, p) > 0;
        button.classList.toggle('occluded', covered);
        if (covered) button.tabIndex = -1;
        else button.removeAttribute('tabindex');
      }
      for (const site of groups) {
        if (!site.draw) continue;
        const diameter = site.button.offsetWidth;
        const hit = {
          x: site.draw.x - diameter / 2,
          y: site.draw.y - diameter / 2,
          w: diameter,
          h: diameter
        };
        const covered = area(hit, p) > 0;
        site.button.disabled = covered;
        site.button.classList.toggle('occluded', covered);
      }
      if (caption && area(captionBox, p) > 0) caption.classList.add('obstructed');
    }
  }

  begin(e, source) {
    const m = this.board.model;
    if (!m?.canPlace || this.drag || !e.isPrimary || e.button !== 0) return false;
    this.swallow = false;
    this.drag = {
      id: e.pointerId,
      x: e.clientX,
      y: e.clientY,
      source,
      rotation: m.rotation,
      stamp: m.stamp,
      moved: false
    };
    return true;
  }
  move(e) {
    const d = this.drag;
    if (d?.id !== e.pointerId) return;
    if (!this.board.model?.canPlace || this.board.model.stamp !== d.stamp) {
      this.cancel();
      return;
    }
    if (!d.moved && Math.hypot(e.clientX - d.x, e.clientY - d.y) < 6) return;
    if (!d.moved) {
      d.moved = true;
      this.layer.classList.add('carrying');
      this.root.setPointerCapture(e.pointerId);
      this.ghost = el('canvas', 'drag-tile');
      this.ghost.width = this.ghost.height = 192;
      this.ghost.setAttribute('aria-hidden', 'true');
      const m = this.board.model,
        def = this.board.definitions.get(m.game.hand);
      drawRotated(this.ghost.getContext('2d'), m.artwork(def, 192), 0, 0, 192, d.rotation);
      this.root.append(this.ghost);
    }
    d.lastX = e.clientX;
    d.lastY = e.clientY;
    this.ghost.style.transform =
      'translate(' + e.clientX + 'px,' + e.clientY + 'px) translate(-50%,-50%)';
    const p = this.board.at(e);
    const w = this.board.world(p.x, p.y);
    this.target = { x: Math.floor(w.x), y: Math.floor(w.y) };
    if (
      p.x < 0 ||
      p.y < 0 ||
      p.x > this.board.canvas.clientWidth ||
      p.y > this.board.canvas.clientHeight ||
      !this.board.model.free.has(cellKey(this.target.x, this.target.y)) ||
      document
        .elementFromPoint(e.clientX, e.clientY)
        ?.closest('.tile-tools,.site-picker,.camera-tools,.role-token')
    )
      this.target = null;
    this.board.invalidate();
    e.preventDefault();
  }
  end(e) {
    const d = this.drag;
    if (d?.id !== e.pointerId) return;
    if (d.moved) this.move(e);
    const target = this.target,
      current = this.board.model;
    this.drag = null;
    this.cleanup(d);
    if (d.moved) {
      this.swallow = { x: e.clientX, y: e.clientY, until: performance.now() + 450 };
      if (target && current?.canPlace && current.stamp === d.stamp)
        this.callbacks.stage(target.x, target.y, d.rotation, d.stamp);
      e.preventDefault();
    } else if (d.source === 'board') {
      // A tap on an already staged tile just leaves that preview selected.
      e.preventDefault();
    }
  }
  cleanup(d) {
    this.ghost?.remove();
    this.ghost = null;
    this.target = null;
    this.layer.classList.remove('carrying');
    if (d && this.root.hasPointerCapture?.(d.id)) this.root.releasePointerCapture(d.id);
    this.board.invalidate();
  }
  cancel() {
    const d = this.drag;
    this.drag = null;
    this.cleanup(d);
    if (d?.moved) this.swallow = { x: d.lastX, y: d.lastY, until: performance.now() + 450 };
  }
}
