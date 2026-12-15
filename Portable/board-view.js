import { paintedFamily, visibleClues } from './visuals/painted-clues.js';
import { atelierFigure, boardSamplingLimit, presentedSeason, seasonalAnchors, winterOverlay } from './visuals/atelier.js';
import { colors, drawRotated, rotatedAnchor } from './visuals/art.js';
import { PlacementUI, occupantSpot, paintOccupant } from './placement-ui.js';

const clamp = (v, min, max) => Math.max(min, Math.min(max, v));
export class BoardView {
  constructor(canvas, definitions, callbacks) {
    this.canvas = canvas;
    this.definitions = definitions;
    this.callbacks = callbacks;
    this.cx = 0.5;
    this.cy = 0.5;
    this.size = 88;
    this.fingers = new Map();
    this.frame = 0;
    this.model = null;
    this.dragged = false;
    this.resize = new ResizeObserver(() => this.invalidate());
    this.resize.observe(canvas);
    this.removeListeners = [];
    this.clues = new Map();
    this.seasonalTiles = new Set();
    this.presentedSeason = null;
    this.controls = new PlacementUI(this, callbacks);
    // Browser text resizing can reflow these controls without resizing the board canvas.
    this.resize.observe(this.controls.strip);
    this.resize.observe(this.controls.picker);
    this.reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)');
    this.listen(canvas, 'contextmenu', (e) => {
      const p = this.at(e),
        w = this.world(p.x, p.y),
        x = Math.floor(w.x),
        y = Math.floor(w.y);
      if (this.model?.game.board.some((t) => t.x === x && t.y === y)) {
        e.preventDefault();
        clearTimeout(this.hold);
        callbacks.inspect({ x, y });
      }
    });
    this.listen(canvas, 'pointerdown', (e) => this.down(e));
    this.listen(canvas, 'pointermove', (e) => this.move(e));
    this.listen(canvas, 'pointerup', (e) => this.up(e));
    this.listen(canvas, 'pointercancel', (e) => {
      clearTimeout(this.hold);
      this.fingers.delete(e.pointerId);
    });
    this.listen(
      canvas,
      'wheel',
      (e) => {
        e.preventDefault();
        this.zoom(Math.exp(-clamp(e.deltaY, -150, 150) * 0.002), this.at(e));
      },
      { passive: false }
    );
    this.listen(canvas, 'keydown', (e) => {
      if (e.altKey || e.ctrlKey || e.metaKey) return;
      if (e.key === '+' || e.key === '=') this.zoom(1.25);
      else if (e.key === '-') this.zoom(0.8);
      else if (e.key === 'Home') this.fit();
      else if (e.key === 'End') callbacks.center();
      else if (e.key === 'Escape' && this.model?.preview) callbacks.unstage();
      else if (e.key.toLowerCase() === 'r' || e.key.toLowerCase() === 'к')
        callbacks.rotate(e.shiftKey ? -1 : 1);
      else if (e.key === 'Enter' || e.key === ' ') callbacks.confirm();
      else if (['ArrowLeft', 'ArrowUp', 'ArrowRight', 'ArrowDown'].includes(e.key))
        callbacks.step(e.key === 'ArrowLeft' || e.key === 'ArrowUp' ? -1 : 1);
      else return;
      e.preventDefault();
    });
  }
  // Older touch engines ignore the signal option to addEventListener. Own the
  // window and canvas listeners explicitly so an old table cannot receive the next table's input.
  listen(target, type, listener, options) {
    target.addEventListener(type, listener, options);
    this.removeListeners.push(() => target.removeEventListener(type, listener, options));
  }
  destroy() {
    this.controls.cancel();
    clearTimeout(this.hold);
    for (const remove of this.removeListeners.splice(0)) remove();
    this.resize.disconnect();
    cancelAnimationFrame(this.frame);
    clearTimeout(this.pinTimer);
  }
  update(model) {
    const previous = this.model;
    if (
      previous &&
      model.game.board.length === previous.game.board.length + 1 &&
      !this.reducedMotion.matches
    )
      this.settle = { tile: model.game.board[model.game.board.length - 1], start: performance.now() };

    if (model.game.phase !== 'action') {
      if (this.roleCamera && !this.roleCamera.adjusted) {
        this.cx = this.roleCamera.x;
        this.cy = this.roleCamera.y;
        this.size = this.roleCamera.size;
      }
      this.roleCamera = null;
      this.roleOrigin = null;
      this.controls.roleBox = null;
    } else if (previous?.game.phase === 'place') {
      const tile = model.game.board[model.game.board.length - 1];
      const staged =
        previous.preview && tile && previous.preview.x === tile.x && previous.preview.y === tile.y;
      this.roleOrigin = staged ? this.controls.lastBox?.rect : null;
    }
    this.model = model;
    if (model.game.phase === 'action' && model.canAct && !this.roleCamera) this.expandForRoles();
    // An intentional choice needs its confirmation before the next keyboard event.
    // Initial role layout uses the actual paintings resolved in draw().
    const choiceChanged = previous?.stamp === model.stamp && previous.action !== model.action;
    if (model.game.phase !== 'action' || !model.canAct || choiceChanged) this.controls.update(model);
    this.invalidate();
  }

  expandForRoles() {
    const m = this.model,
      tile = m?.game.board[m.game.board.length - 1];
    if (!tile || !m.canAct || m.game.phase !== 'action') return;
    this.roleCamera = { x: this.cx, y: this.cy, size: this.size, adjusted: false };
    const [left, top] = this.screen(tile.x, tile.y);
    const w = this.canvas.clientWidth,
      h = this.canvas.clientHeight;
    const rect = { x: left, y: top, w: this.size, h: this.size * this.tilt };
    const spotCount = new Set(
      m.actions.filter((a) => a.anchor).map((a) => a.x + ',' + a.y + '/' + a.connection)
    ).size;
    const working = Math.min(spotCount > 3 ? 230 : 190, w * 0.69, (h * 0.69) / this.tilt);
    if (working <= this.size) return;
    let pivot = { x: left + rect.w / 2, y: top + rect.h / 2 };
    const tools = this.roleOrigin;
    if (tools) {
      // Zoom from the tile edge beside the controls so it stays under the player's pointer.
      if (tools.y >= top + rect.h - 1) pivot.y = top + rect.h;
      else if (tools.y + tools.h <= top + 1) pivot.y = top;
      else if (tools.x >= left + rect.w - 1) pivot.x = left + rect.w;
      else if (tools.x + tools.w <= left + 1) pivot.x = left;
      this.controls.roleBox = tools;
    }
    this.zoom(working / this.size, pivot, false);
    const [x, y] = this.screen(tile.x, tile.y);
    const dx = x < 3 ? 3 - x : x + this.size > w - 3 ? w - 3 - x - this.size : 0;
    const dy =
      y < 3 ? 3 - y : y + this.size * this.tilt > h - 3 ? h - 3 - y - this.size * this.tilt : 0;
    this.cx -= dx / this.size;
    this.cy -= dy / (this.size * this.tilt);
  }

  manualCamera() {
    if (this.roleCamera) this.roleCamera.adjusted = true;
    if (this.controls) this.controls.roleBox = null;
  }

  centerAt(p) {
    if (!p) return;
    this.manualCamera();
    this.cx = p.x + 0.5;
    this.cy = p.y + 0.5;
    this.invalidate();
  }
  get tilt() {
    return this.model?.tilt ? 0.79 : 1;
  }
  fit() {
    this.manualCamera();
    if (!this.model) return;
    const tiles = [...this.model.game.board, ...this.model.placements];
    if (!tiles.length) return;
    const xs = tiles.map((t) => t.x),
      ys = tiles.map((t) => t.y);
    const minX = Math.min(...xs),
      maxX = Math.max(...xs),
      minY = Math.min(...ys),
      maxY = Math.max(...ys);
    this.cx = (minX + maxX + 1) / 2;
    this.cy = (minY + maxY + 1) / 2;
    this.size = clamp(
      Math.min(
        (this.canvas.clientWidth - 34) / (maxX - minX + 1.6),
        (this.canvas.clientHeight - 54) / ((maxY - minY + 1.6) * this.tilt)
      ),
      16,
      116
    );
    this.invalidate();
  }
  focusPin(position) {
    if (!this.model?.game.board.some((tile) => tile.x === position.x && tile.y === position.y))
      return;
    this.cx = position.x + 0.5;
    this.cy = position.y + 0.5;
    this.pin = position;
    clearTimeout(this.pinTimer);
    this.pinTimer = setTimeout(() => {
      this.pin = null;
      this.invalidate();
    }, 4000);
    this.invalidate();
  }

  reveal(p) {
    if (!p) return;
    const [px, py] = this.screen(p.x + 0.5, p.y + 0.5);
    const w = this.canvas.clientWidth,
      h = this.canvas.clientHeight;
    if (px < 30 || px > w - 30 || py < 30 || py > h - 35) {
      this.cx = p.x + 0.5;
      this.cy = p.y + 0.5;
      this.invalidate();
    }
  }
  at(e) {
    const rect = this.canvas.getBoundingClientRect();
    return { x: e.clientX - rect.left, y: e.clientY - rect.top };
  }
  world(x, y) {
    return {
      x: (x - this.canvas.clientWidth / 2) / this.size + this.cx,
      y: (y - this.canvas.clientHeight / 2) / (this.size * this.tilt) + this.cy
    };
  }
  screen(x, y) {
    return [
      (x - this.cx) * this.size + this.canvas.clientWidth / 2,
      (y - this.cy) * this.size * this.tilt + this.canvas.clientHeight / 2
    ];
  }
  zoom(factor, point, manual = true) {
    if (manual) this.manualCamera();
    const p = point || { x: this.canvas.clientWidth / 2, y: this.canvas.clientHeight / 2 };
    const a = this.world(p.x, p.y);
    this.size = clamp(this.size * factor, 14, 280);
    const b = this.world(p.x, p.y);
    this.cx += a.x - b.x;
    this.cy += a.y - b.y;
    this.invalidate();
  }
  down(e) {
    if (e.button !== 0) return;
    clearTimeout(this.hold);
    const p = this.at(e),
      w = this.world(p.x, p.y),
      x = Math.floor(w.x),
      y = Math.floor(w.y);
    if (this.controls.drag && this.controls.drag.id !== e.pointerId) this.controls.cancel();
    if (
      this.fingers.size === 0 &&
      this.model?.preview?.x === x &&
      this.model?.preview?.y === y &&
      this.controls.begin(e, 'board')
    )
      return;
    if (
      e.pointerType === 'touch' &&
      this.fingers.size === 0 &&
      this.model?.game.board.some((t) => t.x === x && t.y === y)
    ) {
      this.hold = setTimeout(() => {
        if (this.fingers.has(e.pointerId) && !this.dragged) {
          this.dragged = true;
          this.callbacks.inspect({ x, y });
        }
      }, 550);
    }
    this.canvas.setPointerCapture(e.pointerId);
    this.fingers.set(e.pointerId, p);
    this.start = p;
    this.dragged = this.fingers.size > 1;
  }
  move(e) {
    const old = this.fingers.get(e.pointerId);
    if (!old) return;
    const p = this.at(e);
    const other = [...this.fingers.entries()].find(([id]) => id !== e.pointerId)?.[1];
    this.fingers.set(e.pointerId, p);
    if (other || Math.hypot(p.x - this.start.x, p.y - this.start.y) >= 5) clearTimeout(this.hold);
    if (other) {
      const a = Math.hypot(old.x - other.x, old.y - other.y),
        b = Math.hypot(p.x - other.x, p.y - other.y);
      if (a > 3 && b > 3) this.zoom(b / a, { x: (p.x + other.x) / 2, y: (p.y + other.y) / 2 });
      this.dragged = true;
    } else {
      if (!this.dragged && Math.hypot(p.x - this.start.x, p.y - this.start.y) < 5) return;
      this.dragged = true;
      this.manualCamera();
      this.cx -= (p.x - old.x) / this.size;
      this.cy -= (p.y - old.y) / (this.size * this.tilt);
      this.invalidate();
    }
  }
  up(e) {
    if (!this.fingers.has(e.pointerId)) return;
    clearTimeout(this.hold);
    this.fingers.delete(e.pointerId);
    if (this.dragged || !this.model) return;
    const p = this.at(e),
      w = this.world(p.x, p.y);
    this.callbacks.pick(Math.floor(w.x), Math.floor(w.y), w);
  }
  invalidate() {
    if (!this.frame)
      this.frame = requestAnimationFrame(() => {
        this.frame = 0;
        this.paint();
      });
  }
  paint() {
    const m = this.model;
    if (!m) return;
    const w = this.canvas.clientWidth,
      h = this.canvas.clientHeight;
    if (!w || !h) return;
    const dpr = clamp(window.devicePixelRatio || 1, 1, 2);
    if (this.canvas.width !== Math.round(w * dpr) || this.canvas.height !== Math.round(h * dpr)) {
      this.canvas.width = Math.round(w * dpr);
      this.canvas.height = Math.round(h * dpr);
    }
    const c = this.canvas.getContext('2d');
    c.setTransform(dpr, 0, 0, dpr, 0, 0);
    c.clearRect(0, 0, w, h);
    const bg = c.createRadialGradient(
      w * 0.5,
      h * 0.42,
      0,
      w * 0.5,
      h * 0.45,
      Math.max(w, h) * 0.7
    );
    bg.addColorStop(0, '#345044');
    bg.addColorStop(1, '#1a302b');
    c.fillStyle = bg;
    c.fillRect(0, 0, w, h);
    const tl = this.world(0, 0),
      br = this.world(w, h);
    c.save();
    c.translate(w / 2 - this.cx * this.size, h / 2 - this.cy * this.size * this.tilt);
    c.scale(this.size, this.size * this.tilt);
    c.lineWidth = 1 / this.size;
    c.strokeStyle = '#a4b99e18';
    c.beginPath();
    for (let x = Math.floor(tl.x); x <= br.x; x++) {
      c.moveTo(x, tl.y);
      c.lineTo(x, br.y);
    }
    for (let y = Math.floor(tl.y); y <= br.y; y++) {
      c.moveTo(tl.x, y);
      c.lineTo(br.x, y);
    }
    c.stroke();
    const visible = (t) =>
      t.x > tl.x - 1.3 && t.x < br.x + 0.3 && t.y > tl.y - 1.3 && t.y < br.y + 0.3;
    const dedupe = new Set();
    for (const p of m.placements) {
      const key = p.x + ',' + p.y;
      if (dedupe.has(key) || !visible(p)) continue;
      dedupe.add(key);
      c.fillStyle = '#adcba71c';
      c.fillRect(p.x + 0.035, p.y + 0.035, 0.93, 0.93);
      c.strokeStyle = '#a5c1a38c';
      c.lineWidth = 1.2 / this.size;
      c.setLineDash([0.07, 0.05]);
      c.strokeRect(p.x + 0.055, p.y + 0.055, 0.89, 0.89);
      c.setLineDash([]);
      c.strokeStyle = '#c2d5b29c';
      c.beginPath();
      c.moveTo(p.x + 0.42, p.y + 0.5);
      c.lineTo(p.x + 0.58, p.y + 0.5);
      c.moveTo(p.x + 0.5, p.y + 0.42);
      c.lineTo(p.x + 0.5, p.y + 0.58);
      c.stroke();
    }
    // The projected shadows sit below the entire board, including tiles placed later above a river.
    c.fillStyle = m.tilt ? '#16241c' : '#26362a';
    const drawnTiles = m.game.board.filter(visible);
    const limit = m.season ? boardSamplingLimit(drawnTiles.length + 1) : undefined;
    const required = m.canPlace && m.game.hand ? [{ id: m.game.hand }, ...drawnTiles] : drawnTiles;
    this.presentedSeason = presentedSeason(
      m.season, this.presentedSeason, required, this.definitions, this.size * dpr, limit, m.artReady
    );
    this.seasonalTiles.clear();
    for (const t of drawnTiles) {
      c.fillRect(t.x + 0.019, t.y + 0.035, 0.98, m.tilt ? 1.06 : 0.98);
    }
    this.clues.clear();
    const choosingRole = m.game.phase === 'action' && m.canAct;
    for (const t of drawnTiles) {
      const def = this.definitions.get(t.id);
      if (!def) continue;
      c.save();
      if (this.settle?.tile === t) {
        const elapsed = (performance.now() - this.settle.start) / 180;
        if (elapsed < 1) {
          c.globalAlpha = 0.84 + 0.16 * elapsed;
          this.invalidate();
        } else this.settle = null;
      }
      const painting = m.artwork(def, this.size * dpr, limit);
      const clues = choosingRole || t.occupant ? visibleClues(painting, t.id, t.rotation) : undefined;
      const season = this.presentedSeason && paintedFamily(painting) === this.presentedSeason ? this.presentedSeason : null;
      if (season) this.seasonalTiles.add(t.id);
      if (choosingRole && (clues || season)) this.clues.set(t, clues || []);
      drawRotated(c, painting, t.x + 0.008, t.y + 0.008, 0.984, t.rotation);
      c.restore();
      if (t.winterCamp) {
        const overlay = season && winterOverlay(season, this.size * dpr, m.artReady, limit);
        if (overlay) c.drawImage(overlay, t.x + 0.008, t.y + 0.008, 0.984, 0.984);
        else {
          c.strokeStyle = '#ffd98b';
          c.lineWidth = 0.035;
          c.strokeRect(t.x + 0.03, t.y + 0.03, 0.94, 0.94);
        }
      }
      if (this.pin?.x === t.x && this.pin?.y === t.y) {
        c.strokeStyle = '#203731';
        c.lineWidth = 0.1;
        c.strokeRect(t.x + 0.05, t.y + 0.05, 0.9, 0.9);
        c.strokeStyle = '#fff0b0';
        c.lineWidth = 0.055;
        c.strokeRect(t.x + 0.05, t.y + 0.05, 0.9, 0.9);
      }
      if (t.occupant) {
        const position = season && seasonalAnchors(t.id)?.[t.occupant.connection];
        if (position) {
          const center = rotatedAnchor(position, t.rotation), side = position.size;
          const token = atelierFigure(season, t.occupant.role, t.occupant.player, this.size * side * dpr, m.artReady);
          c.save();
          c.translate(t.x + center.x, t.y + center.y);
          c.scale(1, 1 / this.tilt);
          if (token) c.drawImage(token, -side / 2, -side / 2, side, side);
          else paintOccupant(c, 0, 0, t.occupant.role, colors[t.occupant.player] || colors[0], side / 0.33);
          c.restore();
          continue;
        }
        const { actual, marker, scale } = occupantSpot(def, t.occupant, t.rotation, m.displayAnchors?.[t.id], clues);
        if (marker !== actual) {
          c.beginPath();
          c.moveTo(t.x + actual.x, t.y + actual.y);
          c.lineTo(t.x + marker.x, t.y + marker.y);
          c.lineWidth = 0.03;
          c.strokeStyle = '#162b23';
          c.stroke();
          c.lineWidth = 0.013;
          c.strokeStyle = '#ffe2ab';
          c.stroke();
        }
        paintOccupant(
          c,
          t.x + marker.x,
          t.y + marker.y,
          t.occupant.role,
          colors[t.occupant.player] || colors[0],
          scale
        );
      }
    }
    if (m.preview && m.game.hand) {
      const p = m.preview,
        def = this.definitions.get(m.game.hand);
      if (def) {
        c.save();
        c.globalAlpha = 0.83;
        drawRotated(c, m.artwork(def, this.size * dpr, limit), p.x + 0.035, p.y + 0.035, 0.93, p.rotation);
        c.restore();
        c.lineWidth = 0.05;
        c.strokeStyle = m.valid ? '#f4c278' : '#ef9987';
        c.strokeRect(p.x + 0.025, p.y + 0.025, 0.95, 0.95);
      }
    }
    if (this.controls.target) {
      const p = this.controls.target;
      c.strokeStyle = '#ffe0a2';
      c.lineWidth = 3 / this.size;
      c.setLineDash([0.09, 0.04]);
      c.strokeRect(p.x + 0.04, p.y + 0.04, 0.92, 0.92);
      c.setLineDash([]);
    }
    if (m.game.phase === 'action' && m.canAct) this.controls.update(m);
    this.controls.position();
    for (const site of this.controls.groups || []) {
      if (!site.draw) continue;
      const x = site.x + site.anchor.x,
        y = site.y + site.anchor.y,
        point = this.world(site.draw.x, site.draw.y);
      if (Math.hypot((point.x - x) * this.size, (point.y - y) * this.size * this.tilt) < 5)
        continue;
      c.beginPath();
      c.moveTo(x, y);
      c.lineTo(point.x, point.y);
      c.strokeStyle = '#102720';
      c.lineWidth = 3.5 / this.size;
      c.stroke();
      c.strokeStyle = '#e2cb94';
      c.lineWidth = 1.5 / this.size;
      c.stroke();
      c.beginPath();
      c.arc(x, y, 2.4 / this.size, 0, Math.PI * 2);
      c.fillStyle = '#ffe5ad';
      c.fill();
    }
    const spot =
      this.controls.groups?.find((s) => s.id === this.controls.hoverSpot) ||
      this.controls.groups?.find((s) => s.choices.some((a) => a.id === m.action));
    if (spot) {
      const x = spot.x + spot.anchor.x,
        y = spot.y + spot.anchor.y;
      c.beginPath();
      c.arc(x, y, 0.23, 0, Math.PI * 2);
      c.fillStyle = '#ffda752f';
      c.fill();
      c.strokeStyle = '#ffda75';
      c.lineWidth = 3 / this.size;
      c.stroke();
      if (spot.draw) {
        const target = this.world(spot.draw.x, spot.draw.y);
        c.beginPath();
        c.moveTo(x, y);
        c.lineTo(target.x, target.y);
        c.stroke();
      }
    }
    c.restore();
    m.artFrame?.();
  }
}
