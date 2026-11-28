import { Channel, crossfaderGains } from './mixer.js';

export class AudioEngine {
  async init() {
    const ctx = new AudioContext({ latencyHint: 'interactive' });
    this.ctx = ctx;
    await ctx.audioWorklet.addModule(new URL('./deck-processor.js', import.meta.url));

    this.masterBus = ctx.createGain();
    this.masterVol = ctx.createGain();
    this.limiter = ctx.createDynamicsCompressor();
    this.limiter.threshold.value = -1.5;
    this.limiter.knee.value = 0;
    this.limiter.ratio.value = 20;
    this.limiter.attack.value = 0.002;
    this.limiter.release.value = 0.12;
    this.masterOut = ctx.createGain();
    this.masterBus.connect(this.masterVol).connect(this.limiter).connect(this.masterOut);
    this.masterOut.connect(ctx.destination);

    const split = ctx.createChannelSplitter(2);
    this.mL = ctx.createAnalyser();
    this.mR = ctx.createAnalyser();
    this.mL.fftSize = this.mR.fftSize = 1024;
    this.masterOut.connect(split);
    split.connect(this.mL, 0);
    split.connect(this.mR, 1);
    this._buf = new Float32Array(1024);

    // Headphone (cue) bus -> separate output device via MediaStream + <audio>.setSinkId
    this.cueBus = ctx.createGain();
    this.cueMixCue = ctx.createGain();
    this.cueMixMaster = ctx.createGain();
    this.headVol = ctx.createGain();
    this.cueBus.connect(this.cueMixCue).connect(this.headVol);
    this.masterOut.connect(this.cueMixMaster).connect(this.headVol);
    this.headDest = ctx.createMediaStreamDestination();
    this.headVol.connect(this.headDest);
    this.headAudio = new Audio();
    this.headAudio.srcObject = this.headDest.stream;
    this.headAudio.muted = true;
    this.headDevice = '';

    // Recorder taps the master output
    this.recorder = new AudioWorkletNode(ctx, 'recorder-processor', { numberOfInputs: 1, numberOfOutputs: 0, channelCount: 2, channelCountMode: 'explicit' });
    this.masterOut.connect(this.recorder);

    this.channels = [];
    this.xfader = 0;
    this.xfCurve = 'smooth';
    this.setMasterVolume(0.8);
    this.setCueMix(0.25);
    this.setHeadVolume(0.8);
  }

  addChannel(getBpm) {
    const ch = new Channel(this, getBpm);
    this.channels.push(ch);
    this.applyCrossfader();
    return ch;
  }

  setCrossfader(x) { this.xfader = x; this.applyCrossfader(); }
  setCrossfaderCurve(c) { this.xfCurve = c; this.applyCrossfader(); }
  applyCrossfader() {
    const [a, b] = crossfaderGains(this.xfader, this.xfCurve);
    if (this.channels[0]) this.channels[0].setXfadeGain(a);
    if (this.channels[1]) this.channels[1].setXfadeGain(b);
  }

  setMasterVolume(v) {
    this.masterVolValue = v;
    this.masterVol.gain.setTargetAtTime(Math.pow(v, 2) * 1.4, this.ctx.currentTime, 0.01);
  }
  setCueMix(v) {
    // 0 = cue only, 1 = master only
    this.cueMixValue = v;
    const t = this.ctx.currentTime;
    this.cueMixCue.gain.setTargetAtTime(Math.cos(v * Math.PI / 2), t, 0.01);
    this.cueMixMaster.gain.setTargetAtTime(Math.sin(v * Math.PI / 2), t, 0.01);
  }
  setHeadVolume(v) {
    this.headVolValue = v;
    this.headVol.gain.setTargetAtTime(Math.pow(v, 2) * 1.2, this.ctx.currentTime, 0.01);
  }

  masterPeak() {
    let pl = 0, pr = 0;
    this.mL.getFloatTimeDomainData(this._buf);
    for (let i = 0; i < this._buf.length; i++) { const a = Math.abs(this._buf[i]); if (a > pl) pl = a; }
    this.mR.getFloatTimeDomainData(this._buf);
    for (let i = 0; i < this._buf.length; i++) { const a = Math.abs(this._buf[i]); if (a > pr) pr = a; }
    return [pl, pr];
  }

  async listOutputs() {
    try {
      const devs = await navigator.mediaDevices.enumerateDevices();
      return devs.filter((d) => d.kind === 'audiooutput');
    } catch {
      return [];
    }
  }

  async setMasterDevice(id) {
    if (typeof this.ctx.setSinkId !== 'function') throw new Error('Ausgabegerät-Wahl wird nicht unterstützt');
    await this.ctx.setSinkId(id || '');
  }

  async setHeadphoneDevice(id) {
    this.headDevice = id || '';
    if (!id) {
      this.headAudio.muted = true;
      this.headAudio.pause();
      return;
    }
    if (typeof this.headAudio.setSinkId === 'function') await this.headAudio.setSinkId(id);
    this.headAudio.muted = false;
    await this.headAudio.play().catch(() => {});
  }

  resume() {
    if (this.ctx.state !== 'running') return this.ctx.resume();
  }
}
