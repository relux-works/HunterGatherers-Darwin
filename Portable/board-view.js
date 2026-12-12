import { colors, drawRotated, rotatedAnchor } from './visuals/art.js';

const clamp = (v, min, max) => Math.max(min, Math.min(max, v));
export class BoardView {
  constructor(canvas, definitions, callbacks) {
    this.canvas = canvas;
    this.definitions = definitions;
    this.callbacks = callbacks;
    this.cx = 0.5;
    this.cy = 0.5;
    this.size = 72;
    this.fingers = new Map();
    this.frame = 0;
    this.model = null;
    this.dragged = false;
    this.resize = new ResizeObserver(() => this.invalidate());
    this.resize.observe(canvas);
    this.listeners = new AbortController();
    const signal = this.listeners.signal;
    canvas.addEventListener('pointerdown', (e) => this.down(e), { signal });
    canvas.addEventListener('pointermove', (e) => this.move(e), { signal });
    canvas.addEventListener('pointerup', (e) => this.up(e), { signal });
    canvas.addEventListener('pointercancel', (e) => this.fingers.delete(e.pointerId), { signal });
    canvas.addEventListener(
      'wheel',
      (e) => {
        e.preventDefault();
        this.zoom(Math.exp(-clamp(e.deltaY, -150, 150) * 0.002), this.at(e));
      },
      { passive: false, signal }
    );
    canvas.addEventListener(
      'keydown',
      (e) => {
        if (e.key === '+' || e.key === '=') this.zoom(1.25);
        else if (e.key === '-') this.zoom(0.8);
        else if (e.key === 'Home') this.fit();
        else if (e.key === 'r' || e.key === 'R' || e.key === 'к') callbacks.rotate();
        else if (e.key === 'Enter' || e.key === ' ') callbacks.confirm();
        else if (['ArrowLeft', 'ArrowUp', 'ArrowRight', 'ArrowDown'].includes(e.key))
          callbacks.step(e.key === 'ArrowLeft' || e.key === 'ArrowUp' ? -1 : 1);
        else return;
        e.preventDefault();
      },
      { signal }
    );
  }
  destroy() {
    this.listeners.abort();
    this.resize.disconnect();
    cancelAnimationFrame(this.frame);
    clearTimeout(this.pinTimer);
  }
  update(model) {
    this.model = model;
    this.invalidate();
  }
  get tilt() {
    return this.model?.tilt ? 0.79 : 1;
  }
  fit() {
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
      99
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
  zoom(factor, point) {
    const p = point || { x: this.canvas.clientWidth / 2, y: this.canvas.clientHeight / 2 };
    const a = this.world(p.x, p.y);
    this.size = clamp(this.size * factor, 14, 174);
    const b = this.world(p.x, p.y);
    this.cx += a.x - b.x;
    this.cy += a.y - b.y;
    this.invalidate();
  }
  down(e) {
    if (e.button !== 0) return;
    this.canvas.setPointerCapture(e.pointerId);
    const p = this.at(e);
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
    if (other) {
      const a = Math.hypot(old.x - other.x, old.y - other.y),
        b = Math.hypot(p.x - other.x, p.y - other.y);
      if (a > 3 && b > 3) this.zoom(b / a, { x: (p.x + other.x) / 2, y: (p.y + other.y) / 2 });
      this.dragged = true;
    } else {
      if (!this.dragged && Math.hypot(p.x - this.start.x, p.y - this.start.y) < 5) return;
      this.dragged = true;
      this.cx -= (p.x - old.x) / this.size;
      this.cy -= (p.y - old.y) / (this.size * this.tilt);
      this.invalidate();
    }
  }
  up(e) {
    if (!this.fingers.has(e.pointerId)) return;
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
    for (const t of m.game.board) {
      if (!visible(t)) continue;
      c.fillStyle = m.tilt ? '#16241c' : '#26362a';
      c.fillRect(t.x + 0.019, t.y + 0.035, 0.98, m.tilt ? 1.06 : 0.98);
      const def = this.definitions.get(t.id);
      if (!def) continue;
      drawRotated(c, m.artwork(def, this.size * dpr), t.x + 0.008, t.y + 0.008, 0.984, t.rotation);
      if (t.winterCamp) {
        c.strokeStyle = '#ffd98b';
        c.lineWidth = 0.035;
        c.strokeRect(t.x + 0.03, t.y + 0.03, 0.94, 0.94);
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
        const a = rotatedAnchor(t.occupant.anchor, t.rotation);
        this.piece(c, t.x + a.x, t.y + a.y, t.occupant);
      }
    }
    if (m.preview && m.game.hand) {
      const p = m.preview,
        def = this.definitions.get(m.game.hand);
      if (def) {
        c.save();
        c.globalAlpha = 0.83;
        drawRotated(c, m.artwork(def, this.size * dpr), p.x + 0.035, p.y + 0.035, 0.93, p.rotation);
        c.restore();
        c.lineWidth = 0.05;
        c.strokeStyle = m.valid ? '#f4c278' : '#ef9987';
        c.strokeRect(p.x + 0.025, p.y + 0.025, 0.95, 0.95);
      }
    }
    m.actions.forEach((action, i) => {
      if (!action.anchor) return;
      const t = m.game.board.find((t) => t.x === action.x && t.y === action.y);
      if (!t) return;
      const a = rotatedAnchor(action.anchor, t.rotation);
      const x = t.x + a.x,
        y = t.y + a.y;
      c.beginPath();
      c.arc(x, y, 0.1, 0, Math.PI * 2);
      c.fillStyle = action.id === m.action ? '#edb974' : '#203d32';
      c.fill();
      c.lineWidth = 0.018;
      c.strokeStyle = '#efcf94';
      c.stroke();
      c.fillStyle = action.id === m.action ? '#18291e' : '#f3d9aa';
      c.textAlign = 'center';
      c.textBaseline = 'middle';
      c.font = 'bold .135px sans-serif';
      c.fillText(String(i + 1), x, y + 0.006);
    });
    c.restore();
  }
  piece(c, x, y, occupant) {
    c.save();
    c.translate(x, y);
    const shape = new Path2D(
      occupant.role === 'hut'
        ? 'M-.15 .11 0-.17 .15 .11 Z'
        : 'M-.11 .12-.07 0-.14-.035-.1-.09-.035-.065Q-.10-.2 0-.20Q.10-.2 .035-.065L.1-.09 .14-.035 .07 0 .11 .12 .035 .12 0 .045-.035 .12Z'
    );
    c.strokeStyle = '#29352c';
    c.lineWidth = 0.055;
    c.stroke(shape);
    c.fillStyle = colors[occupant.player] || colors[0];
    c.fill(shape);
    c.restore();
  }
}
