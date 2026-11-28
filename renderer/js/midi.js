/*
 * Generic MIDI learn: any control with a [data-control] id can be mapped to
 * a note or CC of any connected controller.
 */
import { registry } from './ui/controls.js';

export class Midi extends EventTarget {
  constructor(store) {
    super();
    this.store = store; // { get(): mapping, set(mapping) }
    this.map = store.get() || {};
    this.access = null;
    this.learning = false;
    this.target = null;
    this.inputs = [];
  }

  async init() {
    if (!navigator.requestMIDIAccess) return false;
    try {
      this.access = await navigator.requestMIDIAccess({ sysex: false });
    } catch {
      return false;
    }
    const attach = () => {
      this.inputs = [...this.access.inputs.values()];
      for (const inp of this.inputs) inp.onmidimessage = (e) => this.onMessage(e.data);
      this.dispatchEvent(new Event('devices'));
    };
    this.access.onstatechange = attach;
    attach();
    return true;
  }

  setLearning(on) {
    this.learning = on;
    this.target = null;
    document.body.classList.toggle('midi-learn', on);
    document.querySelectorAll('.learn-target').forEach((el) => el.classList.remove('learn-target'));
    this.dispatchEvent(new Event('learn'));
  }

  pick(el) {
    document.querySelectorAll('.learn-target').forEach((x) => x.classList.remove('learn-target'));
    this.target = el.dataset.control;
    el.classList.add('learn-target');
  }

  onMessage(data) {
    const [status, d1, d2 = 0] = data;
    const type = status & 0xf0;
    const ch = status & 0x0f;
    let kind;
    if (type === 0x90 || type === 0x80) kind = 'note';
    else if (type === 0xb0) kind = 'cc';
    else return;
    const key = `${kind}:${ch}:${d1}`;
    const value = type === 0x80 ? 0 : d2;

    if (this.learning && this.target) {
      if (kind === 'note' && value === 0) return; // wait for note-on
      for (const k of Object.keys(this.map)) if (this.map[k] === this.target) delete this.map[k];
      this.map[key] = this.target;
      this.store.set(this.map);
      const el = document.querySelector(`[data-control="${CSS.escape(this.target)}"]`);
      el?.classList.remove('learn-target');
      el?.classList.add('learned');
      setTimeout(() => el?.classList.remove('learned'), 600);
      this.dispatchEvent(new CustomEvent('learned', { detail: { key, control: this.target } }));
      this.target = null;
      return;
    }

    const id = this.map[key];
    const ctl = id && registry.get(id);
    if (!ctl) return;
    if (ctl.type === 'range') {
      ctl.set(value / 127);
    } else if (ctl.type === 'button') {
      if (value > 0) ctl.press();
      else ctl.release();
    }
  }

  clear() {
    this.map = {};
    this.store.set(this.map);
  }
}
