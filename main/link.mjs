/*
 * Ableton Link compatible peer (pure JavaScript, Node dgram).
 *
 * Implements the Link network protocol (v1) so DJBOX shares tempo and beat
 * phase with Ableton Live, Traktor, Rekordbox, Serato, iOS apps … on the LAN:
 *  - discovery: "_asdp_v\x01" Alive/Response/ByeBye messages on 224.76.78.75:20808
 *  - payload entries: tmln (timeline), sess (session id), stst (start/stop), mep4
 *  - measurement: "_link_v\x01" ping/pong to learn a session's ghost time (median offset)
 *  - session selection: the oldest session wins (ghost time > 0.5 s ahead),
 *    timelines within a session are prioritised by beat origin.
 *
 * Times are microseconds. Ghost time = host time + xform.intercept (slope 1).
 */
import dgram from 'node:dgram';
import os from 'node:os';
import crypto from 'node:crypto';
import { EventEmitter } from 'node:events';
import { performance } from 'node:perf_hooks';

const MCAST_ADDR = '224.76.78.75';
const MCAST_PORT = 20808;
const DISCO_HEADER = Buffer.from([0x5f, 0x61, 0x73, 0x64, 0x70, 0x5f, 0x76, 0x01]); // _asdp_v1
const LINK_HEADER = Buffer.from([0x5f, 0x6c, 0x69, 0x6e, 0x6b, 0x5f, 0x76, 0x01]);  // _link_v1
const ALIVE = 1, RESPONSE = 2, BYEBYE = 3;
const PING = 1, PONG = 2;
const TTL = 5;
const BROADCAST_MS = 250;
const SESSION_EPS = 500000;
const key = (s) => s.charCodeAt(0) * 2 ** 24 + (s.charCodeAt(1) << 16) + (s.charCodeAt(2) << 8) + s.charCodeAt(3);
const K = { tmln: key('tmln'), sess: key('sess'), stst: key('stst'), mep4: key('mep4'), ht: key('__ht'), gt: key('__gt'), pgt: key('_pgt') };

export const nowMicros = () => Number(process.hrtime.bigint() / 1000n);
const idHex = (b) => Buffer.from(b).toString('hex');

// ---------- encoding ----------
const i64 = (v) => { const b = Buffer.alloc(8); b.writeBigInt64BE(BigInt(Math.round(v))); return b; };
function entry(k, value) {
  const h = Buffer.alloc(8);
  h.writeUInt32BE(k, 0);
  h.writeUInt32BE(value.length, 4);
  return Buffer.concat([h, value]);
}
const encTimeline = (tl) => Buffer.concat([i64(Math.round(60e6 / tl.bpm)), i64(Math.round(tl.beatOrigin * 1e6)), i64(tl.timeOrigin)]);
function parseEntries(buf, off) {
  const out = new Map();
  while (off + 8 <= buf.length) {
    const k = buf.readUInt32BE(off);
    const size = buf.readUInt32BE(off + 4);
    const v = off + 8;
    if (v + size > buf.length) throw new Error('bad payload size');
    out.set(k, buf.subarray(v, v + size));
    off = v + size;
  }
  return out;
}
const rdI64 = (b, o = 0) => Number(b.readBigInt64BE(o));
function decTimeline(b) {
  if (!b || b.length < 24) return null;
  const mpb = rdI64(b, 0);
  if (mpb <= 0) return null;
  return { bpm: 60e6 / mpb, beatOrigin: rdI64(b, 8) / 1e6, timeOrigin: rdI64(b, 16) };
}
const tlBeats = (tl, ghost) => tl.beatOrigin + (ghost - tl.timeOrigin) / (60e6 / tl.bpm);
const tlTime = (tl, beats) => tl.timeOrigin + (beats - tl.beatOrigin) * (60e6 / tl.bpm);
const median = (a) => { const s = [...a].sort((x, y) => x - y); const m = s.length >> 1; return s.length % 2 ? s[m] : (s[m - 1] + s[m]) / 2; };

export class LinkPeer extends EventEmitter {
  constructor({ bpm = 120 } = {}) {
    super();
    this.nodeId = crypto.randomBytes(8);
    this.sessionId = Buffer.from(this.nodeId);
    this.xform = { intercept: -nowMicros() };
    this.timeline = { bpm: Math.min(999, Math.max(20, bpm)), beatOrigin: 0, timeOrigin: 0 };
    this.peers = new Map();       // id hex -> { id, sessionId, timeline, mep:{address,port}, seen, ttl, iface }
    this.sessions = new Map();    // other session id hex -> { id, timeline, xform|null, measuring }
    this.gateways = [];
    this.running = false;
    this.gone = new Map();        // id hex -> time of bye-bye (ignore late Alive packets)
  }

