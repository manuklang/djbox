/*
 * Generic MIDI learn: any control with a [data-control] id can be mapped to
 * a note or CC of any connected controller.
 */
import { registry } from './ui/controls.js';
import { DDJGRV6, isGRV6 } from './controllers/ddj-grv6.js';

export class Midi extends EventTarget {
  constructor(store) {
    super();
    this.store = store; // { get(): mapping, set(mapping) }
    this.map = store.get() || {};
    this.access = null;
    this.learning = false;
    this.target = null;
    this.inputs = [];
    this.controller = null;   // dedicated mapping (e.g. DDJ-GRV6)
    this.app = null;
    this.log = [];            // MIDI monitor (last messages)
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
      for (const inp of this.inputs) inp.onmidimessage = (e) => this.onMessage(e.data, inp);
      this.detectController();
      this.dispatchEvent(new Event('devices'));
    };
    this.access.onstatechange = attach;
    attach();
    return true;
  }

  detectController() {
    const inp = this.inputs.find((i) => isGRV6(i.name) && i.state !== 'disconnected');
    if (!inp) {
      if (this.controller) { this.controller = null; this.dispatchEvent(new CustomEvent('controller', { detail: null })); }
      return;
    }
    if (this.controller?.inputId === inp.id) return;
    const out = [...this.access.outputs.values()].find((o) => isGRV6(o.name)) || null;
    this.controller = new DDJGRV6(this.app, out, { invertTempo: !!this.app?.library.settings.grv6InvertTempo });
    this.controller.inputId = inp.id;
    this.controller.name = 'DDJ-GRV6';
    this.dispatchEvent(new CustomEvent('controller', { detail: this.controller }));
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

  onMessage(data, input) {
    const [status, d1, d2 = 0] = data;
    this.log.push({ t: performance.now(), dev: input?.name || '', bytes: [status, d1, d2] });
    if (this.log.length > 60) this.log.shift();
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
    if (!ctl) {
      // dedicated controller mapping
      if (this.controller && input && input.id === this.controller.inputId) {
        try { this.controller.handle(status, d1, d2); } catch (err) { console.warn('GRV6 mapping', err); }
      }
      return;
    }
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
