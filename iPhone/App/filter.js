// Sukut for iPhone: filters the sound of web pages. Runs before the page's own scripts, in every frame.
//
// iPhone gives apps no direct way to change the sound of a streamed video, so this script:
//   1. keeps every player muted, so the original sound is never heard while Sukut is on,
//   2. copies the compressed sound as the page hands it to the player, or reads the video file,
//   3. decodes it ahead of time and sends it to the app, where the Sukut engine removes the music,
//   4. plays the filtered sound in step with the picture.
// If a sound cannot be filtered it stays muted and the app is told why. Sound stays in memory.
(() => {
  'use strict';
  const bridge = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.sukut;
  if (window.__sukut || !bridge) return;
  const send = message => bridge.postMessage(message);

  const RATE = 48000;
  const WARM = 0.5;          // seconds the engine hears before the first sound that is used
  const AHEAD = 8;           // seconds filtered ahead of a playing video
  const AHEAD_IDLE = 2.5;    // the same for a paused or preloaded video
  const PIECE = 0.24;        // seconds in one scheduled piece
  const MAX_DRIFT = 0.045;   // seconds between sound and picture before the sound restarts
  const KEEP_BYTES = 48e6;   // compressed sound kept per video

  const S = { on: true, splices: 0, underruns: 0, resyncs: 0, errors: [], types: [] };
  Object.defineProperty(window, '__sukut', { value: S });
  const note = (where, problem) => { if (S.errors.length < 30) S.errors.push(where + ': ' + (problem && problem.message || problem)); };
  const descriptor = (type, name) => { for (let p = type && type.prototype; p; p = Object.getPrototypeOf(p)) { const d = Object.getOwnPropertyDescriptor(p, name); if (d) return { d, p }; } return null; };
  // Replaces a method where it is defined. iPhone's Managed classes may inherit theirs.
  const replace = (type, name, wrap) => { const f = type && descriptor(type, name); if (!f || typeof f.d.value !== 'function' || f.d.value.sukut) return; const made = wrap(f.d.value); made.sukut = true; Object.defineProperty(f.p, name, { ...f.d, value: made }); };

  // ---------------------------------------------------------------- compressed sound, in time order
  const before = (list, t) => { let a = 0, b = list.length; while (a < b) { const m = (a + b) >> 1; if (list[m].t <= t) a = m + 1; else b = m; } return a - 1; };

  class Packets {
    constructor() { this.list = []; this.bytes = 0; this.ended = false; this.onchange = null; }
    add(p) {
      const list = this.list; let at = list.length, drop = 0;
      if (at && p.t < list[at - 1].t + list[at - 1].d * 0.5) {
        at = before(list, p.t - p.d * 0.5) + 1;
        while (at + drop < list.length && list[at + drop].t < p.t + p.d * 0.5) { this.bytes -= list[at + drop].data.length; drop++; }
        if (this.onreplace) this.onreplace(p.t, p.t + p.d);
      }
      if (at === list.length) list.push(p); else list.splice(at, drop, p);
      this.bytes += p.data.length;
    }
    remove(from, to) { this.list = this.list.filter(p => { const keep = p.t + p.d <= from || p.t >= to; if (!keep) this.bytes -= p.data.length; return keep; }); }
    trim(now) { while (this.bytes > KEEP_BYTES && this.list.length && this.list[0].t < now - 30) this.bytes -= this.list.shift().data.length; }
    // Index of the packet that is heard at `t`, or -1.
    find(t) { let i = before(this.list, t + 0.012); if (i < 0) return this.list.length && this.list[0].t < t + 0.08 ? 0 : -1; const p = this.list[i]; if (t < p.t + p.d + 0.012) return i; return i + 1 < this.list.length && this.list[i + 1].t < t + 0.08 ? i + 1 : -1; }
    joined(i) { const a = this.list[i], b = this.list[i + 1]; return b && Math.abs(b.t - a.t - a.d) < 0.03; }
  }

  // ---------------------------------------------------------------- reading WebM, MP4, MP3 and AAC
  const join = (a, b) => { if (!a.length) return b; const n = new Uint8Array(a.length + b.length); n.set(a); n.set(b, a.length); return n; };
  const opusSeconds = d => { const c = d[0] >> 3, size = c < 12 ? [10, 20, 40, 60][c & 3] : c < 16 ? [10, 20][c & 1] : [2.5, 5, 10, 20][c & 3], k = d[0] & 3; return (k === 0 ? 1 : k < 3 ? 2 : d[1] & 63) * size / 1000; };

  // Real length of the sound in a packet. The time a file states can be longer, which means a gap follows.
  const seconds = p => p.c && (p.c.codec === 'opus' ? opusSeconds(p.data) : p.c.unit) || p.d;

  class WebM {
    constructor(out) { this.out = out; this.reset(); this.audio = null; this.config = null; }
    reset() { this.buffer = new Uint8Array(0); this.cluster = 0; }
    static number(b, p, id) { const f = b[p]; let l = 1; while (l <= 8 && !(f & (0x80 >> (l - 1)))) l++; if (l > 8 || p + l > b.length) return null; let v = id ? f : f & (0xff >> l), open = !id && v === (0xff >> l); for (let i = 1; i < l; i++) { v = v * 256 + b[p + i]; if (b[p + i] !== 255) open = false; } return { v, l, open }; }
    static unsigned(b) { let v = 0; for (const x of b) v = v * 256 + x; return v; }
    push(bytes) {
      let b = this.buffer = join(this.buffer, bytes), p = 0;
      for (;;) {
        const id = WebM.number(b, p, true), size = id && WebM.number(b, p + id.l, false); if (!size) break;
        const at = p + id.l + size.l, enter = id.v === 0x18538067 || id.v === 0x1F43B675 || id.v === 0xA0;
        if (enter || size.open) { p = at; continue; }
        if (at + size.v > b.length) break;
        const e = b.subarray(at, at + size.v);
        if (id.v === 0x1A45DFA3) this.cluster = 0;
        else if (id.v === 0x1654AE6B) this.tracks(e);
        else if (id.v === 0xE7) this.cluster = WebM.unsigned(e) / 1000;
        else if (id.v === 0xA3 || id.v === 0xA1) this.block(e);
        p = at + size.v;
      }
      this.buffer = b.slice(p);
    }
    each(b, f) { for (let p = 0; p < b.length;) { const id = WebM.number(b, p, true), size = id && WebM.number(b, p + id.l, false); if (!size) return; const at = p + id.l + size.l; f(id.v, b.subarray(at, at + size.v)); p = at + size.v; } }
    tracks(b) {
      this.each(b, (id, entry) => {
        if (id !== 0xAE) return; const t = { rate: RATE, channels: 2 };
        this.each(entry, (k, e) => { if (k === 0xD7) t.number = WebM.unsigned(e); else if (k === 0x86) t.codec = String.fromCharCode(...e); else if (k === 0x63A2) t.head = e.slice(); else if (k === 0xE1) this.each(e, (n, v) => { if (n === 0x9F) t.channels = WebM.unsigned(v); else if (n === 0xB5) t.rate = v.length === 8 ? new DataView(v.buffer, v.byteOffset).getFloat64(0) : new DataView(v.buffer, v.byteOffset).getFloat32(0); }); });
        if (!t.codec || t.codec[0] !== 'A') return; this.audio = t.number;
        this.config = t.codec === 'A_OPUS' ? { codec: 'opus', sampleRate: RATE, numberOfChannels: t.head && t.head[9] || t.channels, description: t.head } : t.codec === 'A_VORBIS' ? { codec: 'vorbis', sampleRate: t.rate, numberOfChannels: t.channels, description: t.head } : null;
        this.out.config(this.config, t.codec);
      });
    }
    block(e) {
      const track = WebM.number(e, 0, false); if (!track || track.v !== this.audio || !this.config || (e[track.l + 2] & 6)) return;
      const t = this.cluster + ((e[track.l] << 8 | e[track.l + 1]) << 16 >> 16) / 1000, data = e.slice(track.l + 3);
      this.out.packet(t, this.config.codec === 'opus' ? opusSeconds(data) : 0.02, data);
    }
  }

  const word = (b, p) => (b[p] * 16777216) + (b[p + 1] << 16 | b[p + 2] << 8 | b[p + 3]);
  const long = (b, p) => word(b, p) * 4294967296 + word(b, p + 4);
  const name = (b, p) => String.fromCharCode(b[p], b[p + 1], b[p + 2], b[p + 3]);
  const boxes = function* (b, p = 0, end = b.length) { while (p + 8 <= end) { let n = word(b, p), h = 8; if (n === 1) { n = long(b, p + 8); h = 16; } else if (n === 0) n = end - p; if (n < h) return; yield { type: name(b, p + 4), from: p + h, to: Math.min(end, p + n), start: p, size: n }; p += n; } };
  const inside = (b, box, ...path) => { let at = { from: box ? box.from : 0, to: box ? box.to : b.length }; for (const want of path) { at = [...boxes(b, at.from, at.to)].find(x => x.type === want); if (!at) return null; } return at; };

  class Mp4 {
    // `file` is set when the whole file is read in order, so its own index can be used.
    constructor(out, file) { this.out = out; this.file = file; this.buffer = new Uint8Array(0); this.offset = 0; this.track = null; this.moof = null; }
    reset() { this.buffer = new Uint8Array(0); this.moof = null; }
    push(bytes) {
      this.buffer = join(this.buffer, bytes); let p = 0; const b = this.buffer;
      while (p + 16 <= b.length) {
        let n = word(b, p); const type = name(b, p + 4); if (n === 1) n = long(b, p + 8);
        if (this.file && type === 'mdat' && !this.moof) { this.file.data(this.offset + p, n || Infinity); break; }
        if (n === 0 || p + n > b.length) break; const box = b.subarray(p, p + n);
        if (type === 'moov') this.movie(box); else if (type === 'moof') this.moof = { box: box.slice(), start: this.offset + p }; else if (type === 'mdat' && this.moof) { this.fragment(box, this.offset + p); this.moof = null; }
        p += n;
      }
      this.buffer = b.slice(p); this.offset += p;
    }
    movie(b) {
      const top = inside(b, null, 'moov'); this.track = null; const scale = inside(b, top, 'mvhd'); const movieScale = scale ? word(b, scale.from + (b[scale.from] ? 20 : 12)) : 1000;
      for (const trak of boxes(b, top.from, top.to)) {
        if (trak.type !== 'trak') continue; const handler = inside(b, trak, 'mdia', 'hdlr'); if (!handler || name(b, handler.from + 8) !== 'soun') continue;
        const tk = inside(b, trak, 'tkhd'), md = inside(b, trak, 'mdia', 'mdhd'), table = inside(b, trak, 'mdia', 'minf', 'stbl'), sd = table && inside(b, table, 'stsd'); if (!tk || !md || !sd) continue;
        const track = { id: word(b, tk.from + (b[tk.from] ? 20 : 12)), scale: word(b, md.from + (b[md.from] ? 20 : 12)), duration: 0, size: 0, shift: 0 };
        const entry = [...boxes(b, sd.from + 8, sd.to)][0]; if (!entry) continue; const config = this.codec(b, entry); this.config = config; this.out.config(config, entry.type); if (!config) return;
        const edit = inside(b, trak, 'edts', 'elst'); if (edit) { const v = b[edit.from], n = word(b, edit.from + 4); let p = edit.from + 8, empty = 0; for (let i = 0; i < n; i++) { const length = v ? long(b, p) : word(b, p), media = v ? long(b, p + 8) : word(b, p + 4); if (media === (v ? 18446744073709552000 : 4294967295)) empty += length / movieScale; else { track.shift = empty - media / track.scale; break; } p += v ? 20 : 12; } }
        const extends_ = inside(b, top, 'mvex'); if (extends_) for (const x of boxes(b, extends_.from, extends_.to)) if (x.type === 'trex' && word(b, x.from + 4) === track.id) { track.duration = word(b, x.from + 12); track.size = word(b, x.from + 16); }
        this.track = track; if (this.file) this.file.index(this.samples(b, table, track)); return;
      }
      this.out.config(null, 'none');
    }
    codec(b, entry) {
      const e = entry.from, version = b[e + 8] << 8 | b[e + 9], channels = b[e + 16] << 8 | b[e + 17], rate = word(b, e + 24) / 65536;
      if (entry.type === 'enca') return null; const kids = e + 28 + (version === 1 ? 16 : version === 2 ? 36 : 0); let found = null;
      for (const x of boxes(b, kids, entry.to)) { if (x.type === 'wave') { const y = inside(b, x, 'esds'); if (y) found = y; } else if (['esds', 'dOps', 'dfLa'].includes(x.type)) found = x; }
      if (entry.type === 'mp4a' && found) {
        let p = found.from + 4; const open = () => { const tag = b[p++]; let n = 0, x; do { x = b[p++]; n = n << 7 | x & 127; } while (x & 128); return { tag, n }; };
        let t = open(); if (t.tag !== 3) return null; const flags = b[p + 2]; p += 3; if (flags & 128) p += 2; if (flags & 64) p += b[p] + 1; if (flags & 32) p += 2; t = open(); if (t.tag !== 4) return null; const object = b[p]; p += 13;
        if (object === 0x6B || object === 0x69) return { codec: 'mp3', sampleRate: rate, numberOfChannels: channels }; t = open(); if (t.tag !== 5) return null; const description = b.slice(p, p + t.n);
        let kind = description[0] >> 3; if (kind === 31) kind = 32 + ((description[0] & 7) << 3 | description[1] >> 5); const i = (description[0] & 7) << 1 | description[1] >> 7;
        const hz = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350][i] || rate;
        return { codec: 'mp4a.40.' + kind, sampleRate: hz, numberOfChannels: (description[1] >> 3 & 15) || channels, description, ...([2, 5, 29].includes(kind) ? { unit: 1024 / hz } : {}) };
      }
      if (entry.type === 'Opus' && found) { const d = b.slice(found.from, found.to), head = new Uint8Array(8 + d.length); head.set([79, 112, 117, 115, 72, 101, 97, 100]); head.set(d, 8); head[8] = 1; head[10] = d[3]; head[11] = d[2]; head[12] = d[7]; head[13] = d[6]; head[14] = d[5]; head[15] = d[4]; head[16] = d[9]; head[17] = d[8]; return { codec: 'opus', sampleRate: RATE, numberOfChannels: d[1], description: head }; }
      if (entry.type === 'fLaC' && found) { const d = b.slice(found.from + 4, found.to), head = new Uint8Array(4 + d.length); head.set([102, 76, 97, 67]); head.set(d, 4); return { codec: 'flac', sampleRate: rate, numberOfChannels: channels, description: head }; }
      if (entry.type === '.mp3') return { codec: 'mp3', sampleRate: rate, numberOfChannels: channels };
      return null;
    }
    samples(b, table, track) {
      const get = n => inside(b, table, n), sizes = get('stsz'), times = get('stts'), chunks = get('stsc'), short = get('stco'), wide = get('co64'), offsets = short || wide; if (!sizes || !times || !chunks || !offsets) return [];
      const same = word(b, sizes.from + 4), count = word(b, sizes.from + 8), out = []; let tp = times.from + 8, left = count && word(b, tp), step = count && word(b, tp + 4), t = 0, sample = 0;
      const runs = word(b, chunks.from + 4), total = word(b, offsets.from + 4); let run = 0;
      for (let c = 0; c < total && sample < count; c++) {
        while (run + 1 < runs && word(b, chunks.from + 8 + (run + 1) * 12) <= c + 1) run++;
        let at = short ? word(b, offsets.from + 8 + c * 4) : long(b, offsets.from + 8 + c * 8);
        for (let k = word(b, chunks.from + 12 + run * 12); k > 0 && sample < count; k--, sample++) { const size = same || word(b, sizes.from + 12 + sample * 4); while (!left) { tp += 8; left = word(b, tp); step = word(b, tp + 4); } out.push({ t: t / track.scale + track.shift, d: step / track.scale, at, size }); t += step; left--; at += size; }
      }
      return out;
    }
    fragment(mdat, position) {
      const track = this.track, b = this.moof.box; if (!track) return; const top = inside(b, null, 'moof');
      for (const traf of boxes(b, top.from, top.to)) {
        if (traf.type !== 'traf') continue; const h = inside(b, traf, 'tfhd'); if (!h || word(b, h.from + 4) !== track.id) continue;
        const flags = word(b, h.from) & 0xffffff; let p = h.from + 8, base = this.moof.start, length = track.duration, size = track.size; if (flags & 1) { base = long(b, p); p += 8; } if (flags & 2) p += 4; if (flags & 8) { length = word(b, p); p += 4; } if (flags & 16) size = word(b, p);
        const td = inside(b, traf, 'tfdt'); let t = td ? (b[td.from] ? long(b, td.from + 4) : word(b, td.from + 4)) : this.next || 0, at = base;
        for (const run of boxes(b, traf.from, traf.to)) {
          if (run.type !== 'trun') continue; const f = word(b, run.from) & 0xffffff, n = word(b, run.from + 4); let q = run.from + 8; if (f & 1) { at = base + (word(b, q) | 0); q += 4; } if (f & 4) q += 4;
          for (let i = 0; i < n; i++) { let d = length, s = size, shift = 0; if (f & 256) { d = word(b, q); q += 4; } if (f & 512) { s = word(b, q); q += 4; } if (f & 1024) q += 4; if (f & 2048) { shift = word(b, q) | 0; q += 4; } const from = at - position; if (from >= 0 && from + s <= mdat.length) this.out.packet((t + shift) / track.scale + track.shift, d / track.scale, mdat.slice(from, from + s)); at += s; t += d; }
        }
        this.next = t;
      }
    }
  }

  class Frames { // MP3 or AAC frames without a container
    constructor(out, mp3) { this.out = out; this.mp3 = mp3; this.reset(); this.known = ''; }
    reset() { this.buffer = new Uint8Array(0); this.t = 0; }
    push(bytes) {
      const b = this.buffer = join(this.buffer, bytes); let p = 0;
      while (p + 10 < b.length) {
        if (b[p] === 73 && b[p + 1] === 68 && b[p + 2] === 51) { const n = 10 + (b[p + 6] << 21 | b[p + 7] << 14 | b[p + 8] << 7 | b[p + 9]); if (p + n > b.length) break; p += n; continue; }
        const f = b[p] === 255 && (b[p + 1] & 0xE0) === 0xE0 && (this.mp3 ? this.mpeg(b, p) : this.adts(b, p)); if (!f) { p++; continue; } if (p + f.size > b.length) break;
        const key = f.config.sampleRate + '/' + f.config.numberOfChannels; if (key !== this.known) { this.known = key; this.out.config(f.config, f.config.codec); }
        this.out.packet(this.t, f.d, b.slice(p + (f.skip || 0), p + f.size)); this.t += f.d; p += f.size;
      }
      this.buffer = b.slice(p);
    }
    mpeg(b, p) { const v = b[p + 1] >> 3 & 3, layer = b[p + 1] >> 1 & 3, r = b[p + 2] >> 4, s = b[p + 2] >> 2 & 3; if (v === 1 || layer !== 1 || r === 0 || r === 15 || s === 3) return null; const one = v === 3, kb = (one ? [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320] : [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160])[r], rate = [44100, 48000, 32000][s] / (one ? 1 : v === 2 ? 2 : 4); return { size: Math.floor((one ? 144000 : 72000) * kb / rate) + (b[p + 2] >> 1 & 1), d: (one ? 1152 : 576) / rate, config: { codec: 'mp3', sampleRate: rate, numberOfChannels: b[p + 3] >> 6 === 3 ? 1 : 2 } }; }
    adts(b, p) { if (b[p + 1] & 6) return null; const kind = (b[p + 2] >> 6) + 1, i = b[p + 2] >> 2 & 15, channels = (b[p + 2] & 1) << 2 | b[p + 3] >> 6, rate = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350][i], size = (b[p + 3] & 3) << 11 | b[p + 4] << 3 | b[p + 5] >> 5; return rate && size > 7 ? { size, skip: b[p + 1] & 1 ? 7 : 9, d: 1024 / rate, config: { codec: 'mp4a.40.' + kind, sampleRate: rate, numberOfChannels: channels || 2, description: new Uint8Array([kind << 3 | i >> 1, (i & 1) << 7 | channels << 3]) } } : null; }
  }

  // ---------------------------------------------------------------- streamed video: copy what the page appends
  const streams = new WeakMap(), parts = new WeakMap(), blobs = new Map();
  class Stream {
    constructor(source) { this.source = source; this.packets = new Packets(); this.problem = ''; this.hasAudio = false; }
    get duration() { return this.source.duration; }
    get complete() { return this.source.readyState === 'ended'; }
    need() {}
  }
  class Part { // one SourceBuffer
    constructor(stream, buffer, type) { this.stream = stream; this.buffer = buffer; this.config_ = null; this.shift = 0; this.last = null; this.kind(type); }
    kind(type) { this.type = type; const webm = /webm/i.test(type), sound = /^audio\//i.test(type) || /mp4a|opus|vorbis|flac|ac-3|ec-3|mp3/i.test(type); this.reader = webm ? new WebM(this) : /mp4/i.test(type) ? new Mp4(this) : /mpeg/i.test(type) ? new Frames(this, true) : /aac/i.test(type) ? new Frames(this, false) : null; if (sound) this.stream.hasAudio = true; if (sound && !this.reader) this.stream.problem = 'format'; }
    config(c, found) { this.config_ = c; if (c) this.stream.problem = ''; else if (found !== 'none') this.stream.problem = found === 'enca' ? 'protected' : 'format'; }
    packet(t, d, data) {
      const b = this.buffer; let offset = 0; try { offset = b.timestampOffset || 0; if (b.mode === 'sequence') { if (this.fresh) { this.shift = this.start - t; this.fresh = false; } offset = this.shift; } } catch (e) {}
      t += offset; if (t + d <= this.low || t >= this.high) return; this.last = t + d; this.stream.packets.add({ t, d, data, c: this.config_ });
    }
    append(bytes) { if (!this.reader) return; const b = this.buffer; this.low = b.appendWindowStart || 0; this.high = b.appendWindowEnd || Infinity; const o = b.timestampOffset; if (this.fresh === undefined || o !== this.seen) { this.fresh = true; this.start = o || this.last || 0; } this.reader.push(bytes); this.seen = b.timestampOffset; }
  }
  for (const M of [window.ManagedMediaSource, window.MediaSource]) replace(M, 'addSourceBuffer', original => function (type) {
    const buffer = original.apply(this, arguments);
    try { let s = streams.get(this); if (!s) streams.set(this, s = new Stream(this)); S.types.push(String(type)); parts.set(buffer, new Part(s, buffer, String(type))); } catch (e) { note('stream', e); }
    return buffer;
  });
  for (const B of [window.ManagedSourceBuffer, window.SourceBuffer]) {
    replace(B, 'appendBuffer', original => function (data) {
      const part = parts.get(this); let copy = null; if (part) try { copy = data instanceof ArrayBuffer ? new Uint8Array(data.slice(0)) : new Uint8Array(data.buffer, data.byteOffset, data.byteLength).slice(); } catch (e) { note('copy', e); }
      const result = original.apply(this, arguments); if (copy) try { part.append(copy); } catch (e) { note('read', e); part.reader && part.reader.reset(); } return result;
    });
    replace(B, 'abort', original => function () { const r = original.apply(this, arguments), p = parts.get(this); if (p && p.reader) { p.reader.reset(); p.fresh = undefined; } return r; });
    replace(B, 'changeType', original => function (type) { const r = original.apply(this, arguments), p = parts.get(this); if (p) p.kind(String(type)); return r; });
    replace(B, 'remove', original => function (from, to) { const r = original.apply(this, arguments), p = parts.get(this); if (p && p.stream.hasAudio && /audio|mp4a|opus/i.test(p.type)) p.stream.packets.remove(from, to); return r; });
  }
  for (const M of [window.ManagedMediaSource, window.MediaSource]) if (M && M.canConstructInDedicatedWorker) try { Object.defineProperty(M, 'canConstructInDedicatedWorker', { value: false }); } catch (e) {}
  { const make = URL.createObjectURL; URL.createObjectURL = function (object) { const u = make.apply(this, arguments); blobs.set(u, object); if (blobs.size > 60) blobs.delete(blobs.keys().next().value); return u; }; }

  // ---------------------------------------------------------------- ordinary video and sound files
  const access = new Map();
  class FileReader_ { // an MP4 or WebM the page may read: fetched in order, only as far as needed
    constructor(url) { this.url = url; this.packets = new Packets(); this.problem = ''; this.hasAudio = true; this.duration = NaN; this.table = null; this.wanted = 0; this.early = 6; this.run(0); }
    get complete() { return !this.plain || !!this.finished; }
    config(c, found) { this.c = c; if (!c) this.problem = found === 'none' ? 'silent' : found === 'enca' ? 'protected' : 'format'; }
    packet(t, d, data) { this.packets.add({ t, d, data, c: this.c }); }
    index(list) { this.table = list.length ? list : null; if (list.length) this.duration = list.at(-1).t + list.at(-1).d; }
    data(at, size) { this.body = { at, end: at + size }; }
    async open(from) {
      const host = new URL(this.url, location.href).host, modes = access.has(host) ? [access.get(host)] : ['include', 'omit'];
      for (const credentials of modes) try { this.stop = new AbortController(); const r = await fetch(this.url, { credentials, signal: this.stop.signal, headers: from ? { Range: `bytes=${from}-` } : {} }); if (r.ok && (!from || r.status === 206)) { access.set(host, credentials); return r; } } catch (e) { if (e.name === 'AbortError') throw e; }
      throw new Error('not readable');
    }
    async run(from) {
      const turn = this.turn = (this.turn || 0) + 1;
      try {
        const reader = (await this.open(from)).body.getReader(); let at = from, held = new Uint8Array(0), next = 0; const mp4 = this.mp4 = this.mp4 || new Mp4(this, this);
        for (let first = !from; turn === this.turn;) {
          const { done, value } = await reader.read(); if (turn !== this.turn || done) break;
          if (first) { first = false; if (value[0] === 0x1A && value[1] === 0x45) return await this.inOrder(reader, value, turn); if (value.length > 8 && name(value, 4) !== 'ftyp') { reader.cancel().catch(() => {}); throw new Error('not MP4'); } }
          if (!this.body || !this.table) { mp4.push(value); at += value.length; if (this.problem) { reader.cancel().catch(() => {}); return; }
            if (this.body && !this.table) { if (this.body.end === Infinity) throw new Error('no index'); reader.cancel().catch(() => {}); const end = this.body.end; this.body = null; mp4.buffer = new Uint8Array(0); mp4.offset = end; await this.tail(end, turn); return; }
            if (!this.body) continue; held = mp4.buffer; mp4.buffer = new Uint8Array(0); next = this.first(this.body.at); if (at - held.length > this.body.at) next = this.first(at - held.length); }
          else { held = join(held, value); at += value.length; }
          const start = at - held.length; let i = Math.max(next, this.first(start)); for (; i < this.table.length && this.table[i].at + this.table[i].size <= at; i++) { const s = this.table[i]; if (!s.have && s.at >= start) { s.have = true; this.packet(s.t, s.d, held.slice(s.at - start, s.at - start + s.size)); } }
          next = i; if (i >= this.table.length) { reader.cancel().catch(() => {}); break; } const keep = Math.min(at, Math.max(start, this.table[i].at)); held = held.slice(keep - start);
          while (turn === this.turn && this.table[i].t > this.wanted + this.early) await wait(200);
        }
        if (turn === this.turn) this.idle = true;
      } catch (e) { if (turn === this.turn && e.name !== 'AbortError') { this.problem = 'unreadable'; note('reader', e); } }
    }
    async inOrder(reader, value, turn) { // WebM has no list of positions that every file fills in, so read it from the start
      this.plain = true; const webm = new WebM(this), list = this.packets; let done = false;
      while (turn === this.turn && !done) { webm.push(value); if (this.problem) { reader.cancel().catch(() => {}); return; } while (turn === this.turn && list.list.length && list.list.at(-1).t > this.wanted + this.early) await wait(200); ({ done, value } = await reader.read()); }
      this.finished = done;
    }
    async tail(end, turn) { const reader = (await this.open(end)).body.getReader(); for (;;) { const { done, value } = await reader.read(); if (done || turn !== this.turn) break; this.mp4.push(value); } if (!this.table) throw new Error('no index'); this.body = { at: 0, end }; this.mp4.buffer = new Uint8Array(0); this.run(this.table[0].at); }
    first(offset) { let a = 0, b = this.table.length; while (a < b) { const m = (a + b) >> 1; if (this.table[m].at < offset) a = m + 1; else b = m; } return a; }
    // The player moved. Continue from there if that part has not been read.
    need(t, playing) { this.wanted = t; this.early = playing ? 45 : 6; if (!this.table) return; const i = Math.max(0, before(this.table, t)); let k = i; while (k < this.table.length && this.table[k].have && this.table[k].t < t + 4) k++; if (k >= this.table.length || this.table[k].have) return; const busy = this.reading === k || Math.abs(this.table[k].t - (this.jump ?? -1e9)) < 0.5; const near = !this.idle && this.packets.list.length && this.table[k].t - this.packets.list.at(-1).t < 8 && this.table[k].t >= this.packets.list.at(-1).t; if (busy || near || !this.body || !this.packets.list.length) return; this.jump = this.table[k].t; this.idle = false; if (this.stop) this.stop.abort(); this.run(this.table[k].at); }
    close() { this.turn = -1; if (this.stop) this.stop.abort(); }
  }
  class AppFile { // everything else: the app reads the file, filters it and returns only the result
    constructor(url) { this.url = url; this.direct = true; this.packets = null; this.problem = ''; this.hasAudio = true; this.duration = NaN; this.id = newId(); this.ready = false; this.open(); }
    get complete() { return true; }
    async open() { try { let data; if (/^(blob|data):/.test(this.url)) { const blob = blobs.get(this.url) || await (await fetch(this.url)).blob(); if (blob.size > 60e6) throw new Error('too large'); data = toBase64(new Uint8Array(await blob.arrayBuffer())); } const r = await send({ op: 'open', id: this.id, url: data ? '' : this.url, data, page: location.href }); this.duration = r.duration; this.ready = true; } catch (e) { this.problem = 'unreadable'; note('file', e); } }
    need() {}
    close() { send({ op: 'close', id: this.id }).catch(() => {}); }
  }

  // ---------------------------------------------------------------- decoding and filtering
  const wait = ms => new Promise(done => setTimeout(done, ms));
  let ids = 0; const page = Math.random().toString(36).slice(2, 10), newId = () => page + '-' + (++ids);
  const toBase64 = u => { if (u.toBase64) return u.toBase64(); let s = ''; for (let i = 0; i < u.length; i += 0x8000) s += String.fromCharCode.apply(null, u.subarray(i, i + 0x8000)); return btoa(s); };
  const fromBase64 = s => { if (Uint8Array.fromBase64) return Uint8Array.fromBase64(s); const b = atob(s), u = new Uint8Array(b.length); for (let i = 0; i < b.length; i++) u[i] = b.charCodeAt(i); return u; };

  class Resampler { // to 48 kHz, 24-point windowed sinc
    constructor(rate) {
      this.step = rate / RATE; this.N = 24; this.P = 512; const cut = Math.min(1, RATE / rate) * 0.97, half = this.N / 2; this.table = new Float32Array((this.P + 1) * this.N);
      for (let p = 0; p <= this.P; p++) { let sum = 0; for (let k = 0; k < this.N; k++) { const x = k - half + 1 - p / this.P, a = Math.PI * x * cut, w = Math.abs(x) < half ? 0.42 + 0.5 * Math.cos(Math.PI * x / half) + 0.08 * Math.cos(2 * Math.PI * x / half) : 0; sum += this.table[p * this.N + k] = (x === 0 ? cut : Math.sin(a) / (Math.PI * x)) * w; } for (let k = 0; k < this.N; k++) this.table[p * this.N + k] /= sum; }
      this.pos = 0; this.hold = [new Float32Array(half - 1), new Float32Array(half - 1)];
    }
    run(left, right) {
      const input = [left, right].map((x, c) => { const n = new Float32Array(this.hold[c].length + x.length); n.set(this.hold[c]); n.set(x, this.hold[c].length); return n; }), size = input[0].length, count = Math.max(0, Math.ceil((size - this.N + 1 - this.pos) / this.step)), out = [new Float32Array(count), new Float32Array(count)]; let pos = this.pos;
      for (let i = 0; i < count; i++, pos += this.step) { const at = Math.floor(pos), row = Math.round((pos - at) * this.P) * this.N; let a = 0, b = 0; for (let k = 0; k < this.N; k++) { const w = this.table[row + k]; a += input[0][at + k] * w; b += input[1][at + k] * w; } out[0][i] = a; out[1][i] = b; }
      const used = Math.min(Math.floor(pos), size); this.pos = pos - used; this.hold = input.map(x => x.slice(used)); return out;
    }
  }

  const planes = audio => { // AudioData to two Float32 channels
    const n = audio.numberOfFrames, c = audio.numberOfChannels, out = []; try { for (let k = 0; k < c; k++) { const f = new Float32Array(n); audio.copyTo(f, { planeIndex: k, format: 'f32-planar' }); out.push(f); } } catch (e) { out.length = 0; const f = new Float32Array(n * c); audio.copyTo(f, { planeIndex: 0, format: 'f32' }); for (let k = 0; k < c; k++) { const g = new Float32Array(n); for (let i = 0; i < n; i++) g[i] = f[i * c + k]; out.push(g); } }
    if (c === 1) return [out[0], out[0]]; if (c < 5) return [out[0], out[1]];
    const l = out[0], r = out[1]; for (let i = 0; i < n; i++) { const m = 0.707 * out[2][i]; l[i] = 0.6 * (l[i] + m + 0.707 * out[c - 2][i]); r[i] = 0.6 * (r[i] + m + 0.707 * out[c - 1][i]); } return [l, r];
  };
  const pack = (l, r) => { const o = new Int16Array(l.length * 2); for (let i = 0; i < l.length; i++) { o[2 * i] = Math.max(-32768, Math.min(32767, Math.round(l[i] * 32768))); o[2 * i + 1] = Math.max(-32768, Math.min(32767, Math.round(r[i] * 32768))); } return o; };
  const filter = async (id, pcm, end) => { const r = await send({ op: 'filter', id, audio: toBase64(new Uint8Array(pcm.buffer, pcm.byteOffset, pcm.byteLength)), end: !!end }); const u = fromBase64(r.audio); return new Int16Array(u.buffer, u.byteOffset, u.byteLength >> 1); };

  class Sound { // filtered sound by media time, 16-bit stereo
    constructor() { this.blocks = []; }
    add(t, pcm) { if (!pcm.length) return; const b = { t, n: pcm.length / 2, pcm }; this.cut(t, t + b.n / RATE); this.blocks.splice(before(this.blocks, t) + 1, 0, b); }
    cut(from, to) { const e = 0.001; if (!this.blocks.some(b => b.t < to - e && b.t + b.n / RATE > from + e)) return; const out = []; for (const b of this.blocks) { const end = b.t + b.n / RATE; if (end <= from + e || b.t >= to - e) { out.push(b); continue; } if (b.t < from) { const n = Math.round((from - b.t) * RATE); out.push({ t: b.t, n, pcm: b.pcm.slice(0, n * 2) }); } if (end > to) { const k = Math.round((to - b.t) * RATE); out.push({ t: b.t + k / RATE, n: b.n - k, pcm: b.pcm.slice(k * 2) }); } } this.blocks = out.filter(b => b.n > 0); }
    until(t) { let i = before(this.blocks, t + 0.004), end = t; for (; i >= 0 && i < this.blocks.length; i++) { const b = this.blocks[i]; if (b.t > end + 0.004) break; end = Math.max(end, b.t + b.n / RATE); } return end; }
    trim(now) { this.blocks = this.blocks.filter(b => b.t < 4 || (b.t + b.n / RATE > now - 15 && b.t < now + 40)); }
    read(t, frames) { const l = new Float32Array(frames), r = new Float32Array(frames); for (let i = Math.max(0, before(this.blocks, t)); i < this.blocks.length; i++) { const b = this.blocks[i], o = Math.round((b.t - t) * RATE); if (o >= frames) break; for (let k = Math.max(0, -o), end = Math.min(b.n, frames - o); k < end; k++) { l[o + k] = b.pcm[2 * k] / 32768; r[o + k] = b.pcm[2 * k + 1] / 32768; } } return [l, r]; }
  }

  class Feed { // decodes and filters one unbroken stretch, starting at `start`
    constructor(item, start) { this.item = item; this.source = item.source; this.sound = item.sound; this.start = start; this.gaps = []; this.sentSeconds = this.decoded = this.skip = 0; this.id = newId(); this.at = start; this.done = this.closed = false; this.limit = start; this.waiting = [[], []]; this.count = 0; this.busy = 0; this.began = null; this.queue = Promise.resolve(); if (this.source.direct) return; const list = this.source.packets.list; let i = this.source.packets.find(start); this.first = list[i]; while (i > 0 && list[i].t > start - WARM && this.source.packets.joined(i - 1) && list[i - 1].c === list[i].c) i--; this.next = list[i]; this.clock = this.firstTime = this.next.t; if (this.firstTime > start) { this.firstTime = start; this.clock = start; } this.follow(this.next); }
    // Decoders only count samples. Note where the stream's own times jump, so a gap stays a gap and never moves the sound that follows.
    follow(p) { const jump = p.t - this.clock; if (Math.abs(jump) > 0.012) { this.gaps.push({ at: Math.round(this.sentSeconds * RATE), n: Math.round(jump * RATE) }); this.clock = p.t; } this.clock += seconds(p); this.sentSeconds += seconds(p); }
    run(limit) { this.limit = limit; if (!this.running && !this.done && !this.closed) { this.running = true; (this.source.direct ? this.read() : this.decode()).catch(e => { if (!this.closed) { note('filter', e); this.fail(e); } }).finally(() => { this.running = false; }); } }
    fail(e) { this.close(); this.item.failures = (this.item.failures || 0) + 1; if (this.item.failures > 4) this.source.problem = 'engine'; }
    async read() { while (!this.closed && !this.done && this.at < this.limit) { const r = await send({ op: 'read', id: this.source.id, from: this.at, seconds: this.count ? 1 : 0.4 }); if (this.closed) return; const u = fromBase64(r.audio), pcm = new Int16Array(u.buffer, u.byteOffset, u.byteLength >> 1); this.count++; this.sound.add(this.at, pcm); this.at += pcm.length / 2 / RATE; if (r.end || !pcm.length) this.done = true; } }
    async decode() {
      if (!this.decoder) {
        const c = this.next.c; this.config = c; const { supported } = await AudioDecoder.isConfigSupported(c).catch(() => ({})); if (this.closed) return; if (!supported) { this.source.problem = 'format'; this.close(); return; }
        this.decoder = new AudioDecoder({ output: a => { try { this.heard(a); } catch (e) { this.broken = e; } a.close(); }, error: e => { this.broken = e; } }); this.decoder.configure(c);
      }
      while (!this.closed && !this.done && this.at < this.limit) {
        if (this.broken) throw this.broken; const packets = this.source.packets, list = packets.list;
        if (this.next && this.decoder.decodeQueueSize < 12 && this.busy < 3) { const p = this.next; this.decoder.decode(new EncodedAudioChunk({ type: 'key', timestamp: Math.round(p.t * 1e6), duration: Math.round(p.d * 1e6), data: p.data })); this.last = p; this.next = null; }
        if (!this.next) { // the packet after the last one, if it follows directly
          const i = before(list, this.last.t + this.last.d * 0.5), n = list[i + 1]; if (n && n.t - this.last.t - this.last.d < 0.1 && n.c === this.config) { this.next = n; this.follow(n); }
          else if (n || this.atEnd()) { await this.decoder.flush(); await this.push(true); await this.queue; this.done = true; break; } else { await wait(40); if (this.idleSince === undefined) this.idleSince = performance.now(); if (performance.now() - this.idleSince > 1500) { this.idleSince = undefined; return; } continue; }
          this.idleSince = undefined;
        } else await wait(4);
        if (this.count >= RATE * (this.sent ? 0.5 : 0.2) && this.busy < 3) this.push(false);
      }
    }
    atEnd() { const s = this.source, d = s.duration; return s.complete && (isNaN(d) || !isFinite(d) || this.last.t + this.last.d > d - 0.3) || (isFinite(d) && this.last.t + this.last.d > d - 0.06); }
    heard(audio) { let [l, r] = planes(audio); if (this.began === null) this.began = this.firstTime; if (audio.sampleRate !== RATE) { this.resampler = this.resampler || new Resampler(audio.sampleRate); [l, r] = this.resampler.run(l, r); }
      const keep = (a, b) => { this.waiting[0].push(a); this.waiting[1].push(b); this.count += a.length; };
      while (this.gaps.length && this.decoded >= this.gaps[0].at - 480) { const { n } = this.gaps.shift(); if (n > 0) keep(new Float32Array(n), new Float32Array(n)); else this.skip -= n; }
      this.decoded += l.length; if (this.skip) { const k = Math.min(this.skip, l.length); this.skip -= k; l = l.subarray(k); r = r.subarray(k); } keep(l, r); }
    push(end) {
      const all = this.waiting.map(list => { const o = new Float32Array(this.count); let at = 0; for (const x of list) { o.set(x, at); at += x.length; } return o; }), pcm = pack(all[0], all[1]); this.waiting = [[], []]; this.count = 0; this.sent = true; this.busy++;
      const work = this.queue.then(async () => { if (this.closed) return; const out = await filter(this.id, pcm, end); if (this.closed) return; if (this.position === undefined) this.position = this.began ?? this.start; let t = this.position, use = out; this.position += out.length / 2 / RATE; if (t < this.start - 0.001) { const skip = Math.min(out.length / 2, Math.round((this.start - t) * RATE)); use = out.slice(skip * 2); t += skip / RATE; } if (use.length) { this.sound.add(t, use); this.at = t + use.length / 2 / RATE; } }).finally(() => { this.busy--; });
      this.queue = work.catch(e => { this.broken = e; }); return work;
    }
    close() { if (this.closed) return; this.closed = true; try { if (this.decoder && this.decoder.state !== 'closed') this.decoder.close(); } catch (e) {} if (!this.source.direct) send({ op: 'close', id: this.id }).catch(() => {}); }
  }

  class Stretch { // changes speed without changing pitch
    constructor(sound, t) { this.sound = sound; this.t = t; this.W = 1440; this.O = 480; this.F = 480; this.tail = null; }
    need(rate) { return (this.W + this.F) / RATE + (this.W - this.O) * rate / RATE; }
    step(rate) {
      const { W, O, F } = this, [l, r] = this.sound.read(this.t, W + F); let best = 0;
      if (this.tail) { let top = -Infinity; for (let s = 0; s < F; s += 6) { let sum = 0, energy = 1e-6; for (let i = 0; i < O; i += 5) { const x = l[s + i] + r[s + i]; sum += x * this.tail[2][i]; energy += x * x; } const score = sum / Math.sqrt(energy); if (score > top) { top = score; best = s; } } }
      const n = W - O, a = l.slice(best, best + n), b = r.slice(best, best + n); if (this.tail) for (let i = 0; i < O; i++) { const k = i / O; a[i] = a[i] * k + this.tail[0][i] * (1 - k); b[i] = b[i] * k + this.tail[1][i] * (1 - k); }
      const x = l.slice(best + n, best + W), y = r.slice(best + n, best + W); this.tail = [x, y, x.map((v, i) => v + y[i])]; this.t += n * rate / RATE; return [a, b];
    }
  }

  // ---------------------------------------------------------------- sound output
  const Context = window.AudioContext; let context = null, master = null;
  const output = () => { if (!context) { try { if (navigator.audioSession) navigator.audioSession.type = 'playback'; } catch (e) {} context = S.context = new Context({ sampleRate: RATE }); master = S.master = context.createGain(); link.call(master, context.destination); } if (context.state !== 'running' && performance.now() - (output.tried || -1e4) > 700) { output.tried = performance.now(); context.resume().catch(() => {}); } return context; };
  for (const kind of ['touchend', 'click', 'visibilitychange']) document.addEventListener(kind, () => { if (context && context.state !== 'running') context.resume().catch(() => {}); if (!document.hidden) for (const i of items.values()) i.retry(); }, true);

  const real = Object.fromEntries(['muted', 'src', 'srcObject'].map(n => [n, descriptor(HTMLMediaElement, n)]));
  const isMuted = el => real.muted.d.get.call(el), setMuted = (el, v) => real.muted.d.set.call(el, v);
  const items = new Map();

  class Item { // one video or audio element
    constructor(el) {
      this.el = el; this.muted = isMuted(el); this.source = null; this.sound = new Sound(); this.used = performance.now(); if (S.on) setMuted(el, true);
      const on = (kind, f) => el.addEventListener(kind, f, true);
      on('volumechange', () => { if (!S.on) this.muted = isMuted(el); else if (!isMuted(el)) { this.muted = false; setMuted(el, true); } this.level(); }); // the full-screen player can unmute by itself
      on('loadstart', () => this.attach()); on('play', () => this.attach()); on('loadedmetadata', () => this.attach()); on('emptied', () => { this.halt(); this.attach(); });
      on('seeking', () => this.halt()); on('ratechange', () => this.halt()); on('pause', () => { if (!el.ended) this.halt(); }); on('playing', () => { this.used = performance.now(); this.attach(); tick(); }); on('encrypted', () => { this.locked = true; });
    }
    retry() { this.failures = 0; if (this.source && this.source.problem === 'engine') this.source.problem = ''; } // iOS can stop the decoder while the app is away
    level() { if (this.bus) this.bus.gain.setTargetAtTime(this.muted ? 0 : this.el.volume, context.currentTime, 0.01); }
    find() {
      const object = real.srcObject && real.srcObject.d.get.call(this.el), url = this.el.currentSrc || this.el.src; if (object) return streams.get(object) || (window.MediaStream && object instanceof MediaStream ? { live: object } : (object.addSourceBuffer ? 'wait' : { problem: 'format' }));
      if (!url || url === location.href) return null; if (url.startsWith('blob:')) { const o = blobs.get(url); if (o && o.addSourceBuffer) return streams.get(o) || 'wait'; } return url;
    }
    attach() {
      if (!S.on) return; const found = this.find(); if (found === 'wait') return; if (found === this.key) return; const asleep = typeof found === 'string' && this.el.paused && this.el.readyState < 1; // a feed lists many videos. Read one only when the page loads or plays it
      if (asleep) { if (this.key !== undefined) this.detach(); return; } this.detach(); this.key = found; this.locked = false; this.failures = 0; if (!found) return;
      if (typeof found !== 'string') { this.source = found; if (found.live) this.live = new Live(output().createMediaStreamSource(found.live), () => !this.el.paused && !this.muted); }
      else if (/\.m3u8?(\?|#|$)/i.test(found)) this.source = { problem: 'format', hasAudio: true };
      else this.source = /^https?:/.test(found) && !/\.(mp3|wav|ogg|oga|opus|aac|flac)(\?|#|$)/i.test(found) ? new FileReader_(found) : new AppFile(found);
      if (this.source.packets) this.source.packets.onreplace = (a, b) => this.sound.cut(a, b);
    }
    detach() { this.halt(); if (this.feed) this.feed.close(); if (this.live) this.live.close(); if (this.source && this.source.close) this.source.close(); this.feed = this.live = this.source = null; this.key = undefined; this.sound = new Sound(); }
    halt(after = 0) { if (this.bus) { const t = context.currentTime + after, bus = this.bus; bus.gain.cancelScheduledValues(0); bus.gain.setTargetAtTime(0, t, 0.004); for (const n of this.nodes) try { n.stop(t + 0.03); } catch (e) {} setTimeout(() => bus.disconnect(), 80 + after * 1000); } this.bus = null; this.nodes = []; this.next = null; this.stretch = null; this.off = 0; }
    get now() { return this.el.currentTime; }
    state() { const s = this.source; if (!s) return this.el.readyState ? 'waiting' : ''; if (this.locked) return 'protected'; if (s.problem) return s.problem; if (s.live) return 'filtering'; return this.bus ? 'filtering' : 'waiting'; }

    fill(playing) { // keep filtered sound ready ahead of the picture
      const s = this.source; if (!s || s.live || s.problem || this.locked) { if (s && s.problem === 'unreadable' && !s.direct && s.url) { this.source = new AppFile(s.url); this.sound = new Sound(); if (this.feed) this.feed.close(); this.feed = null; } return; }
      const now = this.now, rate = Math.max(1, this.el.playbackRate || 1), ahead = playing ? AHEAD * rate : AHEAD_IDLE; s.need(now, playing); if (s.direct ? !s.ready : !s.packets.list.length) return;
      const end = this.sound.until(now); if (end >= now + ahead) return; const f = this.feed;
      if (f && !f.closed && !f.done && f.at < end + 0.02 && f.at > end - 2) return f.run(now + ahead); // continues, or is still catching up
      if (s.direct ? !(end >= s.duration - 0.05) : s.packets.find(end) >= 0) { if (f) f.close(); if (f && f.done && Math.abs(f.start - end) < 0.01 && f.at === f.start) return; this.feed = new Feed(this, end); this.feed.run(now + ahead); }
    }
    begin(c, t0, now, rate) {
      this.bus = c.createGain(); link.call(this.bus, master); this.nodes = []; this.next = now + 0.04 * rate; this.base = t0 - now / rate; this.off = this.mean = this.seen = 0; this.joint = null; this.delay = Math.min(0.4, c.outputLatency || 0); if (rate !== 1) this.stretch = new Stretch(this.sound, this.next);
      this.bus.gain.setValueAtTime(0, t0); this.bus.gain.setTargetAtTime(this.muted ? 0 : this.el.volume, t0 + 0.035, 0.004);
    }
    play() { // schedule the next pieces against the picture
      const el = this.el, c = output(), t0 = c.currentTime, now = this.now, rate = el.playbackRate || 1; if (c.state !== 'running') return this.halt();
      const ready = () => this.sound.until(now) - now; if (!this.bus) { if (ready() < (this.feed && !this.feed.done ? 0.35 * Math.max(1, rate) : 0.05)) return; this.begin(c, t0, now, rate); }
      const drift = t0 - now / rate - this.base; this.drift = drift; const late = Math.min(0.4, c.outputLatency || 0) - this.delay; if (Math.abs(drift) > MAX_DRIFT) { if (++this.off > 2 || Math.abs(drift) > 0.3) { S.resyncs++; this.halt(); return this.play(); } } else this.off = 0;
      // The clock read at the start is rough, and the reported output delay (`late`) wavers. Correct only a small steady error, with a short crossfade.
      this.seen++; this.mean += (drift - late - this.mean) * Math.max(0.1, 1 / this.seen); const allowed = this.seen % 40 === 0 ? 0.012 : this.seen > 7 && this.seen < 40 ? 0.03 : 1; if (Math.abs(this.mean) > allowed && ready() > 0.3) { S.nudges = (S.nudges || 0) + 1; const right = this.base + this.mean + late; this.halt(0.035); this.begin(c, t0, now, rate); this.base = right; }
      const horizon = (document.hidden ? 1.6 : 0.6) * rate;
      while (this.next < now + horizon) {
        const left = this.sound.until(this.next) - this.next, last = this.feed ? this.feed.done : true; let l, r, from = this.next;
        if (this.stretch) { const need = this.stretch.need(rate); if (left < need) { if (this.next < now + 0.05) S.underruns++; break; } const a = [], b = []; for (let i = 0; i < 6; i++) { if (this.sound.until(this.stretch.t) - this.stretch.t < need) break; const [x, y] = this.stretch.step(rate); a.push(...x); b.push(...y); } l = Float32Array.from(a); r = Float32Array.from(b); this.next = this.stretch.t; }
        else { const frames = Math.floor(Math.min(PIECE, left + 0.0001) * RATE); if (frames < PIECE * RATE - 2 && !(last && frames > 200)) { if (this.next < now + 0.05) { if (!(last && this.next > el.duration - 0.1)) S.underruns++; if (this.next < now) this.halt(); } break; } [l, r] = this.sound.read(this.next, frames); this.next += frames / RATE; }
        if (!l.length) break; const buffer = c.createBuffer(2, l.length, RATE); buffer.getChannelData(0).set(l); buffer.getChannelData(1).set(r); const node = c.createBufferSource(); node.buffer = buffer; link.call(node, this.bus); const when = this.base + from / rate - this.delay; if (this.joint !== null && Math.abs(when - this.joint) > 2e-5) S.splices++; this.joint = when + l.length / RATE; if (when >= t0) node.start(when); else if (t0 - when < buffer.duration) node.start(t0, t0 - when); this.nodes.push(node); if (this.nodes.length > 16) this.nodes.shift();
      }
    }
    tick(newest) {
      const el = this.el, playing = !el.paused && !el.ended; if (!this.source) this.attach(); if (!S.on) return; if (!isMuted(el)) setMuted(el, true);
      this.fill(playing); if (playing && this.source && !this.source.live && !this.source.problem && !el.seeking && el.readyState > 2) this.play(); else if (this.bus && !el.ended && (el.seeking || el.readyState < 3)) this.halt();
      if (this.source && this.source.packets) this.source.packets.trim(this.now); this.sound.trim(this.now);
      if (playing) this.used = performance.now(); else if (!el.isConnected && performance.now() - this.used > 60000) { this.detach(); items.delete(el); }
    }
  }

  // ---------------------------------------------------------------- sound made by the page itself (games, calls)
  const link = AudioNode.prototype.connect, unlink = AudioNode.prototype.disconnect;
  class Live {
    constructor(input, wanted) {
      const c = input.context; this.id = newId(); this.next = 0; this.lead = 0.12; this.nodes = new Set(); this.quiet = 0; this.wanted = wanted || (() => true); this.input = input; this.tap = c.createScriptProcessor(2048, 2, 2); this.queue = Promise.resolve(); this.resampler = c.sampleRate === RATE ? null : new Resampler(c.sampleRate); this.pending = 0;
      this.tap.onaudioprocess = e => { const b = e.inputBuffer; let l = b.getChannelData(0), r = b.numberOfChannels > 1 ? b.getChannelData(1) : l, any = false; for (let i = 0; i < l.length; i += 3) if (l[i] || r[i]) { any = true; break; } this.quiet = any ? 0 : this.quiet + 1; if (this.quiet > 24 || !S.on || this.pending > 20) return; l = l.slice(); r = r.slice(); if (this.resampler) [l, r] = this.resampler.run(l, r); this.push(pack(l, r)); };
      link.call(input, this.tap); link.call(this.tap, c.destination);
    }
    push(pcm) { this.pending++; this.queue = this.queue.then(async () => { const out = await filter(this.id, pcm, false); if (!out.length || !S.on || this.closed || !this.wanted()) return; const c = output(), n = out.length / 2, b = c.createBuffer(2, n, RATE), l = b.getChannelData(0), r = b.getChannelData(1); for (let i = 0; i < n; i++) { l[i] = out[2 * i] / 32768; r[i] = out[2 * i + 1] / 32768; } const t = c.currentTime; if (this.next < t + 0.01) { if (this.next) this.lead = Math.min(0.4, this.lead + 0.06); this.next = t + this.lead; } if (this.next > t + 0.8) return; const node = c.createBufferSource(); node.buffer = b; link.call(node, master); node.start(this.next); this.next += n / RATE; this.nodes.add(node); node.onended = () => this.nodes.delete(node); }).catch(e => note('live', e)).finally(() => { this.pending--; }); }
    close() { this.closed = true; for (const n of this.nodes) try { n.stop(); } catch (e) {} try { unlink.call(this.input); unlink.call(this.tap); } catch (e) {} send({ op: 'close', id: this.id }).catch(() => {}); }
  }
  const sinks = new Map();
  const sink = c => { let s = sinks.get(c); if (!s) { const input = c.createGain(); s = { input, live: null, set(on) { if (on && !this.live) { unlink.call(input); this.live = new Live(input); } else if (!on) { if (this.live) this.live.close(); this.live = null; link.call(input, c.destination); } } }; sinks.set(c, s); s.set(S.on); } return s.input; };
  const speakers = to => window.AudioDestinationNode && to instanceof AudioDestinationNode && to.context !== context && !(window.OfflineAudioContext && to.context instanceof OfflineAudioContext);
  AudioNode.prototype.connect = function (to, ...rest) { if (!speakers(to)) return link.call(this, to, ...rest); link.call(this, sink(to.context), ...rest.slice(0, 1)); return to; };
  AudioNode.prototype.disconnect = function (to, ...rest) { return speakers(to) ? unlink.call(this, sink(to.context), ...rest.slice(0, 1)) : unlink.apply(this, arguments); };
  // A page that routes a video through its own effects gets silence there. Sukut already plays that video.
  for (const C of [window.BaseAudioContext, window.AudioContext]) replace(C, 'createMediaElementSource', original => function (el) { return S.on && this !== context ? this.createGain() : original.apply(this, arguments); });

  // ---------------------------------------------------------------- finding players
  const track = el => { let i = items.get(el); if (!i) items.set(el, i = new Item(el)); return i; };
  for (const [n, f] of Object.entries(real)) if (f && n !== 'muted') Object.defineProperty(f.p, n, { ...f.d, set(v) { track(this); f.d.set.call(this, v); } });
  Object.defineProperty(real.muted.p, 'muted', { ...real.muted.d,
    get() { const i = items.get(this); return i && S.on ? i.muted : isMuted(this); },
    set(v) { const i = track(this); v = !!v; if (!S.on) { i.muted = v; return setMuted(this, v); } if (v !== i.muted) { i.muted = v; i.level(); setTimeout(() => this.dispatchEvent(new Event('volumechange')), 0); } } });
  replace(HTMLMediaElement, 'play', original => function () { track(this).used = performance.now(); return original.apply(this, arguments); });
  replace(HTMLMediaElement, 'load', original => function () { track(this); return original.apply(this, arguments); });
  // Ask sites for their streaming player instead of Apple's own playlist format, which cannot be copied.
  replace(HTMLMediaElement, 'canPlayType', original => function (type) { return S.on && /mpegurl/i.test(type) ? '' : original.apply(this, arguments); });
  replace(Document, 'createElement', original => function (tag) { const el = original.apply(this, arguments); if (el instanceof HTMLMediaElement) track(el); return el; });
  if (window.Audio) window.Audio = new Proxy(window.Audio, { construct(target, args, to) { const el = Reflect.construct(target, args, to === window.Audio ? target : to); track(el); return el; } });
  const watch = root => { for (const kind of ['loadstart', 'play', 'playing', 'loadedmetadata']) root.addEventListener(kind, e => { if (e.target instanceof HTMLMediaElement && !items.has(e.target)) { track(e.target).attach(); } }, true); };
  watch(document); replace(Element, 'attachShadow', original => function () { const root = original.apply(this, arguments); watch(root); return root; });

  // ---------------------------------------------------------------- running
  let told = '';
  const tick = () => {
    if (!S.on) return; let state = 'idle'; for (const i of [...items.values()]) { try { i.tick(); } catch (e) { note('tick', e); } if (!i.el.paused && !i.el.ended && (!i.muted || state === 'idle')) state = i.state() || state; }
    if (state === 'idle') for (const s of sinks.values()) if (s.live && s.live.quiet < 24) state = 'filtering'; if (state !== told) { told = state; send({ op: 'state', state }).catch(() => {}); }
  };
  setInterval(tick, 50);
  setTimeout(() => send({ op: 'hello' }).then(r => { if (r && r.on === false) S.set(false); }).catch(() => {}), 0);
  S.items = items; S.tick = tick; S.reallyMuted = isMuted;
  S.set = on => { on = !!on; if (on === S.on) return; S.on = on; told = ''; for (const i of items.values()) if (on) { i.muted = isMuted(i.el); setMuted(i.el, true); i.attach(); } else { i.detach(); setMuted(i.el, i.muted); } for (const s of sinks.values()) s.set(on); if (!on) send({ op: 'state', state: 'off' }).catch(() => {}); };
  // The mode changed. Filter again from here.
  S.refresh = () => { for (const i of items.values()) { if (i.feed) i.feed.close(); i.feed = null; const now = i.now, keep = i.bus ? i.next : now; i.sound.cut(keep + 0.02, 1e9); i.sound.cut(-1, now - 0.5); } };
  addEventListener('pagehide', () => { for (const i of items.values()) i.halt(); });
})();