  // ---------- clock / timeline ----------
  ghost(host = nowMicros()) { return host + this.xform.intercept; }
  /** Session beat at a host time (µs). */
  beatAt(host = nowMicros()) { return tlBeats(this.timeline, this.ghost(host)); }
  get bpm() { return this.timeline.bpm; }
  numPeers() {
    const sid = idHex(this.sessionId);
    let n = 0;
    for (const p of this.peers.values()) if (idHex(p.sessionId) === sid) n++;
    return n;
  }

  /** Changes the session tempo, keeping the beat continuous now. */
  setTempo(bpm, host = nowMicros()) {
    bpm = Math.min(999, Math.max(20, bpm));
    if (Math.abs(bpm - this.timeline.bpm) < 1e-6) return;
    const g = this.ghost(host);
    const cur = tlBeats(this.timeline, g);
    // beat origin must grow so peers adopt the new timeline; beat stays continuous at g
    const beatOrigin = Math.max(cur, this.timeline.beatOrigin + 1e-6);
    this.timeline = { bpm, beatOrigin, timeOrigin: Math.round(g - (cur - beatOrigin) * (60e6 / bpm)) };
    this.broadcast();
    this.emit('change');
  }

  /** Re-phases the session so that session beat `beat` falls on host time `host`. */
  forceBeatAt(beat, host = nowMicros()) {
    const g = this.ghost(host);
    const beatOrigin = Math.max(beat, this.timeline.beatOrigin + 1e-6);
    this.timeline = { bpm: this.timeline.bpm, beatOrigin, timeOrigin: Math.round(g - (beat - beatOrigin) * (60e6 / this.timeline.bpm)) };
    this.broadcast();
    this.emit('change');
  }

  // ---------- networking ----------
  interfaces() {
    // Like the reference implementation: every running IPv4 interface, including
    // loopback – that is how Link apps on the same computer find each other.
    const out = [];
    for (const [name, addrs] of Object.entries(os.networkInterfaces())) {
      for (const a of addrs || []) if (a.family === 'IPv4') out.push({ name, address: a.address, loopback: !!a.internal });
    }
    if (!out.some((i) => i.loopback)) out.push({ name: 'lo', address: '127.0.0.1', loopback: true });
    return out;
  }

  async start() {
    if (this.running) return;
    this.running = true;
    this.mcast = dgram.createSocket({ type: 'udp4', reuseAddr: true });
    this.mcast.on('message', (msg, rinfo) => this.onDiscovery(msg, rinfo));
    this.mcast.on('error', (e) => this.emit('error', e));
    await new Promise((res) => this.mcast.bind(MCAST_PORT, () => res()));
    try { this.mcast.setMulticastLoopback(true); } catch { /* ignore */ }
    for (const ifc of this.interfaces()) {
      try { this.mcast.addMembership(MCAST_ADDR, ifc.address); } catch { /* interface without multicast */ }
      const gw = { iface: ifc.address };
      gw.disco = dgram.createSocket({ type: 'udp4', reuseAddr: true });
      gw.meas = dgram.createSocket('udp4');
      gw.disco.on('message', (msg, rinfo) => this.onDiscovery(msg, rinfo, gw));
      gw.meas.on('message', (msg, rinfo) => this.onMeasurement(msg, rinfo, gw));
      gw.disco.on('error', () => {});
      gw.meas.on('error', () => {});
      try {
        await new Promise((res, rej) => { gw.disco.once('error', rej); gw.disco.bind(0, ifc.address, () => res()); });
        await new Promise((res, rej) => { gw.meas.once('error', rej); gw.meas.bind(0, ifc.address, () => res()); });
        gw.disco.setMulticastInterface(ifc.address);
        gw.disco.setMulticastLoopback(true);
        gw.disco.setMulticastTTL(2);
        gw.measPort = gw.meas.address().port;
        this.gateways.push(gw);
      } catch {
        try { gw.disco.close(); gw.meas.close(); } catch { /* ignore */ }
      }
    }
    this.timer = setInterval(() => { this.broadcast(); this.prune(); }, BROADCAST_MS);
    this.remeasure = setInterval(() => this.measureSession(this.sessionId, true), 30000);
    this.broadcast();
    this.emit('change');
  }

  stop() {
    if (!this.running) return;
    this.running = false;
    clearInterval(this.timer);
    clearInterval(this.remeasure);
    const bye = () => { for (const gw of this.gateways) { try { this.send(gw, BYEBYE, { address: MCAST_ADDR, port: MCAST_PORT }); } catch { /* ignore */ } } };
    bye();
    setTimeout(bye, 25);
    setTimeout(() => {
      for (const gw of this.gateways) { try { gw.disco.close(); gw.meas.close(); } catch { /* ignore */ } }
      try { this.mcast.close(); } catch { /* ignore */ }
      this.gateways = [];
    }, 80);
    this.peers.clear();
    this.sessions.clear();
    this.emit('change');
  }

