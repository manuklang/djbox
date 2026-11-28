/*
 * Reusable controls (knob, fader, button) and a global control registry used
 * by keyboard shortcuts and MIDI learn.
 */

export const registry = new Map();

export function registerControl(id, def) {
  registry.set(id, { id, ...def });
}

const clamp = (v, a, b) => Math.max(a, Math.min(b, v));

export class Knob {
  /**
   * @param {HTMLElement} el
   * @param {{min?:number,max?:number,value?:number,def?:number,bipolar?:boolean,onChange?:Function,id?:string,label?:string,format?:Function,color?:string}} o
   */
  constructor(el, o = {}) {
    this.el = el;
    this.min = o.min ?? 0;
    this.max = o.max ?? 1;
    this.def = o.def ?? (o.bipolar ? (this.min + this.max) / 2 : this.min);
    this.value = o.value ?? this.def;
    this.bipolar = !!o.bipolar;
    this.onChange = o.onChange || (() => {});
    this.format = o.format;
    el.classList.add('knob');
    if (o.color) el.style.setProperty('--knob-color', o.color);
    el.innerHTML = `<div class="knob-ring"></div><div class="knob-cap"><i></i></div>${o.label ? `<span class="knob-label">${o.label}</span>` : ''}`;
    el.tabIndex = 0;
    this.ring = el.firstElementChild;
    this.cap = el.children[1];
    this.bind();
    this.render();
    if (o.id) {
      el.dataset.control = o.id;
      registerControl(o.id, {
        type: 'range',
        set: (v01) => this.set(this.min + v01 * (this.max - this.min), true),
        get: () => (this.value - this.min) / (this.max - this.min),
      });
    }
  }

  norm() { return (this.value - this.min) / (this.max - this.min); }

  set(v, notify = false) {
    v = clamp(v, this.min, this.max);
    // magnetic centre for bipolar knobs
    if (this.bipolar && Math.abs(v - this.def) < (this.max - this.min) * 0.012) v = this.def;
    if (v === this.value && !notify) return;
    this.value = v;
    this.render();
    if (notify) this.onChange(v);
  }

  render() {
    const n = this.norm();
    const ang = -135 + n * 270;
    this.cap.style.transform = `rotate(${ang}deg)`;
    const c = 'var(--knob-color, var(--accent))';
    let bg;
    if (this.bipolar) {
      const d = (this.def - this.min) / (this.max - this.min);
      const a0 = Math.min(d, n) * 270, a1 = Math.max(d, n) * 270;
      bg = `conic-gradient(from -135deg, transparent 0deg ${a0}deg, ${c} ${a0}deg ${a1}deg, transparent ${a1}deg 360deg)`;
    } else {
      bg = `conic-gradient(from -135deg, ${c} 0deg ${n * 270}deg, transparent ${n * 270}deg 360deg)`;
    }
    this.ring.style.background = bg;
    this.el.title = this.format ? this.format(this.value) : '';
    this.el.classList.toggle('off-center', this.bipolar && this.value !== this.def);
  }

  bind() {
    let startY = 0, startV = 0;
    const move = (e) => {
      const range = this.max - this.min;
      const fine = e.shiftKey ? 0.2 : 1;
      this.set(startV + ((startY - e.clientY) / 160) * range * fine, true);
    };
    const up = () => {
      window.removeEventListener('pointermove', move);
      window.removeEventListener('pointerup', up);
      this.el.classList.remove('active');
    };
    this.el.addEventListener('pointerdown', (e) => {
      if (e.button !== 0) return;
      e.preventDefault();
      startY = e.clientY;
      startV = this.value;
      this.el.classList.add('active');
      window.addEventListener('pointermove', move);
      window.addEventListener('pointerup', up);
    });
    this.el.addEventListener('dblclick', () => this.set(this.def, true));
    this.el.addEventListener('wheel', (e) => {
      e.preventDefault();
      const range = this.max - this.min;
      this.set(this.value - Math.sign(e.deltaY) * range * (e.shiftKey ? 0.005 : 0.03), true);
    }, { passive: false });
  }
}

