/*
 * AIFF / AIFF-C (uncompressed) -> WAV conversion, because Chromium's decoder
 * does not support AIFF, which is common in DJ libraries.
 */

function readExtended(v, o) {
  // 80-bit IEEE 754 extended precision (big endian)
  const exp = ((v.getUint8(o) & 0x7f) << 8) | v.getUint8(o + 1);
  const hi = v.getUint32(o + 2);
  const lo = v.getUint32(o + 6);
  if (exp === 0 && hi === 0 && lo === 0) return 0;
  const sign = v.getUint8(o) & 0x80 ? -1 : 1;
  return sign * (hi * Math.pow(2, exp - 16383 - 31) + lo * Math.pow(2, exp - 16383 - 63));
}

export function isAiff(buf) {
  if (buf.byteLength < 12) return false;
  const v = new DataView(buf);
  const tag = (o) => String.fromCharCode(v.getUint8(o), v.getUint8(o + 1), v.getUint8(o + 2), v.getUint8(o + 3));
  return tag(0) === 'FORM' && (tag(8) === 'AIFF' || tag(8) === 'AIFC');
}

export function aiffToWav(buf) {
  const v = new DataView(buf);
  const tag = (o) => String.fromCharCode(v.getUint8(o), v.getUint8(o + 1), v.getUint8(o + 2), v.getUint8(o + 3));
  const isAifc = tag(8) === 'AIFC';
  let channels = 0, frames = 0, bits = 0, rate = 0, littleEndian = false, dataOffset = -1, dataLen = 0;
  let o = 12;
  while (o + 8 <= buf.byteLength) {
    const id = tag(o);
    const size = v.getUint32(o + 4);
    const body = o + 8;
    if (id === 'COMM') {
      channels = v.getUint16(body);
      frames = v.getUint32(body + 2);
      bits = v.getUint16(body + 6);
      rate = readExtended(v, body + 8);
      if (isAifc) {
        const comp = tag(body + 18);
        if (comp === 'sowt') littleEndian = true;
        else if (comp !== 'NONE' && comp !== 'twos' && comp !== 'in24' && comp !== 'in32') {
          throw new Error(`AIFF-C-Kompression „${comp}“ wird nicht unterstützt`);
        }
      }
    } else if (id === 'SSND') {
      const offset = v.getUint32(body);
      dataOffset = body + 8 + offset;
      dataLen = size - 8 - offset;
    }
    o = body + size + (size & 1);
  }
  if (!channels || dataOffset < 0) throw new Error('Ungültige AIFF-Datei');
  const bytes = Math.ceil(bits / 8);
  const n = Math.min(frames * channels, Math.floor(Math.min(dataLen, buf.byteLength - dataOffset) / bytes));
  // write 16-bit or 24-bit WAV (keeping resolution up to 24 bit)
  const outBytes = bytes >= 3 ? 3 : 2;
  const out = new ArrayBuffer(44 + n * outBytes);
  const w = new DataView(out);
  const str = (p, s) => { for (let i = 0; i < 4; i++) w.setUint8(p + i, s.charCodeAt(i)); };
  str(0, 'RIFF'); w.setUint32(4, 36 + n * outBytes, true); str(8, 'WAVE');
  str(12, 'fmt '); w.setUint32(16, 16, true); w.setUint16(20, 1, true); w.setUint16(22, channels, true);
  w.setUint32(24, Math.round(rate), true); w.setUint32(28, Math.round(rate) * channels * outBytes, true);
  w.setUint16(32, channels * outBytes, true); w.setUint16(34, outBytes * 8, true);
  str(36, 'data'); w.setUint32(40, n * outBytes, true);
  const src = new Uint8Array(buf, dataOffset);
  const dst = new Uint8Array(out, 44);
  for (let i = 0; i < n; i++) {
    const s = i * bytes;
    const d = i * outBytes;
    if (bytes === 1) {
      // 8-bit AIFF is signed
      const val = (src[s] << 24) >> 24;
      const x = val * 256;
      dst[d] = x & 0xff; dst[d + 1] = (x >> 8) & 0xff;
    } else if (littleEndian) {
      // already little endian: copy the most significant bytes
      for (let k = 0; k < outBytes; k++) dst[d + k] = src[s + bytes - outBytes + k];
    } else {
      // big endian -> little endian, keep the top outBytes bytes
      for (let k = 0; k < outBytes; k++) dst[d + k] = src[s + outBytes - 1 - k];
    }
  }
  return out;
}