  payload(gw) {
    const mep = Buffer.alloc(6);
    gw.iface.split('.').forEach((p, i) => mep.writeUInt8(+p, i));
    mep.writeUInt16BE(gw.measPort, 4);
    const stst = Buffer.concat([Buffer.from([0]), i64(0), i64(0)]);
    return Buffer.concat([
      entry(K.tmln, encTimeline(this.timeline)),
      entry(K.sess, this.sessionId),
      entry(K.stst, stst),
      entry(K.mep4, mep),
    ]);
  }

  send(gw, type, to) {
    const head = Buffer.alloc(12);
    head.writeUInt8(type, 0);
    head.writeUInt8(type === BYEBYE ? 0 : TTL, 1);
    head.writeUInt16BE(0, 2);
    const msg = Buffer.concat([DISCO_HEADER, head.subarray(0, 4), this.nodeId, type === BYEBYE ? Buffer.alloc(0) : this.payload(gw)]);
    gw.disco.send(msg, to.port, to.address);
  }

  broadcast() {
    if (!this.running) return;
    for (const gw of this.gateways) { try { this.send(gw, ALIVE, { address: MCAST_ADDR, port: MCAST_PORT }); } catch { /* ignore */ } }
  }

  gatewayFor(address) {
    // pick the interface on the same /24, else the first one
    const pre = address.split('.').slice(0, 3).join('.');
    if (address.startsWith('127.')) return this.gateways.find((g) => g.iface.startsWith('127.')) || this.gateways[0];
    return this.gateways.find((g) => g.iface.startsWith(pre + '.')) || this.gateways.find((g) => !g.iface.startsWith('127.')) || this.gateways[0];
  }

  onDiscovery(msg, rinfo, gwHint) {
    if (msg.length < 20 || !msg.subarray(0, 8).equals(DISCO_HEADER)) return;
    const type = msg.readUInt8(8);
    const ttl = msg.readUInt8(9);
    const group = msg.readUInt16BE(10);
    const ident = msg.subarray(12, 20);
    if (group !== 0 || ident.equals(this.nodeId)) return;
    const gw = gwHint || this.gatewayFor(rinfo.address);
    if (!gw) return;
    const id = idHex(ident);
    if (type === BYEBYE) { this.gone.set(id, Date.now()); if (this.peers.delete(id)) this.emit('change'); return; }
    if (type !== ALIVE && type !== RESPONSE) return;
    const goneAt = this.gone.get(id);
    if (goneAt) { if (Date.now() - goneAt < 2000) return; this.gone.delete(id); }
    if (type === ALIVE) { try { this.send(gw, RESPONSE, { address: rinfo.address, port: rinfo.port }); } catch { /* ignore */ } }
    let e;
    try { e = parseEntries(msg, 20); } catch { return; }
    const tl = decTimeline(e.get(K.tmln));
    const sess = e.get(K.sess);
    const mep = e.get(K.mep4);
    if (!tl || !sess || sess.length !== 8) return;
    const peer = {
      id: Buffer.from(ident), sessionId: Buffer.from(sess), timeline: tl, ttl, seen: Date.now(), gw,
      mep: mep && mep.length === 6 ? { address: `${mep[0]}.${mep[1]}.${mep[2]}.${mep[3]}`, port: mep.readUInt16BE(4) } : null,
    };
    const isNew = !this.peers.has(id);
    this.peers.set(id, peer);
    this.sawSessionTimeline(peer.sessionId, tl);
    if (isNew) this.emit('change');
  }

  prune() {
    const now = Date.now();
    let changed = false;
    for (const [id, p] of this.peers) if (now - p.seen > (p.ttl || TTL) * 1000 + 1000) { this.peers.delete(id); changed = true; }
    const live = new Set([...this.peers.values()].map((p) => idHex(p.sessionId)));
    for (const sid of this.sessions.keys()) if (!live.has(sid)) this.sessions.delete(sid);
    if (changed) this.emit('change');
  }

  // ---------- sessions ----------
  sawSessionTimeline(sid, tl) {
    if (sid.equals(this.sessionId)) {
      if (tl.beatOrigin > this.timeline.beatOrigin + 1e-7) { this.timeline = tl; this.emit('change'); }
      return;
    }
    const k = idHex(sid);
    let s = this.sessions.get(k);
    if (!s) {
      s = { id: Buffer.from(sid), timeline: tl, xform: null, measuring: false };
      this.sessions.set(k, s);
      this.measureSession(sid);
    } else if (tl.beatOrigin > s.timeline.beatOrigin) s.timeline = tl;
  }