export class Fader {
  /**
   * @param {HTMLElement} el
   * @param {{vertical?:boolean,min?:number,max?:number,value?:number,def?:number,invert?:boolean,onChange?:Function,id?:string,center?:boolean}} o
   */
  constructor(el, o = {}) {
    this.el = el;
    this.vertical = o.vertical !== false;
    this.min = o.min ?? 0;
    this.max = o.max ?? 1;
    this.def = o.def ?? this.min;
    this.value = o.value ?? this.def;
    this.invert = !!o.invert;
    this.onChange = o.onChange || (() => {});
    el.classList.add('fader', this.vertical ? 'vertical' : 'horizontal');
    if (o.center) el.classList.add('has-center');
    el.innerHTML = `<div class="fader-track"><div class="fader-fill"></div></div><div class="fader-thumb"></div>`;
    this.thumb = el.querySelector('.fader-thumb');
    this.fill = el.querySelector('.fader-fill');
    this.bind();
    this.render();
    if (o.id) {
      el.dataset.control = o.id;
      registerControl(o.id, {
        type: 'range',
        set: (v01) => this.set(this.min + (this.invert ? 1 - v01 : v01) * (this.max - this.min), true),
        get: () => (this.value - this.min) / (this.max - this.min),
      });
    }
  }

  norm() { return (this.value - this.min) / (this.max - this.min); }

  set(v, notify = false) {
    v = clamp(v, this.min, this.max);
    if (v === this.value && !notify) return;
    this.value = v;
    this.render();
    if (notify) this.onChange(v);
  }

  render() {
    let n = this.norm();
    if (this.invert) n = 1 - n;
    if (this.vertical) {
      this.thumb.style.bottom = `calc(${n * 100}% - ${n * 22}px)`;
      this.fill.style.height = `${n * 100}%`;
    } else {
      this.thumb.style.left = `calc(${n * 100}% - ${n * 22}px)`;
      this.fill.style.width = `${n * 100}%`;
    }
  }

  posToValue(e) {
    const r = this.el.getBoundingClientRect();
    let n = this.vertical ? 1 - (e.clientY - r.top - 11) / (r.height - 22) : (e.clientX - r.left - 11) / (r.width - 22);
    n = clamp(n, 0, 1);
    if (this.invert) n = 1 - n;
    return this.min + n * (this.max - this.min);
  }

  bind() {
    let grabOffset = 0;
    let startVal = 0;
    let startPos = 0;
    const move = (e) => {
      const r = this.el.getBoundingClientRect();
      const len = (this.vertical ? r.height : r.width) - 22;
      const delta = this.vertical ? startPos - e.clientY : e.clientX - startPos;
      const fine = e.shiftKey ? 0.15 : 1;
      let dn = (delta / len) * fine;
      if (this.invert) dn = -dn;
      this.set(startVal + dn * (this.max - this.min) + grabOffset, true);
    };
    const up = () => {
      window.removeEventListener('pointermove', move);
      window.removeEventListener('pointerup', up);
      this.el.classList.remove('active');
    };
    this.el.addEventListener('pointerdown', (e) => {
      if (e.button !== 0) return;
      e.preventDefault();
      grabOffset = 0;
      if (e.target !== this.thumb) this.set(this.posToValue(e), true);
      startVal = this.value;
      startPos = this.vertical ? e.clientY : e.clientX;
      this.el.classList.add('active');
      window.addEventListener('pointermove', move);
      window.addEventListener('pointerup', up);
    });
    this.el.addEventListener('dblclick', () => this.set(this.def, true));
    this.el.addEventListener('wheel', (e) => {
      e.preventDefault();
      const d = (this.vertical ? -e.deltaY : e.deltaX || -e.deltaY) > 0 ? 1 : -1;
      this.set(this.value + d * (this.invert ? -1 : 1) * (this.max - this.min) * (e.shiftKey ? 0.002 : 0.02), true);
    }, { passive: false });
  }
}

/** Wires a DOM button to press/release handlers and registers it. */
export function bindButton(el, id, press, release) {
  el.dataset.control = id;
  const down = (e) => {
    if (e.button !== undefined && e.button !== 0) return;
    e.preventDefault();
    el.classList.add('pressed');
    press?.(e);
    const up = (ev) => {
      el.classList.remove('pressed');
      release?.(ev);
      window.removeEventListener('pointerup', up);
    };
    window.addEventListener('pointerup', up);
  };
  el.addEventListener('pointerdown', down);
  registerControl(id, { type: 'button', press: () => press?.({}), release: () => release?.({}) });
}