  measureSession(sid, current = false) {
    const sidHex = idHex(sid);
    const cand = [...this.peers.values()].filter((p) => idHex(p.sessionId) === sidHex && p.mep);
    if (!cand.length) return;
    const peer = cand.find((p) => p.id.equals(sid)) || cand[0];
    const s = current ? null : this.sessions.get(sidHex);
    if (s) { if (s.measuring) return; s.measuring = true; }
    this.measure(peer, (offset) => {
      if (s) s.measuring = false;
      if (offset === null) { if (s && !current) this.sessions.delete(sidHex); return; }
      this.handleMeasurement(sid, offset);
    });
  }

  measure(peer, done) {
    const gw = peer.gw;
    const data = [];
    let tries = 0, timer = null, finished = false;
    const to = peer.mep;
    const sendPing = (extra) => {
      const parts = [LINK_HEADER, Buffer.from([PING]), entry(K.ht, i64(nowMicros()))];
      if (extra !== undefined) parts.push(entry(K.pgt, i64(extra)));
      gw.meas.send(Buffer.concat(parts), to.port, to.address);
    };
    const finish = (res) => { if (finished) return; finished = true; clearTimeout(timer); gw.pending = gw.pending.filter((h) => h !== handler); done(res); };
    const arm = () => {
      clearTimeout(timer);
      timer = setTimeout(() => {
        if (tries++ < 5) { sendPing(); arm(); } else finish(null);
      }, 50);
    };
    const handler = (msg) => {
      let e;
      try { e = parseEntries(msg, 9); } catch { return; }
      const sess = e.get(K.sess);
      if (!sess || !sess.equals(peer.sessionId)) { finish(null); return; }
      const host = nowMicros();
      const gt = e.has(K.gt) ? rdI64(e.get(K.gt)) : 0;
      const pgt = e.has(K.pgt) ? rdI64(e.get(K.pgt)) : 0;
      const ht = e.has(K.ht) ? rdI64(e.get(K.ht)) : 0;
      sendPing(gt);
      if (gt && ht) {
        data.push(gt - (host + ht) / 2);
        if (pgt) data.push((gt + pgt) / 2 - ht);
      }
      if (data.length > 100) finish(Math.round(median(data)));
      else arm();
    };
    gw.pending = gw.pending || [];
    gw.pending.push(handler);
    sendPing();
    arm();
  }

  handleMeasurement(sid, offset) {
    if (sid.equals(this.sessionId)) { this.xform = { intercept: offset }; this.emit('change'); return; }
    const k = idHex(sid);
    const s = this.sessions.get(k);
    if (!s) return;
    s.xform = { intercept: offset };
    const host = nowMicros();
    const curGhost = this.ghost(host);
    const newGhost = host + offset;
    const diff = newGhost - curGhost;
    if (diff > SESSION_EPS || (Math.abs(diff) < SESSION_EPS && Buffer.compare(sid, this.sessionId) < 0)) {
      // join the other (older) session
      const oldId = this.sessionId, oldTl = this.timeline, oldXf = this.xform;
      this.sessionId = Buffer.from(sid);
      this.xform = s.xform;
      this.timeline = s.timeline;
      this.sessions.delete(k);
      this.sessions.set(idHex(oldId), { id: oldId, timeline: oldTl, xform: oldXf, measuring: false });
      this.broadcast();
      this.emit('change');
      this.emit('joined');
    }
  }

  onMeasurement(msg, rinfo, gw) {
    if (msg.length < 9 || !msg.subarray(0, 8).equals(LINK_HEADER)) return;
    const type = msg.readUInt8(8);
    if (type === PING) {
      if (msg.length - 9 > 32) return;
      const pong = Buffer.concat([LINK_HEADER, Buffer.from([PONG]), entry(K.sess, this.sessionId), entry(K.gt, i64(this.ghost())), msg.subarray(9)]);
      try { gw.meas.send(pong, rinfo.port, rinfo.address); } catch { /* ignore */ }
    } else if (type === PONG) {
      for (const h of [...(gw.pending || [])]) h(msg);
    }
  }

  /** Snapshot for the renderer. */
  state() {
    const host = nowMicros();
    return {
      enabled: this.running,
      peers: this.numPeers(),
      bpm: this.timeline.bpm,
      beat: this.beatAt(host),
      epochMs: performance.timeOrigin + performance.now(),
    };
  }
}

export { tlBeats, tlTime };
