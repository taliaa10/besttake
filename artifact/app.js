/* BestTake web editor: everything runs in the browser. */
'use strict';
const $ = (s, r = document) => r.querySelector(s);
const $$ = (s, r = document) => [...r.querySelectorAll(s)];
const fmt = (s, dec = false) => {
  s = Math.max(0, s || 0);
  const m = Math.floor(s / 60), r = s - m * 60;
  return m + ':' + (dec ? r.toFixed(1).padStart(4, '0') : String(Math.floor(r)).padStart(2, '0'));
};
const clamp = (v, a, b) => Math.min(b, Math.max(a, v));
const uid = () => Date.now().toString(36) + Math.random().toString(36).slice(2, 6);
function toast(msg, ms = 2600) {
  const t = $('#toast'); t.textContent = msg; t.classList.remove('hidden');
  clearTimeout(toast._t); toast._t = setTimeout(() => t.classList.add('hidden'), ms);
}
function ask(text, okLabel = 'OK') {
  return new Promise((res) => {
    $('#askText').textContent = text; $('#askYes').textContent = okLabel;
    $('#askModal').classList.remove('hidden');
    const done = (v) => { $('#askModal').classList.add('hidden'); $('#askYes').onclick = $('#askNo').onclick = null; res(v); };
    $('#askYes').onclick = () => done(true); $('#askNo').onclick = () => done(false);
  });
}
const capability = (name) => (window.claude && window.claude.use) ? window.claude.use(name).catch(() => null) : Promise.resolve(null);

/* =========================================================
   STORAGE (IndexedDB in this browser; falls back to memory)
   ========================================================= */
const Store = (() => {
  const mem = { projects: new Map(), files: new Map() };
  let dbp = null;
  function open() {
    if (!dbp) dbp = new Promise((res, rej) => {
      try {
        const r = indexedDB.open('besttake', 1);
        r.onupgradeneeded = () => { const d = r.result; d.createObjectStore('projects', { keyPath: 'id' }); d.createObjectStore('files'); };
        r.onsuccess = () => res(r.result); r.onerror = () => rej(r.error);
      } catch (e) { rej(e); }
    }).catch(() => null);
    return dbp;
  }
  async function op(store, mode, fn) {
    const d = await open();
    if (!d) return fn(null);
    return new Promise((res, rej) => {
      const t = d.transaction(store, mode), s = t.objectStore(store);
      const req = fn(s);
      t.oncomplete = () => res(req && 'result' in req ? req.result : undefined);
      t.onerror = () => rej(t.error); t.onabort = () => rej(t.error);
    });
  }
  return {
    async allProjects() {
      const r = await op('projects', 'readonly', s => s ? s.getAll() : null).catch(() => null);
      return r || [...mem.projects.values()];
    },
    async putProject(p) { mem.projects.set(p.id, p); await op('projects', 'readwrite', s => s && s.put(JSON.parse(JSON.stringify(p)))).catch(() => {}); },
    async delProject(id) {
      mem.projects.delete(id);
      await op('projects', 'readwrite', s => s && s.delete(id)).catch(() => {});
      await op('files', 'readwrite', s => s && s.delete(id)).catch(() => {});
    },
    async putFile(key, blob) { mem.files.set(key, blob); await op('files', 'readwrite', s => s && s.put(blob, key)).catch(() => {}); },
    async getFile(key) {
      if (mem.files.has(key)) return mem.files.get(key);
      const b = await op('files', 'readonly', s => s ? s.get(key) : null).catch(() => null);
      if (b) mem.files.set(key, b);
      return b || null;
    },
  };
})();

/* =========================================================
   SPEECH ENGINE (web worker, on-device)
   ========================================================= */
const ENGINE_FILES = {
  wasm: { key: 'engine-wasm', name: 'sherpa-onnx-wasm-main-vad-asr.wasm', size: 11539169 },
  data: { key: 'engine-data', name: 'sherpa-onnx-wasm-main-vad-asr.data', size: 73786098 },
};
let engineInstalled = false;
async function checkEngine() {
  const w = await Store.getFile(ENGINE_FILES.wasm.key), d = await Store.getFile(ENGINE_FILES.data.key);
  engineInstalled = !!(w && d && w.size === ENGINE_FILES.wasm.size && d.size === ENGINE_FILES.data.size);
  renderEngineSetup();
  return engineInstalled;
}
const Speech = (() => {
  let worker = null, ready = false, sent = null;
  const waits = new Map();
  let onStatus = () => {};
  function get() {
    if (worker) return worker;
    worker = new Worker('asr/worker.js');
    worker.onmessage = (e) => {
      const m = e.data;
      if (m.type === 'status') { if (m.stage === 'ready') ready = true; onStatus(m); }
      else if (m.type === 'progress') { const w = waits.get(m.id); if (w) w.progress(m.progress); }
      else if (m.type === 'result') { const w = waits.get(m.id); waits.delete(m.id); if (w) w.resolve(m.words); }
      else if (m.type === 'error') {
        const w = waits.get(m.id); waits.delete(m.id);
        if (w) w.reject(new Error(m.error)); else onStatus({ stage: 'error', error: m.error });
      }
    };
    return worker;
  }
  function sendEngine() {
    if (sent) return sent;
    sent = (async () => {
      const w = await Store.getFile(ENGINE_FILES.wasm.key), d = await Store.getFile(ENGINE_FILES.data.key);
      if (!w || !d) throw new Error('ENGINE_MISSING');
      const wasm = await w.arrayBuffer(), data = await d.arrayBuffer();
      get().postMessage({ type: 'engine', wasm, data }, [wasm, data]);
    })();
    sent.catch(() => { sent = null; });
    return sent;
  }
  return {
    preload() { if (engineInstalled) sendEngine().catch(() => {}); },
    isReady: () => ready,
    setStatusHandler(fn) { onStatus = fn; },
    async transcribe(samples, progress) {
      await sendEngine();
      const id = uid();
      return new Promise((resolve, reject) => {
        waits.set(id, { resolve, reject, progress: progress || (() => {}) });
        get().postMessage({ type: 'transcribe', id, samples }, [samples.buffer]);
      });
    },
  };
})();
let engineMsg = '';
Speech.setStatusHandler((m) => {
  if (m.stage === 'init') engineMsg = 'Starting speech engine…';
  else if (m.stage === 'ready') engineMsg = '';
  else if (m.stage === 'error') engineMsg = 'Speech engine error: ' + m.error;
  $('#engineStatus').textContent = engineMsg;
  if (P === null && openId) $('#procLabel').textContent = engineMsg || $('#procLabel').textContent;
});

/* =========================================================
   MEDIA HELPERS
   ========================================================= */
function loadVideoMeta(url) {
  return new Promise((res, rej) => {
    const v = document.createElement('video');
    v.muted = true; v.preload = 'auto'; v.playsInline = true; v.src = url;
    v.onloadeddata = async () => {
      const info = { duration: v.duration, width: v.videoWidth, height: v.videoHeight, thumb: null };
      try {
        await new Promise((r) => { v.onseeked = r; v.currentTime = Math.min(0.5, v.duration / 2); });
        const c = document.createElement('canvas'); c.width = 270; c.height = Math.round(270 * v.videoHeight / v.videoWidth) || 480;
        c.getContext('2d').drawImage(v, 0, 0, c.width, c.height);
        info.thumb = c.toDataURL('image/jpeg', 0.7);
      } catch (e) {}
      v.removeAttribute('src'); v.load();
      res(info);
    };
    v.onerror = () => rej(new Error("This browser can't open that video. Try Chrome, or export it from Photos as .mov/.mp4 first."));
    setTimeout(() => rej(new Error("This device couldn't open the video (it never loaded). Try it on your Mac.")), 45000);
    try { v.load(); } catch (e) {}
  });
}
/* Phone videos often start their sound a little after the picture (an "empty edit" in the
   file). The browser's player honours that delay but its audio decoder drops it, which made
   every cut land early and chop the end of your sentences. Read the delay from the file. */
async function audioLead(blob) {
  try {
    const u32 = (dv, o) => dv.getUint32(o);
    const u64 = (dv, o) => dv.getUint32(o) * 4294967296 + dv.getUint32(o + 4);
    // find the moov box among the top-level boxes (it may sit at the end of a big file)
    let pos = 0, moov = null;
    while (pos + 8 <= blob.size) {
      const h = new DataView(await blob.slice(pos, pos + 16).arrayBuffer());
      let size = u32(h, 0); const type = String.fromCharCode(h.getUint8(4), h.getUint8(5), h.getUint8(6), h.getUint8(7));
      if (size === 1) size = u64(h, 8); else if (size === 0) size = blob.size - pos;
      if (size < 8) break;
      if (type === 'moov') { moov = new DataView(await blob.slice(pos, pos + size).arrayBuffer()); break; }
      pos += size;
    }
    if (!moov) return 0;
    const kids = (dv, a, b) => { const out = []; let p = a; while (p + 8 <= b) { let sz = u32(dv, p), hd = 8; if (sz === 1) { sz = u64(dv, p + 8); hd = 16; } if (sz < 8 || p + sz > b) break; out.push({ type: String.fromCharCode(dv.getUint8(p + 4), dv.getUint8(p + 5), dv.getUint8(p + 6), dv.getUint8(p + 7)), a: p + hd, b: p + sz }); p += sz; } return out; };
    const top = kids(moov, 8, moov.byteLength);
    const mvhd = top.find(k => k.type === 'mvhd'); if (!mvhd) return 0;
    const mts = moov.getUint8(mvhd.a) === 1 ? u32(moov, mvhd.a + 20) : u32(moov, mvhd.a + 12);
    for (const trak of top.filter(k => k.type === 'trak')) {
      const tk = kids(moov, trak.a, trak.b);
      const mdia = tk.find(k => k.type === 'mdia'); if (!mdia) continue;
      const hdlr = kids(moov, mdia.a, mdia.b).find(k => k.type === 'hdlr');
      if (!hdlr) continue;
      const h = hdlr.a + 8, ht = String.fromCharCode(moov.getUint8(h), moov.getUint8(h + 1), moov.getUint8(h + 2), moov.getUint8(h + 3));
      if (ht !== 'soun') continue;
      const edts = tk.find(k => k.type === 'edts'); if (!edts) return 0;
      const elst = kids(moov, edts.a, edts.b).find(k => k.type === 'elst'); if (!elst) return 0;
      const ver = moov.getUint8(elst.a), n = u32(moov, elst.a + 4);
      let p = elst.a + 8, lead = 0;
      for (let i = 0; i < n; i++) {
        const dur = ver === 1 ? u64(moov, p) : u32(moov, p);
        const mt = ver === 1 ? moov.getInt32(p + 12) : moov.getInt32(p + 4);   // -1 = empty edit
        if (mt !== -1) break;
        lead += dur; p += ver === 1 ? 20 : 12;
      }
      const sec = lead / (mts || 1);
      return sec > 0.005 && sec < 10 ? sec : 0;
    }
  } catch (e) {}
  return 0;
}
async function decodeAudio(blob, sync) {
  const ctx = new (window.AudioContext || window.webkitAudioContext)();
  try {
    const [buf, lead] = await Promise.all([ctx.decodeAudioData(await blob.arrayBuffer()), audioLead(blob)]);
    if (!lead) return applySync(ctx, buf, sync);
    // put the delay back so the sound lines up with the picture
    const add = Math.round(lead * buf.sampleRate);
    const out = ctx.createBuffer(buf.numberOfChannels, buf.length + add, buf.sampleRate);
    for (let c = 0; c < buf.numberOfChannels; c++) out.getChannelData(c).set(buf.getChannelData(c), add);
    return applySync(ctx, out, sync);
  } finally { ctx.close && ctx.close(); }
}
/* SOUND-TO-PICTURE SYNC. The decoded sound (used for the transcript, the waveform and every
   cut) can sit earlier or later than the sound the video player actually plays, depending on
   how the phone wrote the file. Instead of trusting the file, listen: play a few short spots
   through the real player, and find where each one sits in the decoded sound.
   Returns [[decodedTime, offset], ...] where playerTime = decodedTime + offset. */
function monoAt(buf, t0, t1, step) {
  const sr = buf.sampleRate, a = Math.max(0, Math.floor(t0 * sr)), b = Math.min(buf.length, Math.ceil(t1 * sr));
  const n = Math.max(0, Math.floor((b - a) / step)), out = new Float32Array(n), ch = buf.numberOfChannels;
  for (let c = 0; c < ch; c++) { const d = buf.getChannelData(c); for (let i = 0; i < n; i++) { let s = 0; const p = a + i * step; for (let k = 0; k < step; k++) s += d[p + k]; out[i] += s / step / ch; } }
  return { data: out, t0: a / sr };
}
function bestLag(x, ref) {                      // where does x sit inside ref? (normalised match)
  const n = x.length, m = ref.length - n; if (m < 1) return null;
  let ex = 0; for (let i = 0; i < n; i++) ex += x[i] * x[i];
  if (ex < 1e-7 * n) return null;               // silence: nothing to match
  let er = 0; for (let i = 0; i < n; i++) er += ref[i] * ref[i];
  let best = -1, at = 0;
  for (let l = 0; l <= m; l++) {
    if (er > 1e-9) { let d = 0; for (let i = 0; i < n; i++) d += x[i] * ref[l + i]; const c = d / Math.sqrt(ex * er); if (c > best) { best = c; at = l; } }
    if (l < m) er += ref[l + n] * ref[l + n] - ref[l] * ref[l];
  }
  return { lag: at, score: best };
}
async function measureSync(url, buf, onStep) {
  let ac = null; const els = [];
  try {
    ac = new (window.AudioContext || window.webkitAudioContext)({ sampleRate: buf.sampleRate });
    if (ac.state === 'suspended') await Promise.race([ac.resume(), new Promise(r => setTimeout(r, 1500))]);
    if (ac.state !== 'running') return null;
    const step = Math.max(1, Math.round(ac.sampleRate / 4000)), FFT = 32768, R = 2.5;
    // loudest second in each stretch of the video = somewhere you're talking
    const dur = buf.duration, K = Math.max(4, Math.min(14, Math.round(dur / 30)));
    const d0 = buf.getChannelData(0), sr = buf.sampleRate, spots = [];
    for (let k = 0; k < K; k++) {
      const a = Math.max(1.5, (dur * k) / K), b = Math.min(dur - 1.5, (dur * (k + 1)) / K); let bt = -1, be = 0;
      for (let t = a; t + 1 <= b; t += 0.5) { let e = 0; const p = Math.floor(t * sr); for (let i = 0; i < sr; i += 16) e += d0[p + i] * d0[p + i]; if (e > be) { be = e; bt = t; } }
      if (bt >= 0) spots.push(bt + 0.5);
    }
    const mk = async () => {
      const el = document.createElement('video'); el.src = url; el.playsInline = true; el.preload = 'auto';
      el.style.cssText = 'position:fixed;left:-9999px;top:0;width:160px;height:90px;opacity:0;pointer-events:none';
      document.body.appendChild(el); els.push(el);
      await new Promise((r, j) => { el.onloadeddata = r; el.onerror = j; setTimeout(j, 20000); });
      const an = ac.createAnalyser(); an.fftSize = FFT; an.smoothingTimeConstant = 0;
      const g = ac.createGain(); g.gain.value = 0;
      ac.createMediaElementSource(el).connect(an); an.connect(g).connect(ac.destination);
      return { el, an };
    };
    const players = [await mk()]; try { players.push(await mk()); } catch (e) {}
    const out = []; let done = 0;
    const one = async ({ el, an }, spot) => {
      el.pause(); el.currentTime = Math.max(0, spot - 1.1);
      await new Promise(r => { el.onseeked = r; setTimeout(r, 4000); });
      await el.play();
      const tmp = new Float32Array(FFT); let best = null; const t0 = performance.now(); let next = spot;
      while (performance.now() - t0 < 6000 && el.currentTime < spot + 1.2) {
        if (el.currentTime >= next && !el.paused) {
          an.getFloatTimeDomainData(tmp); const ct = el.currentTime;
          const n = Math.floor(FFT / step), x = new Float32Array(n);
          for (let i = 0; i < n; i++) { let s = 0; for (let k = 0; k < step; k++) s += tmp[i * step + k]; x[i] = s / step; }
          const ref = monoAt(buf, ct - FFT / ac.sampleRate - R, ct + R, step);
          const m = bestLag(x, ref.data);
          if (m && m.score > 0.6 && (!best || m.score > best.score)) {
            const endDec = ref.t0 + (m.lag + n) * step / ac.sampleRate;     // decoded time of the snapshot's last sample
            best = { score: m.score, m: endDec, off: ct - endDec };
          }
          next += 0.4;
        }
        await new Promise(r => setTimeout(r, 15));
      }
      el.pause();
      if (best) out.push([+best.m.toFixed(3), +best.off.toFixed(4)]);
      if (onStep) onStep(++done / spots.length);
    };
    const q = spots.slice();
    await Promise.all(players.map(async pl => { while (q.length) { try { await one(pl, q.shift()); } catch (e) {} } }));
    if (out.length < 2) return null;
    out.sort((a, b) => a[0] - b[0]);
    // throw out odd ones (a repeated line can match the wrong take)
    const med = (arr) => { const s = [...arr].sort((a, b) => a - b); return s[Math.floor(s.length / 2)]; };
    const good = out.filter((p, i) => {
      const l = out[i - 1], r = out[i + 1];
      if (l && r) return !(Math.abs(l[1] - r[1]) < 0.1 && Math.abs(p[1] - (l[1] + r[1]) / 2) > 0.25);
      const nb = l || r; return !nb || Math.abs(p[1] - nb[1]) < 0.6;
    });
    if (good.length < 2) return null;
    const offs = good.map(p => p[1]), mid = med(offs);
    if (Math.max(...offs) - Math.min(...offs) < 0.04) return Math.abs(mid) < 0.02 ? [] : [[0, +mid.toFixed(4)]];
    return good;
  } catch (e) { console.warn('sync check failed', e); return null; }
  finally { for (const el of els) { try { el.pause(); el.removeAttribute('src'); el.load(); el.remove(); } catch (e) {} } if (ac) { try { ac.close(); } catch (e) {} } }
}
function syncOff(sync, m) {                      // offset to add to a decoded time
  if (!sync || !sync.length) return 0;
  if (m <= sync[0][0]) return sync[0][1];
  for (let i = 1; i < sync.length; i++) if (m <= sync[i][0]) { const [a, da] = sync[i - 1], [b, db] = sync[i]; return da + (db - da) * (m - a) / Math.max(1e-6, b - a); }
  return sync[sync.length - 1][1];
}
function applySync(ctx, buf, sync) {             // move the decoded sound onto the player's clock
  if (!sync || !sync.length) return buf;
  const sr = buf.sampleRate, N = buf.length, B = 2048;
  const outLen = Math.max(1, Math.round((buf.duration + syncOff(sync, buf.duration)) * sr));
  const out = ctx.createBuffer(buf.numberOfChannels, outLen, sr);
  const srcOf = (e) => { let m = e - syncOff(sync, e); m = e - syncOff(sync, m); return e - syncOff(sync, m); };
  for (let c = 0; c < buf.numberOfChannels; c++) {
    const s = buf.getChannelData(c), d = out.getChannelData(c);
    for (let j = 0; j < outLen; j += B) {
      const n = Math.min(B, outLen - j), p0 = srcOf(j / sr) * sr, p1 = srcOf((j + n) / sr) * sr, inc = (p1 - p0) / n;
      for (let i = 0; i < n; i++) { const p = p0 + i * inc, k = Math.floor(p), f = p - k; d[j + i] = k >= 0 && k + 1 < N ? s[k] * (1 - f) + s[k + 1] * f : 0; }
    }
  }
  return out;
}
async function to16k(buf) {
  const len = Math.max(1, Math.ceil(buf.duration * 16000));
  const off = new OfflineAudioContext(1, len, 16000);
  const src = off.createBufferSource(); src.buffer = buf; src.connect(off.destination); src.start();
  const out = await off.startRendering();
  return out.getChannelData(0).slice();
}
/* Where your VOICE is (not just sound): a voice has pitch, a box, a bag or a bump doesn't.
   Returns 50 values a second: 1 = voiced speech, 0 = anything else. */
function voicing(s16) {
  const D = 4, n4 = Math.floor(s16.length / D), x = new Float32Array(n4);
  for (let i = 0; i < n4; i++) x[i] = (s16[i * D] + s16[i * D + 1] + s16[i * D + 2] + s16[i * D + 3]) / 4;   // 4 kHz
  const hop = 80, win = 160, lo = 10, hi = 62, frames = Math.max(0, Math.floor((n4 - win - hi) / hop));
  const raw = new Uint8Array(frames + 4);
  let pk = 0; for (let i = 0; i < n4; i += 7) { const a = Math.abs(x[i]); if (a > pk) pk = a; }
  const minE = Math.pow(Math.max(1e-4, pk) * 0.02, 2) * win;
  for (let f = 0; f < frames; f++) {
    const p = f * hop; let e0 = 0;
    for (let i = 0; i < win; i++) e0 += x[p + i] * x[p + i];
    if (e0 < minE) continue;
    let best = 0;
    for (let l = lo; l <= hi; l++) {
      let c = 0, e1 = 0;
      for (let i = 0; i < win; i++) { const b = x[p + i + l]; c += x[p + i] * b; e1 += b * b; }
      const r = c / Math.sqrt(e0 * e1 + 1e-12); if (r > best) best = r;
    }
    if (best > 0.55) raw[f + 1] = 1;                // the frame is centred ~1 hop later
  }
  const out = new Array(raw.length).fill(0);       // drop single-frame blips, fill single-frame holes
  for (let i = 1; i < raw.length - 1; i++) out[i] = raw[i - 1] + raw[i] + raw[i + 1] >= 2 ? 1 : 0;
  return out;
}
function envelope(s16, rate) {
  const hop = Math.floor(16000 / rate), n = Math.floor(s16.length / hop), out = new Array(n);
  for (let i = 0; i < n; i++) {
    let sum = 0;
    for (let j = i * hop; j < (i + 1) * hop; j++) sum += s16[j] * s16[j];
    out[i] = Math.sqrt(sum / hop);
  }
  return out;
}
function peaks(s16, rate) {
  const hop = Math.floor(16000 / rate), n = Math.floor(s16.length / hop), out = new Array(n);
  let top = 0;
  for (let i = 0; i < n; i++) {
    let m = 0;
    for (let j = i * hop; j < (i + 1) * hop; j++) { const a = Math.abs(s16[j]); if (a > m) m = a; }
    out[i] = m; if (m > top) top = m;
  }
  const sorted = [...out].sort((a, b) => a - b), ref = sorted[Math.floor(sorted.length * 0.99)] || top || 1;
  return out.map(v => +Math.min(1, v / ref).toFixed(2));
}

/* =========================================================
   PROJECTS + BATCH QUEUE
   ========================================================= */
const projects = new Map();
const queue = [];
let busy = false;
const DEFAULT_CAPTIONS = { enabled: false, size: 66, color: '#FFFFFF', y: 0.7, words: 3, upper: false };

async function importFiles(files, opts = {}) {
  files = [...files].filter(f => /^video\//.test(f.type) || /\.(mov|mp4|m4v)$/i.test(f.name));
  if (!files.length) { toast('Drop video files (.mov or .mp4)'); return; }
  Speech.preload();
  let firstId = null;
  for (const f of files) {
    const id = 'p' + uid();
    const p = {
      id, name: f.name.replace(/\.[^.]+$/, ''), created: Date.now(), status: 'queued', progress: 0, duration: 0,
      segments: [], words: [], waveform: [], overlays: [], sounds: [], captions: { ...DEFAULT_CAPTIONS },
      settings: { ...Engine.DEFAULTS }, fit: 'fill', thumb: null,
    };
    await Store.putFile(id, f);
    projects.set(id, p); await Store.putProject(p);
    queue.push(id); firstId = firstId || id;
  }
  refreshProjects();
  runQueue();
  if (files.length === 1 && !opts.quiet) location.hash = '#' + firstId;
}
function setP(id, fields, force) {
  const p = projects.get(id); if (!p) return;
  if (stopped.has(id) && !force) return;   // a stopped job that's still running in the background can't overwrite anything
  Object.assign(p, fields);
  Store.putProject(p);
  if (!$('#home').classList.contains('hidden')) refreshProjects();
  if (openId === id && (!P || P.id !== id)) showProcessing(p);
}
/* Stop: anything processing can be stopped, even if it's stuck waiting on the device */
const stopped = new Set(), stopWaiters = new Map();
function stopProcessing(id) {
  for (let i = queue.length - 1; i >= 0; i--) if (queue[i] === id) queue.splice(i, 1);
  stopped.add(id);
  const w = stopWaiters.get(id); if (w) w();
  setP(id, { status: 'stopped', progress: 0, error: null }, true);
  toast('Stopped');
}
function retryProcessing(id) {
  stopped.delete(id);
  setP(id, { status: 'queued', progress: 0, error: null });
  if (!queue.includes(id)) queue.push(id);
  runQueue();
}
async function runQueue() {
  if (busy) return;
  busy = true;
  while (queue.length) {
    const id = queue.shift();
    if (stopped.has(id)) continue;
    const halt = new Promise(r => stopWaiters.set(id, r));
    try { await Promise.race([processProject(id), halt]); }
    catch (e) { console.error(e); if (!stopped.has(id)) setP(id, { status: 'error', error: String(e.message || e) }); }
    stopWaiters.delete(id);
  }
  busy = false;
}
async function processProject(id) {
  const p = projects.get(id); if (!p) return;
  const file = await Store.getFile(id);
  if (!file) throw new Error('The video file is missing. Import it again.');
  setP(id, { status: 'preparing', progress: 0.02, error: null });
  const url = URL.createObjectURL(file);
  const meta = await loadVideoMeta(url);
  setP(id, { duration: meta.duration, width: meta.width, height: meta.height, thumb: meta.thumb, progress: 0.03 });
  let words = [], waveform = [], voice = [];
  let s16 = null, sync = null;
  try {
    const raw = await decodeAudio(file);
    sync = await measureSync(url, raw, (f) => setP(id, { progress: +(0.03 + 0.04 * f).toFixed(3) }));
    s16 = await to16k(sync && sync.length ? await decodeAudio(file, sync) : raw);
  } catch (e) { s16 = null; }
  URL.revokeObjectURL(url);
  setP(id, { sync: sync || [], progress: 0.07 });
  if (s16 && !(await checkEngine())) { setP(id, { status: 'needs-engine', progress: 0 }); return; }
  if (s16) {
    waveform = peaks(s16, 50); voice = voicing(s16);
    const env = envelope(s16, 100);
    setP(id, { status: 'transcribing', waveform, progress: 0.08 });
    const raw = await Speech.transcribe(s16, (f) => setP(id, { progress: +(0.08 + 0.9 * f).toFixed(3) }));
    words = Engine.prepare(raw, env);
  }
  let picks = [], ai = null;
  if (words.length) {
    setP(id, { status: 'judging', progress: 0.97, words, waveform });
    await claudeFixWords(words);
    setP(id, { words, fixed: true });
    ai = await claudeEdit(words);
    if (!ai) { const info = Engine.analyze(words); if (info.groups.length) picks = await judgeTakes(info.groups, words); }
  }
  const segments = Engine.build(words, meta.duration, p.settings, picks, ai, waveform, voice);
  const baseline = segments.map(x => ({ start: x.start, end: x.end, keep: !!x.keep, reason: x.reason || null }));
  const applied = await applyLearned(p, segments);
  setP(id, { status: 'ready', progress: 1, words, waveform, voice, segments, picks, ai, baseline, learnedApplied: applied });
  if (openId === id) openEditor(id);
}

/* =========================================================
   CLAUDE PICKS THE BEST TAKE (automatic, text only)
   ========================================================= */
async function judgeTakes(groups, words) {
  const local = groups.map(g => ({ sig: g.sig, best: g.localBest, reason: '', by: 'auto' }));
  const sample = await capability('sample');
  if (!sample) return local;
  const transcript = words.filter(w => !w.auto).map(w => w.w).join(' ').slice(0, 8000);
  const data = groups.map((g, gi) => ({
    group: gi,
    takes: g.takes.map((t, ti) => ({
      take: ti, text: t.text, seconds: t.dur, ums: t.fillers, stumbles: t.stutters, long_pauses: t.gaps,
      complete_pct: Math.round(t.complete * 100), words_per_sec: t.pace,
    })),
  }));
  const prompt = `You are the editor for a short-form TikTok Shop video (talking head, product promo). The creator recorded some lines several times back to back. For each group below, pick the ONE take to keep in the final video.

Judge each take on:
1. Complete: says the whole line, not cut off or abandoned.
2. Clean delivery: fewer ums, stumbles and long pauses (measured from the audio and given below).
3. Wording: the clearest, punchiest version for viewers, and the one that flows best with the lines around it.
4. If two takes are equally good, prefer the later one (creators usually nail it last).
If the takes in a group are really different lines that should both stay (not retakes of each other), answer best: -1.

Full transcript, in order, for context (speech-to-text, no punctuation):
${transcript}

Groups of takes (JSON):
${JSON.stringify(data)}

Reply with only a JSON array, one object per group, like:
[{"group":0,"best":1,"reason":"finished the line, no ums"}]
Keep each reason under 8 words.`;
  try {
    const out = await sample.json(prompt, { modelTier: 'default' });
    if (!Array.isArray(out)) return local;
    return groups.map((g, gi) => {
      const r = out.find(x => Number(x && x.group) === gi);
      const best = r ? Number(r.best) : NaN;
      if (r && (best === -1 || (Number.isInteger(best) && best >= 0 && best < g.takes.length)))
        return { sig: g.sig, best, reason: String(r.reason || '').slice(0, 80), by: 'claude' };
      return local[gi];
    });
  } catch (e) {
    console.warn('Claude take picking unavailable:', e && e.code);
    return local;
  }
}

/* Claude reads the numbered transcript and chooses the exact words to cut.
   Handles repeats with no pause between them and words the speech engine misheard. */
/* Claude proofreads the transcript: the on-device speech engine mishears words ("expolate",
   "doleg and skin"); Claude fixes them from context. Word-for-word, so timing never moves. */
async function claudeFixWords(words) {
  const sample = await capability('sample');
  if (!sample || !words.length) return false;
  const lines = Engine.chunksOf(words).map(c => c.idx.map(i => `${i}:${words[i].w}`).join(' '));
  const prompt = `This is an automatic speech-to-text transcript of a creator filming a TikTok Shop product video (beauty, skincare, wellness). She repeats lines several times, so the same sentence appears more than once, often heard differently each time. The speech engine mishears words. Each word has its number in front ("12:help").

Fix the words that are clearly misheard, using the context, the product being talked about, and the other attempts at the same line (if one attempt says "exfoliate" and another says "expolate", both are "exfoliate"; "doleg and skin" is "dull looking skin"; "poorless" is "poreless").

Rules:
- One word in, one word out: each fix replaces exactly one numbered word with exactly one word (no spaces). To fix a phrase, fix each of its words.
- Only fix real mishearings. Do not rephrase, do not fix grammar, do not remove repeats or stumbles, do not change words that are plausibly what she said.
- If you are not sure, leave the word alone.

Transcript:
${lines.join('\n').slice(0, 120000)}

Reply with only JSON: {"fix":[[13,"exfoliate"],[17,"dull"]]}`;
  try {
    const out = await sample.json(prompt, { modelTier: 'complex' });
    if (!out || !Array.isArray(out.fix)) return false;
    for (const f of out.fix) {
      const i = Number(f && f[0]), t = String((f && f[1]) || '').trim();
      if (!Number.isInteger(i) || !words[i] || words[i].auto || !t || /\s/.test(t) || t.length > 30) continue;
      if (t.toLowerCase() === words[i].w.toLowerCase()) continue;
      if (words[i].o === undefined) words[i].o = words[i].w;
      words[i].w = /^[A-Z]/.test(words[i].w) ? t[0].toUpperCase() + t.slice(1) : t;
    }
    return true;
  } catch (e) { console.warn('Claude proofreading unavailable:', e && e.code); return false; }
}
async function claudeEdit(words, fresh) {
  /* The speech is split into numbered attempts. Claude returns which attempts to KEEP so the
     result reads as one complete pass of the script. Then a safety check puts back anything
     Claude dropped that isn't repeated somewhere it kept, so no line of your script goes missing. */
  const sample = await capability('sample');
  if (!sample || !words.length) return null;
  const chunks = Engine.chunksOf(words);
  if (!chunks.length) return null;
  const lines = chunks.map((c, i) => {
    const gap = i > 0 ? c.start - chunks[i - 1].end : 0;
    return `${gap > 1.5 ? '\n' : ''}[${c.id}]${i > 0 && gap < 1.0 ? ` (+${gap.toFixed(1)}s)` : ''} ${c.text.charAt(0).toUpperCase() + c.text.slice(1)}`;
  });
  const prompt = `You are the editor for a talking-head TikTok Shop video. The creator recorded her script once through, but she repeats lines many times in a row, restarts mid-sentence, and stumbles. The speech-to-text below is split into numbered pieces, in spoken order. Blank lines mark longer pauses.

Speech-to-text makes mistakes: attempts at the same line are often written slightly differently ("glass skin" / "glass can", "Dr. G" / "dr gondo", "pores" / "poorless"). Treat pieces that are close in wording or meaning, said near each other, as attempts at the same line.

Your job: choose the pieces to KEEP so that, read in order, they form ONE complete, clean pass through her whole script:
1. Work line by line through the script. EVERY line she says must end up in the video exactly once. Losing a line is the worst mistake; keeping an extra repeat is much better than dropping a line.
2. Two pieces in a row that open with the same words ("this is basically a hydrating cream" / "this is basically a hydrating cream that's supposed to cool the top layer of your skin") are ALWAYS attempts at the same line, never two different lines: keep one, the fullest and cleanest.
2b. For a line said several times, keep the single best attempt: complete (finishes the thought), clean, clearest wording. If attempts are equally good, keep the LAST one.
3. Pieces are split wherever she paused, even briefly, so ONE sentence is often spread over two or three pieces, and the last word or two of a sentence often lands alone in the next piece ("can't make this" / "up", "you can use every" / "day"). "(+0.4s)" in front of a piece is the pause before it: a short pause usually means it continues the piece before. Never keep a lone leftover word ("cream") whose sentence you dropped. Keep all the pieces of the chosen attempt. A kept sentence must never be missing its ending or its beginning.
4. A garbled or odd-sounding piece right before a clean line that opens the same way is a messed-up attempt at that line, misheard by the speech engine ("This is what I plant belt" then "This is for that plump bouncy look"): drop the garbled one, keep the clean one.
4b. Drop false starts (a piece that is just the beginning of a line she then says fully), pure stumbles, and asides to herself ("wait", "let me start over", "you're right").
5. Never reorder anything.
6. Before you answer, read your kept pieces in order as the finished video. Every sentence must be complete and make sense. If one stops short ("can't make this"), find the piece that finishes it and keep it.

${await learnedHints()}Pieces:
${lines.join('\n').slice(0, 120000)}

Reply with only JSON: {"keep":[0,3,4,...]} listing the piece numbers to keep, in order.`;
  try {
    const out = await sample.json(prompt, { modelTier: 'complex', ...(fresh ? { cache: false } : {}) });
    const list = out && Array.isArray(out.keep) ? out.keep : null;
    if (!list) return null;
    const keep = new Set(list.map(Number).filter(n => Number.isInteger(n) && n >= 0 && n < chunks.length));
    if (!keep.size) return null;
    // safety net: a dropped piece with real words must be a repeat of something kept nearby
    for (const c of chunks) {
      if (keep.has(c.id)) continue;
      if (c.toks.length < 3) {
        // a word or two right after a kept piece is almost always the end of that sentence
        const pv = chunks[c.id - 1], nx = chunks[c.id + 1];
        const tail = pv && keep.has(pv.id) && c.start - pv.end < 0.8 && !(nx && nx.start - c.end < 0.3 && !keep.has(nx.id));
        if (tail && !pv.toks.slice(-c.toks.length).every((t, k) => t === c.toks[k])) keep.add(c.id);
        continue;
      }
      // a kept piece that starts mid-sentence ("cream …") needs the piece before it ("this is basically a hydrating")
      const nx = chunks[c.id + 1];
      if (nx && keep.has(nx.id) && nx.start - c.end < 1.0 && /^[a-z]/.test(words[nx.idx[0]].w) && nx.toks[0] !== c.toks[0] && nx.toks[1] !== c.toks[1]) { keep.add(c.id); continue; }
      let covered = false;
      for (const k of chunks) {
        if (!keep.has(k.id) || Math.abs(k.id - c.id) > 12) continue;
        // misheard retakes ("this is what I plant belt" = "this is for that plump bouncy look"):
        // count words that start alike as the same, and a matching opening as a restart
        const fz = (t) => t.slice(0, 2);
        if (Engine.lcs(c.toks, k.toks) / c.toks.length >= 0.5 || Engine.lcs(c.toks.map(fz), k.toks.map(fz)) / c.toks.length >= 0.5) { covered = true; break; }
        if (k.id > c.id && k.id - c.id <= 4 && c.toks.length <= k.toks.length + 2 && c.toks[0] === k.toks[0] && c.toks[1] === k.toks[1]) { covered = true; break; }
      }
      if (!covered) keep.add(c.id);
    }
    // two kept pieces in a row that open the same way are the same line: keep the fuller one
    const fz = (t) => t.slice(0, 2);
    let changed = true;
    while (changed) {
      changed = false;
      const kept = chunks.filter(c => keep.has(c.id));
      for (let i = 0; i + 1 < kept.length; i++) {
        const a = kept[i], b = kept[i + 1], n = Math.min(3, a.toks.length, b.toks.length);
        if (n < 2 || b.start - a.end > 20) continue;
        let same = true; for (let k = 0; k < n; k++) if (a.toks[k] !== b.toks[k]) same = false;
        if (!same) continue;
        const short = a.toks.length <= b.toks.length ? a : b, long = short === a ? b : a;
        if (Engine.lcs(short.toks.map(fz), long.toks.map(fz)) / short.toks.length < 0.7) continue;   // really different lines
        keep.delete(short.id); changed = true; break;
      }
    }
    const cuts = [];
    for (const c of chunks) if (!keep.has(c.id)) cuts.push([c.idx[0], c.idx[c.idx.length - 1], 'retake']);
    return { sig: Engine.sigOf(words), cuts, by: 'claude', exact: true, v: 2 };
  } catch (e) {
    console.warn('Claude editing unavailable:', e && e.code);
    return null;
  }
}

/* =========================================================
   HOME
   ========================================================= */
async function showHome() {
  openId = null;
  $('#editor').classList.add('hidden');
  $('#home').classList.remove('hidden');
  Player.pause(); video.pause();
  P = null;
  refreshProjects();
}
/* bulk select on the home pipeline: "Select" on any section, click cards to pick, delete them together */
let pselMode = false;
const psel = new Set();
function pselBar() {
  let bar = $('#pselBar');
  if (!bar) {
    bar = document.createElement('div'); bar.id = 'pselBar'; bar.className = 'pselbar hidden'; bar.setAttribute('role', 'toolbar'); bar.setAttribute('aria-label', 'Selected videos');
    bar.innerHTML = '<span class="pselN" aria-live="polite"></span><button class="btn sm" id="pselAll">Select all</button><span id="pselProdBox" class="pselprod"></span><button class="btn sm danger" id="pselDel">Delete</button><button class="btn sm" id="pselX">Done</button>';
    document.body.append(bar);
    bar.querySelector('#pselX').onclick = () => { pselMode = false; psel.clear(); refreshProjects(); };
    bar.querySelector('#pselAll').onclick = () => {
      const all = [...projects.values()].filter(p => !p.demo && !(p.review && p.review.archived)).map(p => p.id);
      if (all.every(id => psel.has(id))) psel.clear(); else all.forEach(id => psel.add(id));
      refreshProjects();
    };
    // change the product (TikTok Shop showcase item) on every selected video at once:
    // the same searchable picker as Post details (search, product ID or TikTok Shop link, recent & most used)
    const pk = productPicker({ value: () => '', placeholder: 'Set product…', noneOption: 'No product', onPick: async (v) => {
      if (!v) return;
      const ids = [...psel].filter(id => projects.has(id)); if (!ids.length) { toast('Select some videos first'); return; }
      const key = v === '__none' ? null : v;
      for (const id of ids) {
        const p = projects.get(id); p.review = p.review || {};
        p.review.productKey = key;
        if (!p.review.linkPicked) p.review.linkName = '';
        await Store.putProject(p);
      }
      const pr = key && ((settingsCache && settingsCache.products) || []).find(x => x.key === key);
      refreshProjects();
      toast(`${ids.length} video${ids.length > 1 ? 's' : ''} now ${key ? 'on ' + (pr ? pr.name : 'that product') : 'with no product'}`, 3500);
    } });
    pk.el.classList.add('up');
    bar.querySelector('#pselProdBox').append(pk.el);
    bar._pk = pk;
    bar.querySelector('#pselDel').onclick = async () => {
      const ids = [...psel].filter(id => projects.has(id)); if (!ids.length) return;
      if (!(await ask(`Delete ${ids.length} video${ids.length > 1 ? 's' : ''}? ${ids.length > 1 ? 'They’re' : 'It’s'} removed from BestTake (your original files and anything already exported aren't touched).`, 'Delete'))) return;
      for (const id of ids) { projects.delete(id); quickOpen.delete(id); await Store.delProject(id); }
      psel.clear(); pselMode = false; refreshProjects(); toast(`Deleted ${ids.length} video${ids.length > 1 ? 's' : ''}`);
    };
    document.addEventListener('keydown', (e) => { if (e.key === 'Escape' && pselMode && !$('#home').classList.contains('hidden')) { pselMode = false; psel.clear(); refreshProjects(); } });
  }
  for (const id of [...psel]) if (!projects.has(id)) psel.delete(id);
  bar.classList.toggle('hidden', !pselMode);
  bar.querySelector('.pselN').textContent = psel.size ? `${psel.size} selected` : 'Click videos to select them';
  bar.querySelector('#pselDel').disabled = !psel.size;
  if (bar._pk) { bar._pk.button.disabled = !psel.size; if (!psel.size) bar._pk.close(); }
  const all = [...projects.values()].filter(p => !p.demo && !(p.review && p.review.archived));
  bar.querySelector('#pselAll').textContent = all.length && all.every(p => psel.has(p.id)) ? 'Clear all' : 'Select all';
}
/* drag a box over videos on the home screen to select them (press on an empty spot, then drag) */
(function () {
  let m = null;
  document.addEventListener('pointerdown', (e) => {
    const box = $('#pipeline');
    if (e.button !== 0 || !box || $('#home').classList.contains('hidden') || !box.contains(e.target)) return;
    if (e.target.closest('.vcard, button, a, input, select, textarea, label, summary, [contenteditable=true]')) return;
    m = { x: e.clientX, y: e.clientY, base: (pselMode || e.shiftKey || e.metaKey) ? new Set(psel) : new Set(), el: null };
  });
  document.addEventListener('pointermove', (e) => {
    if (!m) return;
    if (!m.el) {
      if (Math.hypot(e.clientX - m.x, e.clientY - m.y) < 6) return;
      m.el = document.createElement('div'); m.el.className = 'pmarq'; document.body.appendChild(m.el);
      document.body.classList.add('noselect');
    }
    const x1 = Math.min(m.x, e.clientX), y1 = Math.min(m.y, e.clientY), x2 = Math.max(m.x, e.clientX), y2 = Math.max(m.y, e.clientY);
    Object.assign(m.el.style, { left: x1 + 'px', top: y1 + 'px', width: (x2 - x1) + 'px', height: (y2 - y1) + 'px' });
    const next = new Set(m.base);
    $$('#pipeline .vcard[data-pid]').forEach(c => { const r = c.getBoundingClientRect(); if (r.right > x1 && r.left < x2 && r.bottom > y1 && r.top < y2) next.add(c.dataset.pid); });
    const changed = next.size !== psel.size || [...next].some(id => !psel.has(id));
    if (changed || !pselMode) { psel.clear(); next.forEach(id => psel.add(id)); pselMode = true; refreshProjects(); }
  });
  document.addEventListener('pointerup', () => {
    if (!m) return;
    if (m.el) { m.el.remove(); document.body.classList.remove('noselect'); const stop = (ev) => { ev.stopPropagation(); ev.preventDefault(); }; window.addEventListener('click', stop, { capture: true, once: true }); setTimeout(() => window.removeEventListener('click', stop, true), 50); }
    m = null;
  });
})();
function refreshProjects() {
  const box = $('#pipeline');
  if (!box) return;
  pselBar();
  box.classList.toggle('pselmode', pselMode);
  const list = [...projects.values()].sort((a, b) => b.created - a.created);
  const groups = { review: [], approved: [], editing: [], exported: [] };
  for (const p of list) if (!p.demo) groups[stageOf(p)].push(p);
  box.innerHTML = '';
  if (!list.length) { box.innerHTML = '<div class="muted small">No projects yet. Drop a video above.</div>'; return; }
  const prods = (settingsCache && settingsCache.products) || [];

  const section = (title, items, countCls, extra) => {
    const sec = document.createElement('section'); sec.className = 'psec';
    const head = document.createElement('div'); head.className = 'psec-head';
    const h = document.createElement('h2'); h.textContent = title;
    const c = document.createElement('span'); c.className = 'count ' + (countCls || ''); c.textContent = items.length;
    head.append(h, c);
    const sp = document.createElement('div'); sp.className = 'spacer'; head.append(sp);
    if (extra) head.append(...extra);
    if (items.length) {   // Select (whole pipeline) / select this section
      const sb = document.createElement('button'); sb.className = 'linkbtn psel-sec';
      const allIn = items.every(p => psel.has(p.id));
      sb.textContent = !pselMode ? 'Select' : allIn ? 'Unselect these' : 'Select these';
      sb.onclick = () => { if (!pselMode) pselMode = true; else if (allIn) items.forEach(p => psel.delete(p.id)); else items.forEach(p => psel.add(p.id)); refreshProjects(); };
      head.append(sb);
    }
    sec.append(head);
    box.append(sec);
    return sec;
  };
  const delBtn = (p) => {
    const del = document.createElement('button');
    del.className = 'del'; del.setAttribute('aria-label', 'Delete project'); del.textContent = '×';
    del.onclick = async (e) => {
      e.stopPropagation();
      if (!(await ask(`Delete "${p.name}"? The project and its video are removed from BestTake (your original file and anything already exported aren't touched).`, 'Delete'))) return;
      projects.delete(p.id); await Store.delProject(p.id); refreshProjects();
    };
    return del;
  };
  const chip = (text, cls, icon) => {
    const s = document.createElement('span'); s.className = 'chip ' + (cls || '');
    if (icon) s.insertAdjacentHTML('afterbegin', icon);
    s.append(document.createTextNode(text)); return s;
  };
  const productChip = (p) => {
    const pr = productOf(p, prods);
    return pr ? chip(pr.name, 'ok', ICON_BAG) : chip('No product', 'warn', ICON_WARN);
  };
  const btn = (label, cls, fn) => { const b = document.createElement('button'); b.className = 'btn sm ' + (cls || ''); b.textContent = label; b.onclick = (e) => { e.stopPropagation(); fn(); }; return b; };
  const fillChips = (chips, p) => {
    chips.innerHTML = '';
    const r = p.review || {};
    const kept = (p.segments || []).reduce((a, x) => a + (x.keep ? (x.end - x.start) / (x.speed > 0 ? x.speed : 1) : 0), 0);
    const pc = productChip(p); pc.classList.add('click'); pc.title = 'Edit product'; chips.append(pc);
    const cc = chip('Caption: ' + (r.caption && r.caption.trim() ? (r.captionSource === 'ai' ? 'AI' : 'yours') : 'auto'), 'click'); cc.title = 'Edit caption'; chips.append(cc);
    const tags = parseTags(r.tags);
    if (tags.length) chips.append(chip(`+${tags.length} campaign tag${tags.length > 1 ? 's' : ''}`, ''));
    chips.append(chip(fmt(kept), ''));
  };
  const card = (p, buttons) => {
    const c = document.createElement('article'); c.className = 'vcard' + (quickOpen.has(p.id) ? ' open' : ''); c.dataset.pid = p.id;
    c.title = 'Open video'; c.tabIndex = 0;
    c.onclick = (e) => {
      if (pselMode || e.metaKey || e.ctrlKey) { e.preventDefault(); pselMode = true; psel.has(p.id) ? psel.delete(p.id) : psel.add(p.id); refreshProjects(); return; }
      location.hash = '#' + p.id;
    };
    if (pselMode) { c.classList.add('pick'); c.classList.toggle('picked', psel.has(p.id)); c.title = psel.has(p.id) ? 'Selected: click to unselect' : 'Click to select'; c.setAttribute('aria-pressed', psel.has(p.id) ? 'true' : 'false');
      const ck = document.createElement('span'); ck.className = 'pselck'; ck.setAttribute('aria-hidden', 'true'); ck.textContent = psel.has(p.id) ? '✓' : ''; c.append(ck); }
    c.onkeydown = (e) => { if (e.key === 'Enter' && e.target === c) location.hash = '#' + p.id; };
    const th = document.createElement('div'); th.className = 'vthumb';
    if (p.thumb) th.style.backgroundImage = `url("${p.thumb}")`;
    const body = document.createElement('div'); body.className = 'vbody';
    const nm = document.createElement('div'); nm.className = 'vname'; nm.textContent = p.name;
    const chips = document.createElement('div'); chips.className = 'chips';
    fillChips(chips, p);
    const qbox = document.createElement('div'); qbox.className = 'quick-box';
    const toggleQuick = () => {
      if (quickOpen.has(p.id)) { quickOpen.delete(p.id); c.classList.remove('open'); qbox.innerHTML = ''; qb.textContent = 'Quick edit'; return; }
      quickOpen.add(p.id); c.classList.add('open'); qb.textContent = 'Done';
      qbox.replaceChildren(detailsForm(p, { compact: true, onChange: () => fillChips(chips, p) }));
    };
    chips.onclick = (e) => { if (e.target.closest('.chip.click')) { e.stopPropagation(); if (!quickOpen.has(p.id)) toggleQuick(); } };
    const qb = btn(quickOpen.has(p.id) ? 'Done' : 'Quick edit', '', toggleQuick);
    const bt = document.createElement('div'); bt.className = 'vbtns'; bt.append(qb, ...buttons);
    body.append(nm, chips, bt);
    c.append(th, body, delBtn(p), qbox);
    if (quickOpen.has(p.id)) qbox.append(detailsForm(p, { compact: true, onChange: () => fillChips(chips, p) }));
    return c;
  };

  // 1. ready for review
  const needProd = groups.review.filter(p => !productOf(p, prods)).length;
  const hint = document.createElement('span'); hint.className = 'muted small';
  hint.textContent = needProd ? `${needProd} still need${needProd > 1 ? '' : 's'} a product` : '';
  const s1 = section('Ready for review', groups.review, 'pink', [hint]);
  const g1 = document.createElement('div'); g1.className = 'pgrid';
  if (!groups.review.length) g1.innerHTML = '<div class="muted small">Nothing waiting. Finished cuts land here.</div>';
  for (const p of groups.review) g1.append(card(p, [
    btn('Approve', 'primary', () => quickApprove(p)),
  ]));
  s1.append(g1);

  // 2. approved, waiting for the batch export
  const exportAll = document.createElement('button');
  exportAll.className = 'btn primary'; exportAll.disabled = !groups.approved.length;
  exportAll.textContent = `Export all approved (${groups.approved.length})`;
  exportAll.onclick = () => exportAllApproved();
  // test mode: the uploader skips the product and posts as "Only you" instead of saving a draft
  const tst = document.createElement('label'); tst.className = 'testsw' + (settingsCache && settingsCache.uploadTest ? ' on' : '');
  tst.title = 'For testing: no product, posted privately (Only you). Turn off for real drafts.';
  const tcb = document.createElement('input'); tcb.type = 'checkbox'; tcb.checked = !!(settingsCache && settingsCache.uploadTest);
  tcb.onchange = async () => { const st = await getSettings(); st.uploadTest = tcb.checked; await saveSettings(); refreshProjects(); toast(tcb.checked ? 'Test mode on: uploads skip the product and post as Only you' : 'Test mode off: uploads save drafts with the product'); };
  tst.append(tcb, document.createTextNode(' Test mode (private post)'));
  const s2 = section('Approved', groups.approved, 'green', [tst, exportAll]);
  const g2 = document.createElement('div'); g2.className = 'pgrid';
  if (!groups.approved.length) g2.innerHTML = '<div class="muted small">Approve videos above, then export them together.</div>';
  for (const p of groups.approved) g2.append(card(p, [
    btn('Back to review', '', async () => { p.review.approved = false; await Store.putProject(p); refreshProjects(); }),
  ]));
  s2.append(g2);

  // 3. still editing
  if (groups.editing.length) {
    const s3 = section('Editing', groups.editing, '');
    const g3 = document.createElement('div'); g3.className = 'pgrid';
    for (const p of groups.editing) {
      const c = document.createElement('article'); c.className = 'vcard';
      const th = document.createElement('div'); th.className = 'vthumb';
      if (p.thumb) th.style.backgroundImage = `url("${p.thumb}")`;
      const body = document.createElement('div'); body.className = 'vbody';
      const nm = document.createElement('div'); nm.className = 'vname'; nm.textContent = p.name;
      const bar = document.createElement('div'); bar.className = 'bar'; bar.innerHTML = '<div></div>';
      const st = document.createElement('div'); st.className = 'muted small';
      if (p.status === 'error') { st.textContent = 'Error: ' + (p.error || 'failed'); st.className = 'small'; st.style.color = '#FF9C9C'; }
      else { st.textContent = statusText(p); bar.firstChild.style.width = Math.round((p.progress || 0) * 100) + '%'; bar.firstChild.style.background = 'var(--blue)'; }
      body.append(nm, bar, st);
      const acts = document.createElement('div'); acts.className = 'vacts';
      if (['queued', 'preparing', 'transcribing', 'judging', 'needs-engine', 'interrupted'].includes(p.status)) acts.append(btn('Stop', '', () => stopProcessing(p.id)));
      else if (p.status === 'stopped' || p.status === 'error') acts.append(btn('Try again', '', () => retryProcessing(p.id)));
      if (acts.childNodes.length) body.append(acts);
      c.append(th, body, delBtn(p));
      c.style.cursor = 'pointer'; c.onclick = () => { location.hash = '#' + p.id; };
      g3.append(c);
    }
    s3.append(g3);
  }

  // 4. sent to TikTok
  if (groups.exported.length) {
    const waiting = groups.exported.filter(p => p.review.upload !== 'drafted').length;
    const extra = [];
    if (waiting) extra.push(btn(`Run uploader (${waiting})`, '', () => runUploaderUI()));
    extra.push(btn('Open TikTok drafts', '', () => openTikTokDrafts()));
    extra.push(btn('Clear drafted', '', async () => {
      for (const p of groups.exported) if (p.review.upload === 'drafted') { p.review.archived = true; await Store.putProject(p); }
      refreshProjects();
    }));
    const s4 = section('Exported to TikTok', groups.exported.filter(p => !p.review.archived), 'green', extra);
    const g4 = document.createElement('div'); g4.style.cssText = 'display:flex;flex-direction:column;gap:8px';
    for (const p of groups.exported) {
      if (p.review.archived) continue;
      const r = p.review;
      const row = document.createElement('article'); row.className = 'vrow';
      const th = document.createElement('div'); th.className = 'vthumb';
      if (p.thumb) th.style.backgroundImage = `url("${p.thumb}")`;
      const mn = document.createElement('div'); mn.className = 'vmain';
      const nm = document.createElement('div'); nm.style.cssText = 'font-size:14px;font-weight:500'; nm.textContent = p.name;
      const fl = document.createElement('div'); fl.className = 'muted small'; fl.textContent = (r.exportDir || '').replace(/^.*\/Content\//, 'Content / ').replace(/\//g, ' / ');
      mn.append(nm, fl);
      const st = document.createElement('span'); st.className = 'vstat';
      const map = { drafted: ['In TikTok drafts', '#7FE0B5'], failed: ['Upload failed: ' + (r.uploadError || 'see log'), '#FF9C9C'], waiting: ['Waiting for uploader', '#FFC27A'] };
      const [label, color] = map[r.upload] || map.waiting;
      st.style.color = color; st.innerHTML = '<i></i>'; st.append(document.createTextNode(label));
      const back = btn('Back to review', '', async () => { r.exported = false; r.approved = false; r.upload = null; await Store.putProject(p); refreshProjects(); });
      const qb = btn('Quality', '', async () => {
        const d = await Native.getDesk(true); if (!d) return;
        const f1 = `${r.exportDir}/${r.exportBase}.mp4`, f2 = `${r.exportDir}/Uploaded/${r.exportBase}.mp4`;
        const fin = (await d.fs.exists(f2).catch(() => false)) ? f2 : (await d.fs.exists(f1).catch(() => false)) ? f1 : null;
        if (!fin) { toast('The exported file is no longer in its folder'); return; }
        const keys = Array.isArray(p.sources) && p.sources.length ? [...new Set(p.sources.map(x => x.file))].slice(0, 3) : [p.id];
        Inspector.open({ originals: keys.map((k, i) => ({ key: k, label: keys.length > 1 ? `Original ${i + 1}` : 'Original' })), finalPath: fin });
      });
      qb.title = 'Compare the original footage with the file sent to TikTok';
      row.append(th, mn, productChip(p), st, qb, back);
      g4.append(row);
    }
    s4.append(g4);
  }
}
function statusText(p) {
  if (p.status === 'interrupted') return 'Paused – open to continue';
  if (p.status === 'judging') return 'Claude is picking your best takes…';
  if (p.status === 'needs-engine') return 'Waiting for the one-time speech engine setup (on the home screen)';
  if (p.status === 'stopped') return 'Stopped';
  if (p.status === 'transcribing' && !Speech.isReady() && engineMsg) return engineMsg;
  return { queued: 'Waiting…', preparing: 'Preparing video…', transcribing: `Listening… ${Math.round((p.progress || 0) * 100)}%` }[p.status] || p.status;
}

/* =========================================================
   EDITOR STATE
   ========================================================= */
let P = null;              // project
let pps = 40;              // pixels per second on timeline
let basePps = 40;
let sel = null;            // {type:'seg'|'ov'|'cap', id}
let undoStack = [], redoStack = [];
let saveTimer = null;
const video = $('#video');
const canvas = $('#ovCanvas');
const ctx = canvas.getContext('2d');
const imgCache = {};
let drawn = [];            // last drawn hit boxes [{kind, id, box:[x,y,w,h]}]
let captionsCache = null;

const EDIT_KEYS = ['segments', 'overlays', 'captions', 'words', 'settings', 'fit', 'name', 'effects', 'defaultSpeed', 'sounds'];
const snapshot = () => JSON.stringify(EDIT_KEYS.reduce((o, k) => (o[k] = P[k], o), {}));
function restore(s) { Object.assign(P, JSON.parse(s)); captionsCache = null; renderAll(); scheduleSave(); }
function pushHistory() { undoStack.push(snapshot()); if (undoStack.length > 200) undoStack.shift(); redoStack = []; }
function mutate(fn) { pushHistory(); fn(); afterChange(); }
function afterChange() {
  renumber(); captionsCache = null; renderAll(); scheduleSave();
  if (Player.isPlaying()) Player.restart(curSrc()); // hear edits right away
}
function undo() { if (!undoStack.length) return; redoStack.push(snapshot()); restore(undoStack.pop()); }
function redo() { if (!redoStack.length) return; undoStack.push(snapshot()); restore(redoStack.pop()); }
function renumber() { P.segments.sort((a, b) => a.start - b.start); tidySlivers(); P.segments.forEach((s, i) => s.id = i); }
// a cut piece under 2 frames sitting between two kept clips is invisible and only causes a jump: fold it back in
function tidySlivers() {
  const sg = P.segments;
  for (let i = sg.length - 2; i >= 1; i--) {
    const c = sg[i], a = sg[i - 1], b = sg[i + 1];
    if (!c.keep && c.end - c.start < 0.07 && a.keep && b.keep && Math.abs(a.end - c.start) < 0.002 && Math.abs(c.end - b.start) < 0.002) { a.end = c.end; sg.splice(i, 1); }
  }
}

function scheduleSave() {
  $('#savedState').textContent = 'Saving…';
  clearTimeout(saveTimer);
  const proj = P;
  saveTimer = setTimeout(async () => {
    try { await Store.putProject(proj); $('#savedState').textContent = 'Saved in this browser'; }
    catch (e) { $('#savedState').textContent = 'Not saved'; }
  }, 500);
}

/* ---------- time helpers ---------- */
const segAt = (t) => P.segments.find(s => t >= s.start && t < s.end) || P.segments[P.segments.length - 1];
const nextKeep = (t) => P.segments.find(s => s.keep && s.end > t + 0.01);
const spd = (s) => (s && s.speed > 0 ? s.speed : 1);
const keptTotal = () => P.segments.reduce((a, s) => a + (s.keep ? (s.end - s.start) / spd(s) : 0), 0);
/* Clip order: clips play in recording order unless you drag one somewhere else. A moved clip
   gets an "ord" key (in seconds, between its new neighbours); everything else sorts by its start. */
const okey = (s) => (s.ord != null ? s.ord : s.start);
const byOrder = (a, b) => (okey(a) - okey(b)) || (a.start - b.start);
const hasOrder = () => P.segments.some(s => s.ord != null);
const orderedKept = () => P.segments.filter(s => s.keep).sort(byOrder);
// the first clip on the TIMELINE (a moved or added clip can come before the first one recorded)
const firstOnTimeline = (p = P) => p.segments.filter(s => s.keep).sort(byOrder)[0];
function outTime(t) {
  if (hasOrder()) {
    const ks = orderedKept();
    const s0 = ks.find(s => t >= s.start && t < s.end);
    let o = 0;
    if (s0) { for (const s of ks) { if (s === s0) return o + (t - s.start) / spd(s); o += (s.end - s.start) / spd(s); } }
    // on cut footage: the output position right after the kept clip that comes before it in the recording
    const prev = ks.filter(s => s.end <= t + 0.001).sort((a, b) => b.end - a.end)[0];
    if (!prev) return 0;
    for (const s of ks) { o += (s.end - s.start) / spd(s); if (s === prev) return o; }
    return o;
  }
  let o = 0;
  for (const s of P.segments) {
    if (s.start >= t) break;
    if (s.keep) o += (Math.min(t, s.end) - s.start) / spd(s);
  }
  return o;
}
// clips that come out of a recut get the speed you set for all clips
function withSpeed(segs) { const v = P.defaultSpeed || 1; if (v !== 1) segs.forEach(x => { if (x.keep) x.speed = v; }); return segs; }

/* ---------- captions from words ---------- */
function buildCaptions() {
  if (captionsCache) return captionsCache;
  const c = P.captions, out = [];
  const kept = (w) => { const m = (w.start + w.end) / 2; const s = segAt(m); return s && s.keep && m >= s.start && m < s.end; };
  const ws = P.words.filter(w => !w.auto && kept(w));
  let cur = [];
  const flush = () => {
    if (!cur.length) return;
    out.push({ start: cur[0].start, end: cur[cur.length - 1].end, text: cur.map(w => w.w).join(' ') });
    cur = [];
  };
  for (let i = 0; i < ws.length; i++) {
    const w = ws[i], prev = cur[cur.length - 1];
    if (prev && (w.start - prev.end > 0.5 || cur.length >= c.words || /[.?!,]$/.test(prev.w) || segAt((w.start + w.end) / 2) !== segAt((prev.start + prev.end) / 2))) flush();
    cur.push(w);
  }
  flush();
  // hold each caption until the next one starts (unless there is a long gap)
  for (let i = 0; i < out.length; i++) {
    const nxt = out[i + 1];
    out[i].end = nxt ? Math.min(nxt.start, out[i].end + 0.8) : out[i].end + 0.5;
    out[i].id = i;
  }
  captionsCache = out;
  return out;
}

/* =========================================================
   DRAWING (shared by preview and export, so what you see is what you get)
   ========================================================= */
const FONT = '"TikTok Sans", -apple-system, "SF Pro Display", "Helvetica Neue", Arial, "Apple Color Emoji", sans-serif';
// TikTok's own "Classic" font: redraw once it has loaded so the preview never shows a fallback
if (document.fonts) Promise.all([document.fonts.load('500 64px "TikTok Sans"'), document.fonts.load('800 64px "TikTok Sans"')]).then(() => { captionsCache = null; if (typeof P !== 'undefined' && P) draw(); }).catch(() => {});
function wrapLines(c, text, maxW) {
  const lines = [];
  for (const para of String(text).split('\n')) {
    let line = '';
    for (const word of para.split(/\s+/)) {
      const test = line ? line + ' ' + word : word;
      if (line && c.measureText(test).width > maxW) { lines.push(line); line = word; } else line = test;
    }
    lines.push(line);
  }
  return lines;
}
// item: {type:'text', text, x, y, size, color, bg, style, rot} | {type:'image', src, x, y, w, rot} | {type:'sticker', kind, color, x, y, w, rot}
// t = timeline time (seconds) — animated stickers use it; rot = degrees, around the item's center
function drawItem(c, it, W, H, t) {
  if (it.type === 'sticker') return drawSticker(c, it, W, H, t);
  const rot = +it.rot || 0;
  if (!rot) return drawItemBase(c, it, W, H);
  const cx = it.x * W, cy = it.y * H;
  c.save(); c.translate(cx, cy); c.rotate(rot * Math.PI / 180); c.translate(-cx, -cy);
  const b = drawItemBase(c, it, W, H);
  c.restore();
  return b && rotBox(b, cx, cy, rot);
}
// the upright box that holds a box turned by deg around (cx, cy)
function rotBox(b, cx, cy, deg) {
  const r = deg * Math.PI / 180, co = Math.cos(r), si = Math.sin(r);
  const pts = [[b[0], b[1]], [b[0] + b[2], b[1]], [b[0], b[1] + b[3]], [b[0] + b[2], b[1] + b[3]]].map(([x, y]) => [cx + (x - cx) * co - (y - cy) * si, cy + (x - cx) * si + (y - cy) * co]);
  const xs = pts.map(p => p[0]), ys = pts.map(p => p[1]);
  const x0 = Math.min(...xs), y0 = Math.min(...ys);
  return [x0, y0, Math.max(...xs) - x0, Math.max(...ys) - y0];
}

/* ---------- Animated stickers: drawn as shapes at full output size, so they stay sharp ---------- */
// intro = seconds of draw-on at the start; period = loop length afterwards (0 = holds still)
const STICKERS = [
  { kind: 'arrow', name: 'Bouncing arrow', color: '#FF2B2B', aspect: 2.5, shaft: 0.24, head: 0.32, w: 0.09, intro: 0, period: 0.7 },
  { kind: 'circle', name: 'Pulse circle', color: '#FF2B2B', aspect: 1, w: 0.36, intro: 0.35, period: 0.9 },
  { kind: 'underline', name: 'Underline', color: '#FF2B2B', aspect: 0.22, w: 0.5, intro: 0.4, period: 0 },
  { kind: 'check', name: 'Check mark', color: '#22C55E', aspect: 0.8, w: 0.2, intro: 0.45, period: 0 },
  { kind: 'sparkle', name: 'Sparkles', color: '#FFE14D', aspect: 1, w: 0.22, intro: 0, period: 1 },
];
const stickerSpec = (kind) => STICKERS.find(s => s.kind === kind) || STICKERS[0];
// seconds into the sticker's animation, snapped to whole frames; plus a key that's equal for frames that look the same
function stickerPhase(o, t, fps) {
  const sp = stickerSpec(o.kind), a = Math.max(0, (t == null ? o.start : t) - o.start);
  const k = Math.round(a * fps), ki = Math.round(sp.intro * fps);
  if (k < ki) return { a: k / fps, key: 'i' + k };
  if (!sp.period) return { a: sp.intro, key: 'h' };
  const n = Math.max(1, Math.round(sp.period * fps)), j = (k - ki) % n;
  return { a: sp.intro + j * sp.period / n, key: 'p' + j };
}
function shade(hex, f) {   // f < 0 darker, > 0 lighter
  const n = parseInt((hex || '#ff0000').slice(1), 16); let r = n >> 16 & 255, g = n >> 8 & 255, b = n & 255;
  const m = (v) => Math.round(f < 0 ? v * (1 + f) : v + (255 - v) * f);
  return `rgb(${m(r)},${m(g)},${m(b)})`;
}
function drawSticker(c, it, W, H, t) {
  const sp = stickerSpec(it.kind), col = it.color || sp.color;
  const w = (it.w || sp.w) * W, h = w * sp.aspect, cx = it.x * W, cy = it.y * H;
  const a = t == null ? sp.intro + sp.period * 0.25 : Math.max(0, t - it.start), rot = +it.rot || 0;
  const ol = w * 0.075;   // white outline, like TikTok's stickers
  c.save();
  c.translate(cx, cy); if (rot) c.rotate(rot * Math.PI / 180);
  c.lineJoin = 'round'; c.lineCap = 'round';
  const shadowed = (fn) => { c.save(); c.shadowColor = 'rgba(0,0,0,.35)'; c.shadowBlur = w * 0.06; c.shadowOffsetY = w * 0.015; fn(); c.restore(); };
  if (sp.kind === 'arrow') {
    const yo = h * 0.14 * (0.5 - 0.5 * Math.cos(2 * Math.PI * a / sp.period));   // dips toward what it points at, then back
    c.translate(0, yo - h * 0.07);
    const sw = w * (sp.shaft || 0.36), hh = h * (sp.head || 0.4), top = -h / 2 + ol, bot = h / 2 - ol, hw = w / 2 - ol;
    const path = () => { c.beginPath(); c.moveTo(-sw / 2, top); c.lineTo(sw / 2, top); c.lineTo(sw / 2, bot - hh); c.lineTo(hw, bot - hh); c.lineTo(0, bot); c.lineTo(-hw, bot - hh); c.lineTo(-sw / 2, bot - hh); c.closePath(); };
    shadowed(() => { path(); c.lineWidth = ol * 2; c.strokeStyle = '#fff'; c.stroke(); });
    path(); c.lineWidth = ol * 2; c.strokeStyle = '#fff'; c.stroke();
    const g = c.createLinearGradient(-hw, 0, hw, 0);
    g.addColorStop(0, shade(col, -0.45)); g.addColorStop(0.3, col); g.addColorStop(0.6, shade(col, 0.12)); g.addColorStop(1, shade(col, -0.4));
    path(); c.fillStyle = g; c.fill();
    c.lineWidth = Math.max(1, w * 0.012); c.strokeStyle = shade(col, -0.55); c.stroke();
  } else if (sp.kind === 'circle') {
    const grow = Math.min(1, a / sp.intro), pul = a > sp.intro ? 1 + 0.06 * Math.sin(2 * Math.PI * (a - sp.intro) / sp.period) : 1;
    const R = (w / 2 - ol * 1.6) * pul, end = -Math.PI / 2 + 2 * Math.PI * (1 - Math.pow(1 - grow, 2));
    const arc = () => { c.beginPath(); c.arc(0, 0, R, -Math.PI / 2, end); };
    shadowed(() => { arc(); c.lineWidth = ol * 2.4; c.strokeStyle = '#fff'; c.stroke(); });
    arc(); c.lineWidth = ol * 1.2; c.strokeStyle = col; c.stroke();
  } else if (sp.kind === 'underline') {
    const p = Math.min(1, a / sp.intro), e = 1 - Math.pow(1 - p, 3), L = w / 2 - ol;
    c.beginPath();
    const N = 24;
    for (let i = 0; i <= N * e; i++) { const u = i / N, x = -L + 2 * L * u, y = Math.sin(u * Math.PI * 1.6) * h * 0.12 - u * h * 0.08; i ? c.lineTo(x, y) : c.moveTo(x, y); }
    shadowed(() => { c.lineWidth = h * 0.42; c.strokeStyle = '#fff'; c.stroke(); });
    c.lineWidth = h * 0.24; c.strokeStyle = col; c.stroke();
  } else if (sp.kind === 'check') {
    const p = Math.min(1, a / sp.intro), pts = [[-0.42, 0.02], [-0.12, 0.34], [0.44, -0.36]].map(([x, y]) => [x * w, y * h * 1.1]);
    const l1 = Math.hypot(pts[1][0] - pts[0][0], pts[1][1] - pts[0][1]), l2 = Math.hypot(pts[2][0] - pts[1][0], pts[2][1] - pts[1][1]);
    let d = (1 - Math.pow(1 - p, 2)) * (l1 + l2);
    c.beginPath(); c.moveTo(...pts[0]);
    if (d <= l1) c.lineTo(pts[0][0] + (pts[1][0] - pts[0][0]) * d / l1, pts[0][1] + (pts[1][1] - pts[0][1]) * d / l1);
    else { c.lineTo(...pts[1]); d -= l1; c.lineTo(pts[1][0] + (pts[2][0] - pts[1][0]) * d / l2, pts[1][1] + (pts[2][1] - pts[1][1]) * d / l2); }
    shadowed(() => { c.lineWidth = w * 0.24; c.strokeStyle = '#fff'; c.stroke(); });
    c.lineWidth = w * 0.13; c.strokeStyle = col; c.stroke();
  } else if (sp.kind === 'sparkle') {
    const stars = [[-0.18, -0.12, 0.5, 0], [0.27, -0.27, 0.3, 0.35], [0.22, 0.26, 0.36, 0.65]];
    for (const [x, y, s, ph] of stars) {
      const tw = 0.55 + 0.45 * (0.5 + 0.5 * Math.sin(2 * Math.PI * (a / sp.period + ph)));
      const r = s * w * 0.5 * tw;
      c.save(); c.translate(x * w, y * h); c.rotate(0.25 * Math.sin(2 * Math.PI * (a / sp.period + ph)));
      c.beginPath();
      for (let i = 0; i < 8; i++) { const ang = i * Math.PI / 4 - Math.PI / 2, rr = i % 2 ? r * 0.26 : r; c.lineTo(Math.cos(ang) * rr, Math.sin(ang) * rr); }
      c.closePath();
      shadowed(() => { c.lineWidth = Math.max(2, w * 0.035); c.strokeStyle = '#fff'; c.stroke(); });
      c.fillStyle = col; c.fill();
      c.restore();
    }
  }
  c.restore();
  return rotBox([cx - w / 2, cy - h / 2, w, h], cx, cy, rot);
}
function drawItemBase(c, it, W, H) {
  const S = W / 1080;
  if (it.type === 'image') {
    const img = imgCache[it.src];
    if (!img || !img.complete || !img.naturalWidth) return null;
    const w = it.w * W, h = w * img.naturalHeight / img.naturalWidth;
    const x = it.x * W - w / 2, y = it.y * H - h / 2;
    c.drawImage(img, x, y, w, h);
    return [x, y, w, h];
  }
  const fs = it.size * S;
  // TikTok "Classic" look: semibold, tight tracking, flat-top 3
  const wt = it.weight || 500;   // TikTok Sans Medium: measured against TikTok's own text (between 400 and 500, nearest 500)
  c.font = `${wt} ${fs}px ${FONT}`;
  c.letterSpacing = `${(-0.01 * fs).toFixed(2)}px`;
  c.textAlign = 'center'; c.textBaseline = 'middle';
  const text = it.upper ? String(it.text).toUpperCase() : it.text;
  const lines = wrapLines(c, text, W * 0.84);
  const lh = fs * 1.16;
  const maxW = Math.max(...lines.map(l => c.measureText(l).width), 1);
  const boxed = it.style === 'box' || it.style === 'soft';
  const padX = boxed ? fs * 0.36 : fs * 0.1, padY = boxed ? fs * 0.12 : fs * 0.05;
  const bw = maxW + padX * 2, bh = lines.length * lh + padY * 2;
  const cx = it.x * W, cy = it.y * H;
  const x0 = cx - bw / 2, y0 = cy - bh / 2;
  const lw = it.style === 'outline' ? fs * 0.16 : 0;  // TikTok-style black outline (half sits under the fill)
  // corner-handle scale: the whole block grows/shrinks as laid out, lines don't re-wrap
  const sc = it.scale && Math.abs(it.scale - 1) > 0.001 ? it.scale : 1;
  c.save();
  if (sc !== 1) { c.translate(cx, cy); c.scale(sc, sc); c.translate(-cx, -cy); }
  if (boxed) {
    c.fillStyle = it.bg || '#FFFFFF';
    if (it.style === 'soft') c.globalAlpha = 0.5;
    // TikTok-style: each line gets its own box hugging its width; boxes join with
    // rounded outer corners and curved inner corners where the width steps
    const r = fs * 0.26, rows = lines.map((l, i) => {
      const w = c.measureText(l).width + padX * 2;
      return { L: cx - w / 2, R: cx + w / 2, T: i ? y0 + padY + lh * i : y0, B: i === lines.length - 1 ? y0 + bh : y0 + padY + lh * (i + 1) };
    });
    c.beginPath();
    rows.forEach(o => { if (c.roundRect) c.roundRect(o.L, o.T, o.R - o.L, o.B - o.T, r); else c.rect(o.L, o.T, o.R - o.L, o.B - o.T); });
    for (let i = 0; i + 1 < rows.length; i++) {
      const A = rows[i], Bw = rows[i + 1], J = A.B;
      const L = Math.max(A.L, Bw.L), R = Math.min(A.R, Bw.R);
      c.rect(L, J - r, R - L, r * 2);  // square off the narrower line's corners at the seam
      const dl = A.L - Bw.L, dr = Bw.R - A.R;  // >0: lower line sticks out
      const fl = Math.min(r, Math.abs(dl)), fr = Math.min(r, Math.abs(dr));
      if (dl > 0.5) { c.moveTo(A.L, J); c.lineTo(A.L, J - fl); c.arc(A.L - fl, J - fl, fl, 0, Math.PI / 2); c.closePath(); }
      else if (dl < -0.5) { c.moveTo(Bw.L, J); c.lineTo(Bw.L - fl, J); c.arc(Bw.L - fl, J + fl, fl, -Math.PI / 2, 0); c.closePath(); }
      if (dr > 0.5) { c.moveTo(A.R, J); c.lineTo(A.R, J - fr); c.arc(A.R + fr, J - fr, fr, Math.PI, Math.PI / 2, true); c.closePath(); }
      else if (dr < -0.5) { c.moveTo(Bw.R, J); c.lineTo(Bw.R + fr, J); c.arc(Bw.R + fr, J + fr, fr, -Math.PI / 2, Math.PI, true); c.closePath(); }
    }
    c.fill();
    c.globalAlpha = 1;
  }
  if (it.style === 'shadow') { c.shadowColor = 'rgba(0,0,0,.65)'; c.shadowBlur = fs * 0.18; c.shadowOffsetY = fs * 0.04; }
  lines.forEach((l, i) => {
    const y = y0 + padY + lh * (i + 0.5);
    if (lw) { c.lineJoin = 'round'; c.lineWidth = lw; c.strokeStyle = '#000'; c.strokeText(l, cx, y); }
    c.fillStyle = it.color || '#FFFFFF';
    c.fillText(l, cx, y);
  });
  c.restore();
  c.letterSpacing = '0px';
  const m = lw + (it.style === 'shadow' ? fs * 0.25 : 2);
  const hw = (bw / 2 + m) * sc, hh = (bh / 2 + m) * sc;
  return [cx - hw, cy - hh, hw * 2, hh * 2];
}
/* TikTok-style text presets: each sets the look, the colors stay editable */
const TEXT_PRESETS = [
  { style: 'plain', name: 'Plain', color: '#FFFFFF' },
  { style: 'outline', name: 'Outline', color: '#FFFFFF' },
  { style: 'box', name: 'Box', color: '#000000', bg: '#FFFFFF' },
  { style: 'soft', name: 'Soft box', color: '#FFFFFF', bg: '#FFFFFF' },
  { style: 'shadow', name: 'Shadow', color: '#FFFFFF' },
];
function presetChips(box, cur, onPick) {
  box.innerHTML = '';
  for (const p of TEXT_PRESETS) {
    const b = document.createElement('button'); b.type = 'button';
    b.className = 'tstyle s-' + p.style + (cur === p.style ? ' on' : '');
    b.title = p.name; b.setAttribute('aria-label', p.name + ' text style'); b.setAttribute('aria-pressed', cur === p.style);
    b.innerHTML = '<span>Aa</span>';
    b.onclick = () => onPick(p);
    box.appendChild(b);
  }
}
function captionItem(cap) {
  const c = P.captions;
  return { type: 'text', text: cap.text, x: 0.5, y: c.y, size: c.size, color: c.color, style: 'outline', upper: c.upper };
}
function loadImg(key) {
  if (imgCache[key]) return imgCache[key];
  const img = new Image();
  img.onload = () => draw();
  imgCache[key] = img;
  Store.getFile(key).then(b => { if (b) img.src = URL.createObjectURL(b); });
  return img;
}

function sizeCanvas() {
  // untransformed size × zoom, so text stays crisp when zoomed in
  const dpr = (window.devicePixelRatio || 1) * Math.min(PZ.z, 3);
  const w = Math.round(canvas.offsetWidth * dpr), h = Math.round(canvas.offsetHeight * dpr);
  if (canvas.width !== w || canvas.height !== h) { canvas.width = w; canvas.height = h; }
}
function draw() {
  if (!P || !P.segments.length) return;
  sizeCanvas();
  const W = canvas.width, H = canvas.height;
  ctx.clearRect(0, 0, W, H);
  drawn = [];
  const t = shownSrc();
  const seg = segAt(t);
  for (const o of P.overlays) {
    if (!ovOn(o, t)) continue;
    if (o.type === 'image') loadImg(o.src);
    const box = drawItem(ctx, o, W, H, o.type === 'sticker' && !Player.isPlaying() ? o.start + performance.now() / 1000 % 60 : t);
    if (box) drawn.push({ kind: 'ov', id: o.id, box });
  }
  if (P.captions.enabled) {
    const cap = buildCaptions().find(c => t >= c.start && t < c.end);
    if (cap) { const box = drawItem(ctx, captionItem(cap), W, H); if (box) drawn.push({ kind: 'cap', id: cap.id, box }); }
  }
  // selection outline
  const hit = sel && drawn.find(d => (sel.type === 'ov' && d.kind === 'ov' && d.id === sel.id) || (sel.type === 'cap' && d.kind === 'cap'));
  if (hit) {
    ctx.save(); ctx.setLineDash([6, 4]); ctx.strokeStyle = '#4C8DFF'; ctx.lineWidth = 2; ctx.strokeRect(...hit.box); ctx.restore();
    if (hit.kind === 'ov') {   // corner handles: drag one to resize (the computer version of pinch)
      const hs = handleSize();
      ctx.save(); ctx.fillStyle = '#fff'; ctx.strokeStyle = '#4C8DFF'; ctx.lineWidth = 2;
      for (const [cx, cy] of boxCorners(hit.box)) { ctx.beginPath(); ctx.rect(cx - hs / 2, cy - hs / 2, hs, hs); ctx.fill(); ctx.stroke(); }
      // rotate handle above the box
      const [rx, ry] = rotHandlePos(hit.box);
      ctx.beginPath(); ctx.moveTo(rx, hit.box[1]); ctx.lineTo(rx, ry + hs * 0.7); ctx.stroke();
      ctx.beginPath(); ctx.arc(rx, ry, hs * 0.7, 0, Math.PI * 2); ctx.fill(); ctx.stroke();
      ctx.beginPath(); ctx.arc(rx, ry, hs * 0.32, -Math.PI * 0.9, Math.PI * 0.5); ctx.stroke();
      ctx.restore();
    }
  }
  if (seg && !seg.keep && !$('#skipCuts').checked) {
    ctx.fillStyle = 'rgba(0,0,0,.55)'; ctx.fillRect(0, 0, W, H);
    ctx.fillStyle = '#fff'; ctx.font = `700 ${W * 0.05}px ${FONT}`; ctx.textAlign = 'center';
    ctx.fillText('CUT · ' + reasonLabel(seg).toLowerCase(), W / 2, H * 0.08);
  }
  applyView();
}

/* =========================================================
   EDITOR LOAD
   ========================================================= */
let openId = null, videoUrl = null;
function showProcessing(p) {
  $('#workspace').classList.add('hidden'); $('#tlWrap').classList.add('hidden'); $('#processing').classList.remove('hidden');
  $$('#recutBtn,#exportBtn,#undoBtn,#redoBtn').forEach(b => b.disabled = true);
  $('#projName').value = p.name;
  const stopB = $('#procStop'), retryB = $('#procRetry');
  stopB.onclick = () => stopProcessing(p.id); retryB.onclick = () => retryProcessing(p.id);
  const ended = p.status === 'error' || p.status === 'stopped';
  stopB.classList.toggle('hidden', ended); retryB.classList.toggle('hidden', !ended);
  if (ended) {
    $('#procLabel').textContent = p.status === 'stopped' ? 'Stopped. Try again, or go back to your projects.' : 'Something went wrong: ' + (p.error || '');
    $('.spinner').classList.add('hidden'); $('#procBar').style.width = '0%';
    return;
  }
  $('.spinner').classList.remove('hidden');
  $('#procLabel').textContent = statusText(p);
  $('#procBar').style.width = Math.round((p.progress || 0) * 100) + '%';
}
async function openEditor(id) {
  if (window.playerZoomReset) try { playerZoomReset(); } catch (_) {}
  $('#home').classList.add('hidden');
  $('#editor').classList.remove('hidden');
  const p = projects.get(id);
  if (!p) { toast('Project not found'); location.hash = ''; return; }
  openId = id;
  if (p.status !== 'ready') {
    P = null;
    if (p.status === 'interrupted' || (p.status === 'needs-engine' && engineInstalled)) { p.status = 'queued'; queue.push(id); runQueue(); }
    showProcessing(p);
    return;
  }
  const file = await Store.getFile(id);
  if (!file) { showProcessing({ ...p, status: 'error', error: 'The video for this project is no longer stored in this browser. Import it again.' }); return; }
  $('#processing').classList.add('hidden'); $('#workspace').classList.remove('hidden'); $('#tlWrap').classList.remove('hidden');
  $$('#recutBtn,#exportBtn,#undoBtn,#redoBtn').forEach(b => b.disabled = false);
  $('#projName').value = p.name;
  P = p;
  P.overlays = P.overlays || [];
  P.sounds = P.sounds || [];
  SFX.preload(P.sounds); SFX.renderList();
  P.effects = P.effects || [];
  P.captions = Object.assign({ ...DEFAULT_CAPTIONS }, P.captions || {});
  renderEditorDetails();
  { const sb = $('#saveClipBtn'); if (sb) sb.classList.remove('hidden'); }
  for (const q of ['#addClip', '#replaceClip']) { const ac = $(q); if (ac) ac.classList.toggle('hidden', !(p.kind === 'textpost' && Array.isArray(p.sources) && p.sources.length)); }
  for (const o of P.overlays || []) if (o.type === 'text' && o.style === 'plain' && !o.v2style) { o.style = 'shadow'; o.v2style = true; }
  if (!P.captions.v2) { P.captions.enabled = false; P.captions.v2 = true; Store.putProject(P); } // captions start off
  undoStack = []; redoStack = []; sel = null; captionsCache = null;
  $('#savedState').textContent = '';
  if (videoUrl) URL.revokeObjectURL(videoUrl);
  videoUrl = URL.createObjectURL(file);
  Player.pause();
  video.src = videoUrl; video2.src = videoUrl; showEl(video);

  video.currentTime = (firstOnTimeline() || { start: 0 }).start;
  $('#zoom').value = 1;
  P.overlays.filter(o => o.type === 'image').forEach(o => loadImg(o.src));
  requestAnimationFrame(() => { fitZoom(); renderAll(); });
  // older projects: line the transcript up with the picture, and let Claude re-pick takes
  if ((P.settings.v || 1) < 8) {
    const lead = P.audioLead === undefined ? await audioLead(file) : 0;
    if (lead) {
      for (const w of P.words) { w.start = +(w.start + lead).toFixed(3); w.end = +(w.end + lead).toFixed(3); }
      if (P.waveform && P.waveform.length) P.waveform = new Array(Math.round(lead * 50)).fill(0).concat(P.waveform);
    }
    P.audioLead = lead;
    if (P.words.length) P.ai = undefined;
  }
  // listen to the real player once and line the transcript up with what you actually hear
  if (P.sync === undefined && P.words.length) {
    const proj = P;
    toast('Syncing the sound to the picture… one moment', 30000);
    let sync = null;
    try { sync = await measureSync(videoUrl, await decodeAudio(file)); } catch (e) {}
    if (P !== proj) return;
    proj.sync = sync || [];
    if (proj.sync.length) {
      for (const w of proj.words) { const m = (w.start + w.end) / 2, d = syncOff(proj.sync, m); w.start = +(w.start + d).toFixed(3); w.end = +(w.end + d).toFixed(3); }
      try { const s16 = await to16k(await decodeAudio(file, proj.sync)); proj.waveform = peaks(s16, 50); proj.voice = voicing(s16); } catch (e) {}
      if (P !== proj) return;
      proj.ai = undefined;
      toast(`Sound was ${Math.abs(proj.sync[0][1]).toFixed(2)}s off from the picture. Fixed.`, 5000);
    } else toast(sync ? 'Sound and picture are in sync' : 'Could not check the sync on this video', 3000);
    Store.putProject(proj);
  }
  // find where your voice is (so clips start and stop on words, not on noise)
  if (P.voice === undefined && P.words.length) {
    const proj = P;
    toast('Listening for your voice so clips start on your words…', 20000);
    try { proj.voice = voicing(await to16k(await decodeAudio(file, proj.sync))); } catch (e) { proj.voice = []; }
    if (P !== proj) return;
    Store.putProject(proj);
  }
  if ((P.settings.v || 1) < 13 && P.words.length) P.ai = undefined;   // re-pick takes with the smarter rules
  // projects made with the old, looser pause settings: tighten them once
  if ((P.settings.v || 1) < Engine.DEFAULTS.v) {
    mutate(() => {
      P.settings.min_silence = Engine.DEFAULTS.min_silence; P.settings.padding = Engine.DEFAULTS.padding;
      P.settings.remove_silence = true; P.settings.v = Engine.DEFAULTS.v;
      if (P.settings.overlap_audio === undefined) P.settings.overlap_audio = true;
      P.segments = withSpeed(Engine.build(P.words, P.duration, P.settings, P.picks, P.ai, P.waveform, P.voice));
    });
    fitZoom(); renderAll();
    toast('Tightened the dead space (Undo to go back)');
  }
  // projects made before Claude judged takes: let Claude pick once, automatically
  if (P.ai === undefined && P.words.length && P.settings.best_take) {
    const proj = P;
    proj.ai = null;
    toast('Claude is proofreading the words and picking your best takes…', 8000);
    if (!proj.fixed) { if (await claudeFixWords(proj.words)) proj.fixed = true; }
    const ai = await claudeEdit(proj.words);
    if (ai) {
      proj.ai = ai;
      if (P === proj) { mutate(() => { P.segments = withSpeed(Engine.build(P.words, P.duration, P.settings, P.picks, P.ai, P.waveform, P.voice)); }); toast('Best takes updated'); }
      else Store.putProject(proj);
    }
  }
}

function fitZoom() {
  const w = $('#tlScroll').clientWidth - 50;
  basePps = Math.max(8, w / Math.max(1, keptTotal()));
  pps = basePps * parseFloat($('#zoom').value);
}

function renderAll() {
  if (!P) return;
  renderTimeline(); renderTranscript(); renderPanel(); updateTime(); draw(); updateQuick();
}

/* =========================================================
   LEFT PANEL
   ========================================================= */
function renderPanel() {
  const s = P.settings;
  $$('[data-set]').forEach(el => {
    const k = el.dataset.set;
    if (el.type === 'checkbox') el.checked = !!s[k]; else el.value = s[k];
  });
  $('#statOrig').textContent = fmt(P.duration);
  $('#statCut').textContent = fmt(keptTotal());
  const c = P.captions;
  $('#capOn').checked = c.enabled;
  $('#capState').textContent = c.enabled ? 'On' : 'Off'; $('#capWords').value = c.words; $('#capWordsV').textContent = c.words;
  $('#capSize').value = c.size; $('#capSizeV').textContent = c.size; $('#capY').value = c.y;
  $('#capYV').textContent = Math.round(c.y * 100) + '%'; $('#capUpper').checked = c.upper; $('#capColor').value = c.color;
  $$('[data-fit]').forEach(b => b.classList.toggle('on', b.dataset.fit === (P.fit || 'fill')));
  $('#frame').classList.toggle('fit', P.fit === 'fit');
  const multi = msel.length > 1 ? selTexts() : [];
  const o = multi.length ? multi[0] : (sel && sel.type === 'ov' && P.overlays.find(x => x.id === sel.id));
  $('#propsSection').classList.toggle('hidden', !o);
  $('#pTextWrap').classList.toggle('hidden', multi.length > 1);
  if (o) {
    $('#propsTitle').textContent = multi.length > 1 ? `${multi.length} TEXTS` : o.type === 'text' ? 'TEXT' : o.type === 'sticker' ? 'STICKER' : 'IMAGE';
    $('#propsText').classList.toggle('hidden', o.type !== 'text');
    $('#propsImage').classList.toggle('hidden', o.type === 'text');
    $('#pStkWrap').classList.toggle('hidden', o.type !== 'sticker');
    if (o.type === 'sticker') $('#pStkColor').value = o.color || stickerSpec(o.kind).color;
    $('#pRot').value = Math.round(o.rot || 0); $('#pRotV').textContent = Math.round(o.rot || 0) + '°';
    if (o.type === 'text') {
      if (document.activeElement !== $('#pText')) $('#pText').value = o.text;
      const targets = multi.length ? multi : [o];
      presetChips($('#pStyles'), targets.every(t => t.style === o.style) ? o.style : null, (pr) => { pushHistory(); for (const t of targets) { t.style = pr.style; t.color = pr.color; if (pr.bg) t.bg = pr.bg; t.v2style = true; } afterChange(); renderPanel(); });
      $('#pBgWrap').classList.toggle('hidden', !['box', 'soft'].includes(o.style));
      $('#pSize').value = o.size; $('#pSizeV').textContent = o.size;
      $('#pColor').value = o.color; $('#pBg').value = o.bg || '#ffffff';
    } else { $('#pW').value = o.w; $('#pWV').textContent = Math.round(o.w * 100) + '%'; }
  }
}

// AI toggles recut right away (overlapping audio only changes the export)
$$('[data-set]').forEach(el => el.addEventListener('change', () => {
  if (!P) return;
  const k = el.dataset.set;
  if (k === 'overlap_audio') {
    P.settings[k] = el.checked; renderPanel(); scheduleSave();
    if (Player.isPlaying()) Player.restart(curSrc());
    toast(el.checked ? 'Overlapping audio on' : 'Overlapping audio off'); return;
  }
  mutate(() => { P.settings[k] = el.checked; P.segments = withSpeed(Engine.build(P.words, P.duration, P.settings, P.picks, P.ai, P.waveform, P.voice)); });
  fitZoom(); renderAll();
}));
async function recut() {
  if (!P) return;
  const edited = undoStack.length > 0;
  if (edited && !(await ask('Re-run the AI cut with these settings? Your manual clip changes will be replaced (you can Undo).', 'Re-run'))) return;
  pushHistory();
  P.segments = withSpeed(Engine.build(P.words, P.duration, P.settings, P.picks, P.ai, P.waveform, P.voice)); sel = null;
  fitZoom();
  afterChange();
  toast(`Cut ${fmt(P.duration)} → ${fmt(keptTotal())}`);
}
$('#recutBtn').onclick = recut;
$('#reportBtn').onclick = async () => {
  if (!P) return;
  const report = { app: 'BestTake', version: Engine.DEFAULTS.v, sync: P.sync, audioLead: P.audioLead, voice: P.voice, name: P.name, duration: P.duration, settings: P.settings,
    words: P.words, segments: P.segments, ai: P.ai, picks: P.picks, waveform: P.waveform, now: curSrc() };
  const dl = await capability('downloads');
  const data = JSON.stringify(report);
  if (dl) {
    try { await dl.save({ filename: 'besttake-report.json', data }); toast('Saved. Attach besttake-report.json in the chat with Claude.'); }
    catch (e) { if (e && e.code !== 'declined') toast('Could not save the report'); }
  } else { const a = document.createElement('a'); a.href = URL.createObjectURL(new Blob([data])); a.download = 'besttake-report.json'; a.click(); }
};
if ($('#askClaudeBtn')) $('#askClaudeBtn').onclick = async () => {
  if (!P) return;
  const b = $('#askClaudeBtn'); b.disabled = true; b.textContent = 'Claude is reading your takes…';
  const ai = await claudeEdit(P.words, true);
  b.disabled = false; b.textContent = 'Have Claude re-pick takes';
  if (!ai) { toast("Couldn't reach Claude right now"); return; }
  mutate(() => { P.ai = ai; P.segments = withSpeed(Engine.build(P.words, P.duration, P.settings, P.picks, P.ai, P.waveform, P.voice)); });
  toast(`Cut ${fmt(P.duration)} → ${fmt(keptTotal())}`);
};

// captions
const capSet = (k, v) => { if (!P) return; P.captions[k] = v; captionsCache = null; renderPanel(); renderTimeline(); draw(); scheduleSave(); };
$('#capOn').onchange = e => { pushHistory(); capSet('enabled', e.target.checked); };
$('#capWords').oninput = e => capSet('words', parseInt(e.target.value));
$('#capSize').oninput = e => capSet('size', parseInt(e.target.value));
$('#capY').oninput = e => capSet('y', parseFloat(e.target.value));
$('#capUpper').onchange = e => capSet('upper', e.target.checked);
$('#capColor').oninput = e => capSet('color', e.target.value);
$$('[data-fit]').forEach(b => b.onclick = () => mutate(() => { P.fit = b.dataset.fit; }));

// overlay props
const selOv = () => sel && sel.type === 'ov' && P.overlays.find(x => x.id === sel.id);
// the texts the side panel edits: one selected text, or every text in a drag-selection
function selTexts() {
  if (msel.length > 1) return msel.filter(m => m.type === 'ov').map(m => P.overlays.find(x => x.id === m.id)).filter(o => o && o.type === 'text');
  const o = selOv(); return o ? [o] : [];
}
const ovSet = (k, v) => { const list = msel.length > 1 ? selTexts() : [selOv()].filter(Boolean); if (!list.length) return; for (const o of list) o[k] = v; renderPanel(); renderTimeline(); draw(); scheduleSave(); };
$('#pText').addEventListener('focus', () => pushHistory());
$('#pText').oninput = e => ovSet('text', e.target.value);
$('#pSize').oninput = e => ovSet('size', parseInt(e.target.value));
$('#pColor').oninput = e => ovSet('color', e.target.value);
$('#pBg').oninput = e => ovSet('bg', e.target.value);
$('#pW').oninput = e => ovSet('w', parseFloat(e.target.value));
$('#pRot').oninput = e => { let v = parseInt(e.target.value); if (!e.altKey) for (const s of [-180, -90, 0, 90, 180]) if (Math.abs(v - s) <= 3) v = s; ovSet('rot', v); };
$('#pRot0').onclick = () => { pushHistory(); ovSet('rot', 0); };
$('#pStkColor').oninput = e => ovSet('color', e.target.value);
[$('#pSize'), $('#pColor'), $('#pBg'), $('#pW'), $('#pRot'), $('#pStkColor'), $('#capSize'), $('#capY'), $('#capWords'), $('#capColor')].forEach(el => el.addEventListener('pointerdown', () => pushHistory()));
$('#pDelete').onclick = () => deleteSelected();

/* =========================================================
   TRANSCRIPT
   ========================================================= */
function reasonLabel(s) {
  if (s.keep) return s.reason && s.reason !== 'keep' ? 'Restored' : 'Keep';
  return { retake: 'Retake', filler: 'Filler', silence: 'Dead air', manual: 'Cut by you' }[s.reason] || 'Cut';
}
function takeLabel(s) {
  if (!P.settings.best_take || !P.words.length) return null;
  if (P.ai && P.ai.sig === Engine.sigOf(P.words)) {
    if (s.keep || s.reason !== 'retake') return null;
    const idx = P.words.map((w, i) => i).filter(i => { const m = (P.words[i].start + P.words[i].end) / 2; return m >= s.start && m < s.end; });
    const c = P.ai.cuts.find(([a, b]) => idx.some(i => i >= a && i <= b));
    return { tag: 'RETAKE', reason: c && c[2] ? 'Claude: ' + c[2] : 'Claude: repeated take' };
  }
  const info = Engine.analyze(P.words, P.picks);
  const mid = (s.start + s.end) / 2;
  for (const g of info.groups) for (let ti = 0; ti < g.takes.length; ti++) {
    const t = g.takes[ti];
    if (mid >= t.start - 0.05 && mid <= t.end + 0.05) {
      const n = g.takes.length;
      if (g.best === -1) return null;
      if (ti === g.best) return { tag: `BEST TAKE · ${ti + 1} OF ${n}`, reason: (g.by === 'claude' ? 'Claude: ' : 'Auto: ') + (g.reason || 'cleanest delivery') };
      return { tag: `RETAKE · ${ti + 1} OF ${n}`, reason: null };
    }
  }
  return null;
}
function renderTranscript() {
  const box = $('#transcript');
  box.innerHTML = '';
  P.segments.forEach((s) => {
    const words = P.words.map((w, i) => ({ ...w, i })).filter(w => { const m = (w.start + w.end) / 2; return m >= s.start && m < s.end; });
    if (!words.length && s.keep && s.end - s.start < 0.3) return;
    const row = document.createElement('div');
    row.className = 'tline' + (s.keep ? '' : ' cut') + (sel && sel.type === 'seg' && sel.id === s.id ? ' sel' : '');
    if (s.id === lastNow) row.classList.add('now');
    row.dataset.seg = s.id;
    const body = document.createElement('div'); body.className = 'tbody';
    const tag = document.createElement('span'); tag.className = 'ttag';
    const tl = takeLabel(s);
    tag.textContent = tl && ((s.keep && tl.tag.startsWith('BEST')) || (!s.keep && s.reason === 'retake'))
      ? `${tl.tag} · ${fmt(s.start, true)}` : `${reasonLabel(s).toUpperCase()} · ${fmt(s.start, true)}`;
    let why = null;
    if (tl && tl.reason) { why = document.createElement('span'); why.className = 'twhy'; why.textContent = tl.reason; }
    const txt = document.createElement('div'); txt.className = 'ttext';
    if (!words.length) txt.textContent = `[${(s.end - s.start).toFixed(1)}s ${s.keep ? 'no speech' : 'silence'}]`;
    words.forEach((w) => {
      const sp = document.createElement('span');
      sp.className = 'w' + (w.auto ? ' auto' : ''); sp.textContent = (w.auto ? '[um]' : w.w);
      sp.title = 'Double-click to fix this word';
      sp.ondblclick = (e) => {
        e.stopPropagation();
        if (w.auto) return;
        sp.contentEditable = 'true'; sp.focus();
        const r = document.createRange(); r.selectNodeContents(sp); const s = getSelection(); s.removeAllRanges(); s.addRange(r);
        const finish = (save) => {
          sp.contentEditable = 'false'; sp.onkeydown = sp.onblur = null;
          const v = sp.textContent.trim();
          if (save && v && v !== w.w) mutate(() => { P.words[w.i].w = v; Engine.fillText(P.segments, P.words); });
          else sp.textContent = w.w;
        };
        sp.onkeydown = (ev) => { ev.stopPropagation(); if (ev.key === 'Enter') { ev.preventDefault(); finish(true); } if (ev.key === 'Escape') finish(false); };
        sp.onblur = () => finish(true);
      };
      sp.onclick = (e) => { if (sp.isContentEditable) e.stopPropagation(); };
      txt.append(sp, ' ');
    });
    body.append(tag, ...(why ? [why] : []), txt);
    const b = document.createElement('button');
    b.className = 'tbtn'; b.textContent = s.keep ? 'Cut' : 'Restore';
    b.onclick = (e) => { e.stopPropagation(); toggleSeg(s.id); };
    row.append(body, b);
    row.onclick = () => { sel = { type: 'seg', id: s.id }; seek(s.start + 0.001); renderAll(); };
    box.appendChild(row);
  });
}

/* =========================================================
   TIMELINE
   ========================================================= */
function ovLanes(list) {
  const lanes = [];
  const sorted = [...list].sort((a, b) => a.start - b.start);
  const laneOf = {};
  for (const o of sorted) {
    let li = lanes.findIndex(end => end <= o.start + 0.001);
    if (li < 0) { lanes.push(o.end); li = lanes.length - 1; } else lanes[li] = o.end;
    laneOf[o.id] = li;
  }
  return { count: Math.max(1, lanes.length), laneOf };
}

function renderTimeline() {
  const inner = $('#tlInner');
  const scrollLeft = $('#tlScroll').scrollLeft;
  inner.innerHTML = '';
  const outDur = Math.max(0.1, keptTotal());
  const width = outDur * pps;
  inner.style.width = (width + 40) + 'px';
  const texts = P.overlays.filter(o => o.type === 'text'), pics = P.overlays.filter(o => o.type !== 'text');
  const tL = ovLanes(texts), iL = ovLanes(pics);
  const X = (t) => outTime(t) * pps; // source time -> x on the (cuts removed) timeline

  // labels
  const labels = $('#tlLabels');
  labels.innerHTML = '';
  const addLabel = (txt, h) => { const d = document.createElement('div'); d.textContent = txt; d.style.height = h; labels.appendChild(d); };
  // a row only shows once something is on it
  const showT = texts.length > 0, showI = pics.length > 0, showC = !!P.captions.enabled, showS = (P.sounds || []).length > 0;
  if (showT) for (let i = 0; i < tL.count; i++) addLabel(i === 0 ? 'Text' : '', 'var(--lane-ov)');
  if (showI) for (let i = 0; i < iL.count; i++) addLabel(i === 0 ? 'Overlays' : '', 'var(--lane-ov)');
  if (showC) addLabel('Captions', 'var(--lane-cap)');
  if (showS) addLabel('Sounds', 'var(--lane-snd)');
  addLabel('Video', 'var(--lane-vid)');
  {
    const vlab = labels.lastChild, allMuted = !!P.videoMuted;
    const mb = document.createElement('button'); mb.className = 'mutebtn' + (allMuted ? ' on' : '');
    mb.title = allMuted ? 'Video sound is off. Click to turn it back on' : 'Mute the whole video (all clips)';
    mb.setAttribute('aria-label', allMuted ? 'Unmute video' : 'Mute video'); mb.setAttribute('aria-pressed', allMuted);
    mb.innerHTML = muteIcon(allMuted);
    mb.onclick = () => { pushHistory(); P.videoMuted = !P.videoMuted; afterChange(); Player.remix(); toast(P.videoMuted ? 'Video sound off (your added sounds still play)' : 'Video sound on'); };
    vlab.appendChild(mb);
  }

  // ruler (time of the finished video)
  const ruler = document.createElement('div'); ruler.className = 'ruler'; ruler.style.width = width + 'px';
  const step = [0.5, 1, 2, 5, 10, 15, 30, 60].find(s => s * pps >= 70) || 120;
  for (let t = 0; t <= outDur; t += step) {
    const tk = document.createElement('div'); tk.className = 'tick'; tk.style.left = (t * pps) + 'px';
    tk.textContent = step < 1 ? fmt(t, true) : fmt(t); ruler.appendChild(tk);
  }
  ruler.addEventListener('pointerdown', scrubStart);
  inner.appendChild(ruler);

  // text lanes, then picture overlay lanes
  const mkLanes = (n, cls) => { const out = []; for (let i = 0; i < n; i++) { const l = document.createElement('div'); l.className = 'lane ov ' + cls; l.style.width = width + 'px'; l.addEventListener('pointerdown', laneSeek); inner.appendChild(l); out.push(l); } return out; };
  const txtLaneEls = showT ? mkLanes(tL.count, 'txt') : [], picLaneEls = showI ? mkLanes(iL.count, 'pic') : [];
  for (const o of P.overlays) {
    const el = document.createElement('div');
    el.className = `ovi ${o.type}` + (sel && sel.type === 'ov' && sel.id === o.id ? ' sel' : '') + (inMsel('ov', o.id) ? ' msel' : '');
    el.dataset.kind = 'ov'; el.dataset.id = o.id;
    el.style.left = X(o.start) + 'px'; el.style.width = Math.max(6, X(o.end) - X(o.start)) + 'px';
    el.textContent = o.type === 'text' ? o.text.split('\n')[0] : o.type === 'sticker' ? stickerSpec(o.kind).name : 'Image';
    const hl = document.createElement('div'); hl.className = 'h l'; hl.title = 'Drag to change when it starts · double-click to snap to the clip’s start';
    const hr = document.createElement('div'); hr.className = 'h r'; hr.title = 'Drag to change when it ends · double-click to snap to the clip’s end';
    el.append(hl, hr);
    el.addEventListener('pointerdown', (e) => ovDrag(e, o, e.target === hl ? 'l' : e.target === hr ? 'r' : 'm'));
    (o.type === 'text' ? txtLaneEls[tL.laneOf[o.id]] : picLaneEls[iL.laneOf[o.id]]).appendChild(el);
  }

  // captions lane
  if (showC) {
  const cl = document.createElement('div'); cl.className = 'lane cap'; cl.style.width = width + 'px';
  cl.addEventListener('pointerdown', laneSeek);
  if (P.captions.enabled) for (const c of buildCaptions()) {
    const el = document.createElement('div'); el.className = 'capc';
    el.style.left = X(c.start) + 'px'; el.style.width = Math.max(3, X(c.end) - X(c.start) - 1) + 'px';
    el.textContent = c.text; cl.appendChild(el);
  }
  inner.appendChild(cl);
  }

  // sounds lane
  if (showS) SFX.lane(inner, width, X);
  SFX.renderInspector();

  // video lane: only what's kept, back to back. Drag a clip's edges to bring back or trim footage.
  const vl = document.createElement('div'); vl.className = 'lane vid'; vl.style.width = width + 'px';
  P.segments.forEach((s, i) => {
    if (!s.keep) return;
    const el = document.createElement('div');
    el.className = 'seg keep' + (sel && sel.type === 'seg' && sel.id === s.id ? ' sel' : '') + (inMsel('seg', s.id) ? ' msel' : '');
    el.dataset.id = s.id; el.dataset.kind = 'seg';
    el.style.left = (X(s.start) + 1) + 'px'; el.style.width = Math.max(4, (s.end - s.start) / spd(s) * pps - 2) + 'px';
    el.title = `${fmt(s.start, true)}–${fmt(s.end, true)} in your original${s.text ? '\n' + s.text : ''}\nDrag an edge to bring back or trim. Double-click to cut.`;
    const tx = document.createElement('span'); tx.className = 'stxt'; tx.textContent = s.text || '';
    // the clip's own sound, drawn inside it (sound and picture move together)
    const cw = Math.max(1, Math.min(4000, Math.round((s.end - s.start) / spd(s) * pps))), ch = 44;
    const wcv = document.createElement('canvas'); wcv.className = 'cwave'; wcv.width = cw; wcv.height = ch;
    const wcx = wcv.getContext('2d'), wf = P.waveform || [], dtw = (s.end - s.start) / cw;
    wcx.fillStyle = 'rgba(76,141,255,.95)';
    for (let x = 0; x < cw; x++) {
      const t0 = s.start + x * dtw; let pk = 0;
      for (let k = Math.floor(t0 * 50); k <= Math.floor((t0 + dtw) * 50) && k < wf.length; k++) pk = Math.max(pk, wf[k]);
      const hh = Math.max(1, pk * ch); wcx.fillRect(x, ch - hh, 1, hh);
    }
    const hl = document.createElement('div'); hl.className = 'eh l';
    const hr = document.createElement('div'); hr.className = 'eh r';
    const mu = document.createElement('button'); mu.className = 'clipmute' + (s.muted ? ' on' : '');
    mu.title = s.muted ? 'This clip is muted. Click to unmute' : 'Mute this clip'; mu.setAttribute('aria-label', s.muted ? 'Unmute clip' : 'Mute clip');
    mu.innerHTML = muteIcon(s.muted);
    mu.addEventListener('pointerdown', (e) => e.stopPropagation());
    mu.onclick = (e) => { e.stopPropagation(); pushHistory(); s.muted = !s.muted; afterChange(); Player.remix(); };
    if (s.muted || P.videoMuted) el.classList.add('muted');
    el.append(wcv, hl, tx, hr, mu);
    if (spd(s) !== 1) { const sb = document.createElement('span'); sb.className = 'spdtag'; sb.textContent = spd(s) + 'x'; el.appendChild(sb); }
    { // how long this clip plays in the post (after speed)
      const d = (s.end - s.start) / spd(s), wpx = (s.end - s.start) / spd(s) * pps;
      if (wpx >= 46) { const db = document.createElement('span'); db.className = 'durtag'; db.textContent = d < 60 ? d.toFixed(1) + 's' : `${Math.floor(d / 60)}:${String(Math.round(d % 60)).padStart(2, '0')}`; el.appendChild(db); }
    }
    const fxs = effectsOn(s);
    if (fxs.length) { const tg = document.createElement('span'); tg.className = 'fxtag'; tg.textContent = [...new Set(fxs.map(e => FX_NAME[e.type]))].join(' + '); el.appendChild(tg); }
    hl.addEventListener('pointerdown', (e) => edgeDrag(e, i, 'l'));
    hr.addEventListener('pointerdown', (e) => edgeDrag(e, i, 'r'));
    el.addEventListener('pointerdown', (e) => {
      if (e.target === hl || e.target === hr) return;
      endHover();
      if (!inMsel('seg', s.id)) msel = [];
      sel = { type: 'seg', id: s.id };
      const r = vl.getBoundingClientRect();
      seek(clamp(srcTime((e.clientX - r.left) / pps), s.start, s.end - 0.01));
      renderTranscript(); markSelected();
      clipDrag(e, s, el, vl);
    });
    el.addEventListener('dblclick', (e) => { if (e.target !== hl && e.target !== hr) toggleSeg(s.id); });
    vl.appendChild(el);
  });
  vl.addEventListener('pointerdown', laneSeek);
  inner.appendChild(vl);

  const ph = document.createElement('div'); ph.id = 'playhead'; inner.appendChild(ph);
  $('#tlScroll').scrollLeft = scrollLeft;
  updatePlayhead();
}
/* Drag a clip left or right to move it. A short click still just selects it. */
function clipDrag(e, s, el, vl) {
  const x0 = e.clientX; let dragging = false, marker = null, idx = -1;
  const others = orderedKept().filter(x => x !== s);
  const move = (ev) => {
    const dx = ev.clientX - x0;
    if (!dragging && Math.abs(dx) < 6) return;
    if (!dragging) {
      dragging = true; Player.pause();
      el.classList.add('dragging');
      marker = document.createElement('div'); marker.className = 'dropmark'; vl.appendChild(marker);
    }
    el.style.transform = `translateX(${dx}px)`;
    const r = vl.getBoundingClientRect(), o = (ev.clientX - r.left) / pps;
    // drop slot = before the first other clip whose middle is to the right of the pointer
    let acc = 0; idx = others.length;
    for (let k = 0; k < others.length; k++) {
      const len = (others[k].end - others[k].start) / spd(others[k]);
      if (o < acc + len / 2) { idx = k; break; }
      acc += len;
    }
    let mx = 0; for (let k = 0; k < idx; k++) mx += (others[k].end - others[k].start) / spd(others[k]);
    marker.style.left = (mx * pps - 1) + 'px';
  };
  const up = () => {
    window.removeEventListener('pointermove', move); window.removeEventListener('pointerup', up);
    if (!dragging) return;
    if (marker) marker.remove();
    el.classList.remove('dragging'); el.style.transform = '';
    const before = orderedKept(), was = before.indexOf(s);
    if (idx === was) { renderTimeline(); return; }
    const prev = others[idx - 1], next = others[idx];
    const ord = prev && next ? (okey(prev) + okey(next)) / 2 : prev ? okey(prev) + 1 : next ? okey(next) - 1 : okey(s);
    mutate(() => { s.ord = ord; });
    seek(s.start + 0.01);
    toast('Clip moved');
  };
  window.addEventListener('pointermove', move); window.addEventListener('pointerup', up);
}

/* Hover preview: point at the timeline and the player shows that moment; move away and it
   goes back to where the playhead is. Turn it off with the eye button in the timeline bar. */
let hoverBase = null, hoverRaf = 0, hoverOn = true;
try { hoverOn = localStorage.getItem('bt-hover') !== 'off'; } catch (e) {}
function endHover() {
  if (hoverBase == null) return;
  const t = hoverBase; hoverBase = null;
  const hh = $('#hoverhead'); if (hh) hh.style.display = 'none';
  if (!Player.isPlaying()) { video.currentTime = t; applyView(); draw(); }
}
function hoverMove(e) {
  if (!P || !hoverOn || Player.isPlaying() || e.buttons) { if (hoverBase != null && (Player.isPlaying() || !hoverOn)) endHover(); return; }
  const inner = $('#tlInner'), r = inner.getBoundingClientRect();
  const o = clamp((e.clientX - r.left) / pps, 0, keptTotal());
  if (hoverBase == null) hoverBase = video.currentTime;
  let hh = $('#hoverhead');
  if (!hh) { hh = document.createElement('div'); hh.id = 'hoverhead'; }
  if (hh.parentNode !== inner) inner.appendChild(hh);
  hh.style.display = 'block'; hh.style.left = (o * pps) + 'px';
  cancelAnimationFrame(hoverRaf);
  hoverRaf = requestAnimationFrame(() => { if (hoverBase != null) { video.currentTime = srcTime(o); applyView(); } });
}
function setHover(on) {
  hoverOn = on; try { localStorage.setItem('bt-hover', on ? 'on' : 'off'); } catch (e) {}
  $('#hoverBtn').classList.toggle('on', on); $('#hoverBtn').title = (on ? 'Hover preview: on' : 'Hover preview: off') + ' (O)';
  if (!on) endHover();
}
$('#tlScroll').addEventListener('pointermove', hoverMove);
$('#tlScroll').addEventListener('pointerleave', endHover);
$('#tlScroll').addEventListener('pointerdown', () => { if (hoverBase != null) { const hh = $('#hoverhead'); if (hh) hh.style.display = 'none'; hoverBase = null; } }, true);
$('#hoverBtn').onclick = () => setHover(!hoverOn);
setHover(hoverOn);

function markSelected() {
  $$('.lane.vid .seg').forEach((el) => el.classList.toggle('sel', !!(sel && sel.type === 'seg' && +el.dataset.id === sel.id)));
  updateQuick();
  draw();
}
// finished-video time -> original source time
/* Is overlay o on screen at recording time t? Overlays are stored in recording time; once clips are moved
   around (dragged into a new order, duplicated), recording order ≠ timeline order, so go by where things sit
   on the TIMELINE, the same place the timeline draws them. */
function ovOn(o, t) {
  if (!hasOrder()) return t >= o.start && t < o.end;
  const T = outTime(t), a = outTime(o.start), b = outTime(o.end);
  if (!(b > a)) return t >= o.start && t < o.end;
  return T >= a - 1e-4 && T < b;
}
function srcTime(o) {
  let acc = 0, last = null;
  for (const s of orderedKept()) {
    const len = (s.end - s.start) / spd(s);
    if (o < acc + len) return s.start + Math.max(0, o - acc) * spd(s);
    acc += len; last = s;
  }
  return last ? last.end - 0.01 : 0;
}

// --- seeking / scrubbing
/* ---------- multi-select on the timeline: drag a box over empty space, or Shift-click ---------- */
let msel = [];
const inMsel = (type, id) => msel.some(m => m.type === type && m.id === id);
function groupOf(primary) {
  // everything else selected moves along with the item you drag (text, pictures, sounds)
  if (msel.length < 2) return null;
  const items = [];
  for (const m of msel) {
    if (m.type === 'ov') { const o = P.overlays.find(x => x.id === m.id); if (o && o !== primary) items.push({ o, a: outTime(o.start), len: outTime(o.end) - outTime(o.start) }); }
    if (m.type === 'snd') { const x = (P.sounds || []).find(y => y.id === m.id); if (x && x !== primary) items.push({ x, a: outTime(x.at) }); }
  }
  if (!items.length) return null;
  const outDur = keptTotal();
  return (d) => {
    for (const it of items) {
      if (it.o) { const a = clamp(it.a + d, 0, Math.max(0, outDur - it.len)); it.o.start = srcTime(a); it.o.end = srcTime(a + it.len); }
      else { it.x.at = +srcTime(clamp(it.a + d, 0, Math.max(0, outDur - 0.05))).toFixed(3); }
    }
  };
}
function paintMsel() { $$('#tlInner [data-kind]').forEach(el => el.classList.toggle('msel', inMsel(el.dataset.kind, el.dataset.kind === 'seg' ? +el.dataset.id : el.dataset.id))); }
(() => {
  const inner = $('#tlInner'); if (!inner) return;
  inner.addEventListener('pointerdown', (e) => {
    if (!P || e.button !== 0) return;
    // phone-size screens: no drag-select box and no Shift-select at all, a tap just moves the playhead
    if (e.pointerType === 'touch' || window.matchMedia('(max-width:760px)').matches) { if (msel.length) { msel = []; paintMsel(); } return; }
    const item = e.target.closest('[data-kind]');
    if (item && e.shiftKey) {   // Shift-click adds or removes one item
      e.preventDefault(); e.stopPropagation();
      const type = item.dataset.kind, id = type === 'seg' ? +item.dataset.id : item.dataset.id;
      if (!msel.length && sel && ['ov', 'snd', 'seg'].includes(sel.type)) msel.push({ type: sel.type, id: sel.id });
      if (inMsel(type, id)) msel = msel.filter(m => !(m.type === type && m.id === id)); else msel.push({ type, id });
      sel = msel.length === 1 ? { ...msel[0] } : null;
      paintMsel(); renderPanel(); draw();
      return;
    }
    if (item || e.target.closest('.ruler, .clipmute, .cutmark, #playhead, .h, .eh')) return;
    // empty space: start a selection box (a plain click still moves the playhead)
    e.preventDefault(); e.stopPropagation();
    const ir = inner.getBoundingClientRect(), x0 = e.clientX - ir.left, y0 = e.clientY - ir.top;
    let box = null;
    const move = (ev) => {
      const x1 = ev.clientX - ir.left, y1 = ev.clientY - ir.top;
      if (!box && Math.hypot(x1 - x0, y1 - y0) < 5) return;
      if (!box) { box = document.createElement('div'); box.className = 'selbox'; inner.appendChild(box); }
      const L = Math.min(x0, x1), T = Math.min(y0, y1), Wd = Math.abs(x1 - x0), Ht = Math.abs(y1 - y0);
      Object.assign(box.style, { left: L + 'px', top: T + 'px', width: Wd + 'px', height: Ht + 'px' });
      const br = box.getBoundingClientRect();
      msel = [];
      $$('#tlInner [data-kind]').forEach(el => {
        const r = el.getBoundingClientRect();
        if (r.right > br.left && r.left < br.right && r.bottom > br.top && r.top < br.bottom) msel.push({ type: el.dataset.kind, id: el.dataset.kind === 'seg' ? +el.dataset.id : el.dataset.id });
      });
      paintMsel();
    };
    const up = (ev) => {
      window.removeEventListener('pointermove', move); window.removeEventListener('pointerup', up);
      if (!box) { msel = []; seek(srcTime(Math.max(0, (ev.clientX - ir.left) / pps))); if (sel) sel = null; renderAll(); return; }
      box.remove();
      sel = msel.length === 1 ? { ...msel[0] } : null;
      renderAll();
      if (msel.length > 1) toast(`${msel.length} selected · drag one to move them together, Delete to remove`, 3000);
    };
    window.addEventListener('pointermove', move); window.addEventListener('pointerup', up);
  }, true);
  document.addEventListener('keydown', (e) => { if (e.key === 'Escape' && msel.length) { msel = []; paintMsel(); } });
  // drop a sound from the Sounds panel, or MP3s from Finder, anywhere on the timeline
  const sc = $('#tlScroll');
  sc.addEventListener('dragover', (e) => { if ([...e.dataTransfer.types].some(t => t === 'Files' || t === 'text/bt-sound')) { e.preventDefault(); sc.classList.add('dropping'); } });
  sc.addEventListener('dragleave', () => sc.classList.remove('dropping'));
  sc.addEventListener('drop', async (e) => {
    sc.classList.remove('dropping');
    if (!P) return;
    const at = srcTime(clamp((e.clientX - inner.getBoundingClientRect().left) / pps, 0, keptTotal()));
    const sid = e.dataTransfer.getData('text/bt-sound');
    if (sid) { e.preventDefault(); SFX.add(sid, at); return; }
    const files = [...e.dataTransfer.files].filter(f => /^audio\//.test(f.type) || /\.(mp3|m4a|wav|aac)$/i.test(f.name));
    if (files.length) { e.preventDefault(); const ids = await SFX.importFiles(files); for (const id of ids || []) await SFX.add(id, at); }
  });
})();
function laneSeek(e) {
  if (e.target !== e.currentTarget) return;
  const r = e.currentTarget.getBoundingClientRect();
  seek(srcTime((e.clientX - r.left) / pps));
  if (sel) { sel = null; renderAll(); }
}
function scrubStart(e) {
  const r = e.currentTarget.getBoundingClientRect();
  const move = (ev) => seek(srcTime(Math.max(0, (ev.clientX - r.left) / pps)));
  move(e);
  const up = () => { window.removeEventListener('pointermove', move); window.removeEventListener('pointerup', up); };
  window.addEventListener('pointermove', move); window.addEventListener('pointerup', up);
}
function seek(t) {
  t = clamp(t, 0, Math.max(0, P.duration - 0.01));
  if (Player.isPlaying()) Player.restart(t); else video.currentTime = t;
  updatePlayhead(); updateTime(); draw();
}

// --- trimming: drag a kept clip's edge to bring back (or trim) footage from the original
function snapTime(t) {
  const tol = 7 / pps;
  let best = t, bd = tol;
  for (const w of P.words) for (const v of [w.start - 0.05, w.end + 0.05]) {
    const d = Math.abs(v - t); if (d < bd) { bd = d; best = v; }
  }
  return best;
}
function edgeDrag(e, i, side) {
  e.preventDefault(); e.stopPropagation();
  pushHistory();
  const s = P.segments[i];
  const nb = side === 'r' ? P.segments[i + 1] : P.segments[i - 1];
  Player.pause();
  const x0 = e.clientX, v0 = side === 'r' ? s.end : s.start;
  let lo, hi;
  if (side === 'r') { lo = s.start + 0.05; hi = nb ? (nb.keep ? nb.end - 0.05 : nb.end) : s.end; }
  else { hi = s.end - 0.05; lo = nb ? (nb.keep ? nb.start + 0.05 : nb.start) : s.start; }
  video.pause();
  sel = { type: 'seg', id: s.id };
  const move = (ev) => {
    let t = v0 + (ev.clientX - x0) / pps * spd(s);
    if (!ev.altKey) t = snapTime(t);
    t = Math.round(clamp(t, lo, hi) * 1000) / 1000;
    if (side === 'r') { s.end = t; if (nb) nb.start = t; } else { s.start = t; if (nb) nb.end = t; }
    video.currentTime = side === 'r' ? Math.max(s.start, t - 0.04) : t;
    renderTimeline(); updateTime();
    $('#statCut').textContent = fmt(keptTotal());
  };
  const up = () => {
    window.removeEventListener('pointermove', move); window.removeEventListener('pointerup', up);
    // drop cut pieces that were dragged down to nothing
    P.segments = P.segments.filter(x => x.end - x.start >= 0.02);
    for (let k = 1; k < P.segments.length; k++) P.segments[k].start = P.segments[k - 1].end;
    import_text();
    afterChange();
  };
  window.addEventListener('pointermove', move); window.addEventListener('pointerup', up);
}
function import_text() {
  Engine.fillText(P.segments, P.words);
}

// --- overlay timing drag (in finished-video time)
/* Snapping on the timeline (finished-video time): text, images and sounds click onto clip edges,
   the playhead, the start/end and each other's edges. Hold Option to drag freely. */
function snapTargets(skip) {
  const t = [0, keptTotal()];
  let acc = 0;
  for (const s of orderedKept()) { acc += (s.end - s.start) / spd(s); t.push(acc); }
  t.push(outTime(curSrc()));
  for (const o of P.overlays || []) if (o !== skip) t.push(outTime(o.start), outTime(o.end));
  for (const x of P.sounds || []) if (x !== skip) { const a = outTime(x.at); t.push(a, a + x.dur); }
  return t;
}
function snapOut(vals, skip, free) {
  // vals: candidate times (e.g. [start, end]); returns the shift that snaps the closest one, or 0
  if (free) { showSnap(null); return 0; }
  const tol = 8 / pps, ts = snapTargets(skip);
  let best = null;
  for (const v of vals) for (const t of ts) { const d = t - v; if (Math.abs(d) <= tol && (!best || Math.abs(d) < Math.abs(best.d))) best = { d, t }; }
  showSnap(best ? best.t : null);
  return best ? best.d : 0;
}
function showSnap(t) {
  const inner = $('#tlInner'); if (!inner) return;
  let ln = $('#snapline');
  if (!ln) { ln = document.createElement('div'); ln.id = 'snapline'; }
  if (ln.parentNode !== inner) inner.appendChild(ln);
  ln.style.display = t == null ? 'none' : 'block';
  if (t != null) ln.style.left = (t * pps) + 'px';
}
// double-click an end of a text/sticker/picture on the timeline: snap that end to the edge of the clip it sits on
// (already there? it goes on to the next clip's edge)
let ovEdgeClick = { k: '', t: 0 };
function ovSnapEdge(o, mode) {
  // clips in TIMELINE order (where you moved them), with their start/end in finished-video time
  const ks = orderedKept();
  if (!ks.length) return false;
  const edges = []; let acc = 0;
  for (const g of ks) { const len = (g.end - g.start) / spd(g); edges.push([acc, acc + len]); acc += len; }
  const a = outTime(o.start), b = outTime(o.end);
  if (mode === 'r') {
    let i = edges.findIndex(([s0, e0]) => b - 0.01 >= s0 && b - 0.01 < e0); if (i < 0) i = edges.findIndex(([s0]) => s0 >= b - 0.01);
    if (i < 0) return false;
    if (Math.abs(edges[i][1] - b) < 0.02 && i + 1 < edges.length) i++;
    const nb = Math.max(edges[i][1], a + 0.2);
    o.end = +srcTime(Math.min(acc, nb) - 0.001).toFixed(4);
  } else {
    let i = -1; edges.forEach(([s0, e0], k) => { if (a + 0.01 >= s0 && a + 0.01 < e0) i = k; });
    if (i < 0) { for (let k = edges.length - 1; k >= 0; k--) if (edges[k][1] <= a + 0.01) { i = k; break; } }
    if (i < 0) return false;
    if (Math.abs(edges[i][0] - a) < 0.02 && i > 0) i--;
    const na = Math.min(edges[i][0], b - 0.2);
    o.start = +srcTime(Math.max(0, na)).toFixed(4);
  }
  return true;
}
function ovDrag(e, o, mode) {
  e.preventDefault(); e.stopPropagation();
  if (mode !== 'm') {
    const k = o.id + mode, now = performance.now();
    if (ovEdgeClick.k === k && now - ovEdgeClick.t < 400) {
      ovEdgeClick = { k: '', t: 0 };
      sel = { type: 'ov', id: o.id };
      mutate(() => ovSnapEdge(o, mode));
      renderAll(); toast(mode === 'r' ? 'Snapped the end to the clip edge' : 'Snapped the start to the clip edge');
      return;
    }
    ovEdgeClick = { k, t: now };
  }
  if (!inMsel('ov', o.id)) msel = [];
  sel = { type: 'ov', id: o.id };
  pushHistory();
  const x0 = e.clientX, a0 = outTime(o.start), b0 = outTime(o.end), outDur = keptTotal();
  const grp = mode === 'm' ? groupOf(o) : null;
  let moved = false;
  const move = (ev) => {
    const dt = (ev.clientX - x0) / pps;
    if (Math.abs(ev.clientX - x0) > 2) moved = true;
    if (mode === 'm') { const len = b0 - a0; let a = a0 + dt; a += snapOut([a, a + len], o, ev.altKey); a = clamp(a, 0, Math.max(0, outDur - len)); o.start = srcTime(a); o.end = srcTime(a + len); if (grp) grp(a - a0); }
    if (mode === 'l') { let a = a0 + dt; a += snapOut([a], o, ev.altKey); o.start = srcTime(clamp(a, 0, b0 - 0.2)); }
    if (mode === 'r') { let b = b0 + dt; b += snapOut([b], o, ev.altKey); o.end = srcTime(clamp(b, a0 + 0.2, outDur)); }
    if (o.end <= o.start) o.end = o.start + 0.2;
    renderTimeline(); draw();
  };
  const up = () => {
    window.removeEventListener('pointermove', move); window.removeEventListener('pointerup', up);
    showSnap(null);
    if (!moved) { undoStack.pop(); if (video.currentTime < o.start || video.currentTime >= o.end) seek(o.start + 0.01); }
    renderAll(); scheduleSave();
  };
  window.addEventListener('pointermove', move); window.addEventListener('pointerup', up);
  renderPanel(); draw();
}

/* =========================================================
   CLIP OPS
   ========================================================= */
function toggleSeg(id) {
  const s = P.segments.find(x => x.id === id);
  if (!s) return;
  mutate(() => {
    s.keep = !s.keep;
    if (!s.keep && s.reason === 'keep') s.reason = 'manual';
    if (s.keep && s.reason === 'manual') s.reason = 'keep';
  });
  sel = { type: 'seg', id };
  renderAll();
}
function splitAtPlayhead() {
  const t = video.currentTime;
  const s = P.segments.find(x => t > x.start + 0.05 && t < x.end - 0.05);
  if (!s) { toast('Move the playhead inside a clip to split'); return; }
  mutate(() => {
    const n = { ...s, start: Math.round(t * 1000) / 1000 };
    s.end = n.start;
    P.segments.push(n);
    import_text();
  });
  sel = { type: 'seg', id: P.segments.find(x => Math.abs(x.start - t) < 0.002).id };
  renderAll();
}
function deleteSelected() {
  if (msel.length > 1) {
    const ov = new Set(msel.filter(m => m.type === 'ov').map(m => m.id)), sn = new Set(msel.filter(m => m.type === 'snd').map(m => m.id)), sg = new Set(msel.filter(m => m.type === 'seg').map(m => m.id));
    const n = msel.length; msel = []; sel = null;
    mutate(() => {
      P.overlays = P.overlays.filter(o => !ov.has(o.id));
      P.sounds = (P.sounds || []).filter(x => !sn.has(x.id));
      for (const s of P.segments) if (sg.has(s.id) && s.keep) { s.keep = false; if (s.reason === 'keep') s.reason = 'manual'; }
    });
    toast(`Deleted ${n} items (Undo to bring them back)`);
    return;
  }
  if (!sel) return;
  if (sel.type === 'ov') { const id = sel.id; sel = null; mutate(() => { P.overlays = P.overlays.filter(o => o.id !== id); }); }
  else if (sel.type === 'seg') toggleSeg(sel.id);
  else if (sel.type === 'snd') { const id = sel.id; sel = null; mutate(() => { P.sounds = (P.sounds || []).filter(x => x.id !== id); }); }
}
// CapCut-style: Q = split at the playhead and delete the part to the LEFT, W = delete the part to the RIGHT
function trimAtPlayhead(side) {
  const t = Math.round(video.currentTime * 1000) / 1000;
  const s = P.segments.find(x => t >= x.start - 0.001 && t < x.end - 0.001) || P.segments.find(x => Math.abs(x.end - t) < 0.002);
  if (!s) { toast('Move the playhead onto a clip'); return; }
  const nearStart = t <= s.start + 0.05, nearEnd = t >= s.end - 0.05;
  const cutIt = (x) => { x.keep = false; if (x.reason === 'keep') x.reason = 'manual'; };
  if (side === 'left' && nearStart) { toast('Nothing to the left in this clip'); return; }
  if (side === 'right' && nearEnd) { toast('Nothing to the right in this clip'); return; }
  if (Player.isPlaying()) Player.pause();
  mutate(() => {
    if ((side === 'left' && nearEnd) || (side === 'right' && nearStart)) { cutIt(s); return; }   // the whole clip is on that side
    const n = { ...s, id: Math.max(...P.segments.map(x => +x.id || 0)) + 1, start: t };
    s.end = t;
    P.segments.push(n);
    P.segments.sort((a, b) => a.start - b.start);
    cutIt(side === 'left' ? s : n);
    import_text();
  });
  sel = null;
  renderAll();
  seek(side === 'left' ? t + 0.001 : t);
}
// every edit point on the timeline: clip cuts, text, pictures, stickers, sounds, effects
function editPoints() {
  const pts = [0, P.duration];
  for (const s of P.segments) pts.push(s.start, s.end);
  for (const o of P.overlays || []) pts.push(o.start, o.end);
  for (const e of P.effects || []) { pts.push(e.start, e.end); if (e.type === 'zoom' && e.at != null) pts.push(e.at); }
  for (const s of P.sounds || []) if (s.at != null) pts.push(s.at, s.at + (+s.dur || 0));
  const skip = $('#skipCuts') && $('#skipCuts').checked;
  return [...new Set(pts.filter(x => x >= 0 && x <= P.duration).map(x => Math.round(x * 1000) / 1000))]
    .filter(x => !skip || P.segments.some(s => s.keep && x >= s.start - 0.002 && x <= s.end + 0.002))
    .sort((a, b) => a - b);
}
function jumpEdit(dir) {
  // clips moved into a new order: step through the TIMELINE's order (clip edges, text, effects, sounds), not the recording's
  if (hasOrder()) {
    const ks = orderedKept(), pts = [0];
    let acc = 0;
    for (const g of ks) { acc += (g.end - g.start) / spd(g); pts.push(+acc.toFixed(3)); }
    const total = acc;
    const mapIn = (x) => { const g = ks.find(k => x >= k.start - 0.002 && x <= k.end + 0.002); return g ? outTime(Math.min(x, g.end - 0.0005)) : null; };
    for (const o of P.overlays || []) { const a = outTime(o.start), b = outTime(o.end); if (b > a) pts.push(+a.toFixed(3), +b.toFixed(3)); }
    for (const e of P.effects || []) for (const x of [e.start, e.end, e.type === 'zoom' ? e.at : null]) { if (x == null) continue; const v = mapIn(x); if (v != null) pts.push(+v.toFixed(3)); }
    for (const x of P.sounds || []) if (x.at != null) { const v = outTime(x.at); pts.push(+v.toFixed(3), +(v + (+x.dur || 0)).toFixed(3)); }
    const list = [...new Set(pts.filter(x => x >= 0 && x <= total + 0.001))].sort((a, b) => a - b);
    const T = outTime(video.currentTime);
    const to = dir > 0 ? list.find(x => x > T + 0.02) : [...list].reverse().find(x => x < T - 0.02);
    if (to == null) return;
    if (Player.isPlaying()) Player.pause();
    seek(srcTime(to >= total - 0.001 ? Math.max(0, total - 0.01) : to + 0.001));
    return;
  }
  const t = video.currentTime, pts = editPoints();
  const to = dir > 0 ? pts.find(x => x > t + 0.02) : [...pts].reverse().find(x => x < t - 0.02);
  if (to == null) return;
  if (Player.isPlaying()) Player.pause();
  seek(to === P.duration ? Math.max(0, to - 0.01) : to + 0.001);
}
$('#splitBtn').onclick = splitAtPlayhead;
$('#toggleBtn').onclick = () => { if (sel && sel.type === 'seg') toggleSeg(sel.id); else { const s = segAt(video.currentTime); if (s) toggleSeg(s.id); } };
$('#undoBtn').onclick = undo; $('#redoBtn').onclick = redo;

$('#addText').onclick = () => {
  const t = video.currentTime, o = { id: uid(), type: 'text', v2style: true, text: 'Tap the orange cart', x: 0.5, y: 0.3, size: 64, color: '#111114', bg: '#FFFFFF', style: 'box', start: t, end: Math.min(P.duration, t + 3) };
  mutate(() => P.overlays.push(o));
  sel = { type: 'ov', id: o.id }; renderAll();
  setTimeout(() => { $('#pText').focus(); $('#pText').select(); }, 30);
};
// sticker picker: animated shapes (bouncing arrow, pulse circle, underline, check, sparkles)
function addSticker(kind) {
  const sp = stickerSpec(kind), t = video.currentTime;
  const o = { id: uid(), type: 'sticker', kind, color: sp.color, x: 0.5, y: 0.45, w: sp.w, rot: 0, start: t, end: Math.min(P.duration, t + 3) };
  mutate(() => P.overlays.push(o));
  sel = { type: 'ov', id: o.id }; renderAll();
}
(function () {
  const btn = $('#addSticker'), pop = $('#stkPop'); if (!btn || !pop) return;
  for (const sp of STICKERS) {
    const b = document.createElement('button'); b.className = 'stk'; b.title = sp.name; b.setAttribute('aria-label', 'Add ' + sp.name);
    const cv = document.createElement('canvas'); cv.width = 120; cv.height = 120; b.append(cv);
    const lab = document.createElement('span'); lab.textContent = sp.name; b.append(lab);
    b.onclick = () => { pop.classList.add('hidden'); if (P) addSticker(sp.kind); };
    pop.append(b);
  }
  let raf = 0;
  const anim = () => {
    if (pop.classList.contains('hidden')) { raf = 0; return; }
    const now = performance.now() / 1000;
    pop.querySelectorAll('canvas').forEach((cv, i) => {
      const sp = STICKERS[i], g = cv.getContext('2d'); g.clearRect(0, 0, 120, 120);
      const it = { type: 'sticker', kind: sp.kind, color: sp.color, x: 0.5, y: 0.5, w: sp.kind === 'underline' ? 0.85 : sp.kind === 'arrow' ? 0.5 : 0.78, start: 0 };
      drawSticker(g, it, 120, 120, (now % (sp.intro + (sp.period || 1.6) * 2)));
    });
    raf = requestAnimationFrame(anim);
  };
  btn.onclick = (e) => { e.stopPropagation(); pop.classList.toggle('hidden'); if (!pop.classList.contains('hidden') && !raf) raf = requestAnimationFrame(anim); };
  document.addEventListener('pointerdown', (e) => { if (!pop.contains(e.target) && e.target !== btn && !btn.contains(e.target)) pop.classList.add('hidden'); });
})();
$('#addImage').onchange = async (e) => {
  const f = e.target.files[0]; e.target.value = '';
  if (!f) return;
  if (!/^image\/(png|jpeg|gif|webp)$/.test(f.type)) { toast('Use a PNG, JPG, GIF or WEBP image'); return; }
  try {
    const key = 'img-' + uid();
    await Store.putFile(key, f);
    const t = video.currentTime, o = { id: uid(), type: 'image', src: key, x: 0.5, y: 0.45, w: 0.5, start: t, end: Math.min(P.duration, t + 3) };
    loadImg(key);
    mutate(() => P.overlays.push(o));
    sel = { type: 'ov', id: o.id }; renderAll();
  } catch (_) { toast('Could not add that image (use PNG, JPG or WEBP)'); }
};

/* =========================================================
   PREVIEW: drag overlays on the video
   ========================================================= */
function handleSize() { const r = canvas.getBoundingClientRect(); return 11 * (canvas.width / Math.max(1, r.width)); }
function boxCorners(b) { return [[b[0], b[1]], [b[0] + b[2], b[1]], [b[0], b[1] + b[3]], [b[0] + b[2], b[1] + b[3]]]; }
function rotHandlePos(b) { const hs = handleSize(); return [b[0] + b[2] / 2, Math.max(hs, b[1] - hs * 2.6)]; }
function rotHandleAt(x, y) {
  if (!sel || sel.type !== 'ov') return null;
  const d = drawn.find(z => z.kind === 'ov' && z.id === sel.id); if (!d) return null;
  const [rx, ry] = rotHandlePos(d.box), tol = handleSize() * 1.2;
  return Math.hypot(x - rx, y - ry) <= tol ? d : null;
}
function cornerAt(x, y) {
  // which corner handle of the selected text/picture is under the pointer
  if (!sel || sel.type !== 'ov') return null;
  const d = drawn.find(z => z.kind === 'ov' && z.id === sel.id); if (!d) return null;
  const tol = handleSize() * 1.1;
  const i = boxCorners(d.box).findIndex(([cx, cy]) => Math.abs(cx - x) <= tol && Math.abs(cy - y) <= tol);
  return i < 0 ? null : { i, d };
}
/* text and pictures snap to the middle and thirds of the video while you drag (Option = free) */
const PSNAP = 0.018;
function snapPlayer(v, free) {
  if (free) return { v, line: null };
  for (const t of [0.5, 1 / 3, 2 / 3]) if (Math.abs(v - t) <= PSNAP) return { v: t, line: t };
  return { v, line: null };
}
canvas.addEventListener('pointermove', (e) => {
  if (!P || e.buttons) return;
  const r = canvas.getBoundingClientRect(), dpr = canvas.width / r.width;
  const x = (e.clientX - r.left) * dpr, y = (e.clientY - r.top) * dpr;
  if (rotHandleAt(x, y)) { canvas.style.cursor = 'grab'; return; }
  const c = cornerAt(x, y);
  if (c) { canvas.style.cursor = c.i === 0 || c.i === 3 ? 'nwse-resize' : 'nesw-resize'; return; }
  const selOn = sel && sel.type === 'ov' && drawn.some(z => z.kind === 'ov' && z.id === sel.id);
  canvas.style.cursor = selOn || drawn.some(d => x >= d.box[0] && x <= d.box[0] + d.box[2] && y >= d.box[1] && y <= d.box[1] + d.box[3]) ? 'move' : 'default';
});
// pinch (or ⌘/Ctrl + scroll) on the SELECTED text, picture or sticker = resize it, like the Size slider.
// Anywhere else it still zooms the player.
let pinchLast = 0;
canvas.addEventListener('wheel', (e) => {
  if (!P || !(e.ctrlKey || e.metaKey) || !sel || sel.type !== 'ov') return;
  const r = canvas.getBoundingClientRect(), dpr = canvas.width / r.width;
  const x = (e.clientX - r.left) * dpr, y = (e.clientY - r.top) * dpr;
  const d = drawn.find(z => z.kind === 'ov' && z.id === sel.id), o = selOv();
  if (!d || !o) return;
  const pad = handleSize() * 1.5, [bx, by, bw, bh] = d.box;
  if (x < bx - pad || x > bx + bw + pad || y < by - pad || y > by + bh + pad) return;
  e.preventDefault(); e.stopPropagation();
  const now = performance.now();
  if (now - pinchLast > 500) pushHistory();   // one undo step per pinch
  pinchLast = now;
  const f = Math.exp(-clamp(e.deltaY, -30, 30) * 0.008);   // smooth on a trackpad pinch, no huge jumps on a mouse wheel
  if (o.type === 'text') ovSet('size', Math.round(clamp((o.size || 64) * f, 16, 240)));
  else ovSet('w', +clamp((o.w || 0.3) * f, 0.05, 1).toFixed(3));
}, { passive: false });
canvas.addEventListener('pointerdown', (e) => {
  if (!P) return;
  const r = canvas.getBoundingClientRect(), dpr = canvas.width / r.width;
  const x = (e.clientX - r.left) * dpr, y = (e.clientY - r.top) * dpr;
  const rh = rotHandleAt(x, y);
  if (rh) {   // turn it around its center (snaps to straight angles; hold Option for free)
    e.preventDefault();
    const o = P.overlays.find(z => z.id === sel.id); if (!o) return;
    pushHistory();
    const ccx = o.x * r.width + r.left, ccy = o.y * r.height + r.top;
    const a0 = Math.atan2(e.clientY - ccy, e.clientX - ccx), r0 = o.rot || 0;
    let moved = false;
    const move = (ev) => {
      moved = true;
      let v = r0 + (Math.atan2(ev.clientY - ccy, ev.clientX - ccx) - a0) * 180 / Math.PI;
      v = ((v + 540) % 360) - 180;
      if (!ev.altKey) for (const s of [-180, -135, -90, -45, 0, 45, 90, 135, 180]) if (Math.abs(v - s) <= 4) v = s;
      o.rot = Math.round(v); draw(); renderPanel();
    };
    const up = () => { window.removeEventListener('pointermove', move); window.removeEventListener('pointerup', up); if (!moved) undoStack.pop(); else scheduleSave(); renderPanel(); draw(); };
    window.addEventListener('pointermove', move); window.addEventListener('pointerup', up);
    return;
  }
  const corner = cornerAt(x, y);
  if (corner) {   // resize from a corner, around the item's center
    e.preventDefault();
    const o = P.overlays.find(z => z.id === sel.id); if (!o) return;
    pushHistory();
    const b = corner.d.box, cx = (b[0] + b[2] / 2) / dpr + r.left, cy = (b[1] + b[3] / 2) / dpr + r.top;
    const d0 = Math.max(4, Math.hypot(e.clientX - cx, e.clientY - cy));
    const sc0 = o.scale || 1, w0 = o.w;
    let moved = false;
    const move = (ev) => {
      const k = Math.hypot(ev.clientX - cx, ev.clientY - cy) / d0; moved = true;
      if (o.type === 'text') o.scale = +clamp(sc0 * k, 0.2, 6).toFixed(3);
      else o.w = +clamp(w0 * k, 0.05, 1.5).toFixed(3);
      draw(); renderPanel();
    };
    const up = () => { window.removeEventListener('pointermove', move); window.removeEventListener('pointerup', up); if (!moved) undoStack.pop(); else scheduleSave(); renderPanel(); draw(); };
    window.addEventListener('pointermove', move); window.addEventListener('pointerup', up);
    return;
  }
  let hit = [...drawn].reverse().find(d => x >= d.box[0] && x <= d.box[0] + d.box[2] && y >= d.box[1] && y <= d.box[1] + d.box[3]);
  // a text/picture/sticker is selected and on screen: drag anywhere on the video to move it.
  // A plain click on empty space still deselects and plays/pauses.
  let loose = false;
  if (!hit && sel && sel.type === 'ov') { hit = drawn.find(z => z.kind === 'ov' && z.id === sel.id); loose = !!hit; }
  if (!hit) { if (sel && sel.type !== 'seg') { sel = null; renderAll(); } togglePlay(); return; }
  const wasSel = !loose && hit.kind === 'ov' && sel && sel.type === 'ov' && sel.id === hit.id;
  sel = hit.kind === 'ov' ? { type: 'ov', id: hit.id } : { type: 'cap' };
  const target = hit.kind === 'ov' ? P.overlays.find(o => o.id === hit.id) : null;
  pushHistory();
  const sx = e.clientX, sy = e.clientY;
  const ox = target ? target.x : 0.5, oy = target ? target.y : P.captions.y;
  let moved = false;
  canvas.style.cursor = 'grabbing';
  const move = (ev) => {
    const dx = (ev.clientX - sx) / r.width, dy = (ev.clientY - sy) / r.height;
    if (Math.abs(dx) + Math.abs(dy) > 0.003) moved = true;
    if (target) {
      const sx2 = snapPlayer(clamp(ox + dx, 0, 1), ev.altKey), sy2 = snapPlayer(clamp(oy + dy, 0, 1), ev.altKey);
      target.x = sx2.v; target.y = sy2.v; showGuides(sx2.line, sy2.line);
    } else { const sy2 = snapPlayer(clamp(oy + dy, 0.05, 0.95), ev.altKey); P.captions.y = sy2.v; showGuides(null, sy2.line); }
    draw();
  };
  const up = () => {
    window.removeEventListener('pointermove', move); window.removeEventListener('pointerup', up);
    canvas.style.cursor = 'default'; showGuides(null, null);
    if (!moved) undoStack.pop(); else scheduleSave();
    if (loose && !moved) { sel = null; renderAll(); togglePlay(); return; }
    if (wasSel && !moved && target && target.type === 'text') { renderPanel(); renderTimeline(); draw(); editTextInline(target, hit.box); return; }
    renderPanel(); renderTimeline(); draw();
  };
  window.addEventListener('pointermove', move); window.addEventListener('pointerup', up);
  renderPanel(); draw();
});

/* Click a text that's already selected (or double-click one) on the video: type right there.
   Enter = done, Shift+Enter = new line, Esc = undo the typing. */
function editTextInline(o, box) {
  // An invisible text box laid exactly over the text: same font, size, line height and wrap width,
  // so the text keeps its look (the video keeps drawing it) and you only see the cursor + selection.
  const old = document.getElementById('inlineText'); if (old) old.blur();
  const r = canvas.getBoundingClientRect();
  const sc = o.scale && Math.abs(o.scale - 1) > 0.001 ? o.scale : 1;
  const fs = (o.size || 64) * r.width / 1080 * sc, lh = fs * 1.16, wrapW = r.width * 0.84 * sc;
  const ta = document.createElement('textarea');
  ta.id = 'inlineText'; ta.value = o.text || ''; ta.spellcheck = false;
  Object.assign(ta.style, {
    position: 'fixed', zIndex: 9999, resize: 'none', overflow: 'hidden', textAlign: 'center',
    font: `${o.weight || 500} ${fs}px ${FONT}`, letterSpacing: `${(-0.01 * fs).toFixed(2)}px`, lineHeight: lh + 'px',
    color: 'transparent', caretColor: o.style === 'box' || o.style === 'soft' ? (o.color || '#111') : '#ff3b7f',
    background: 'transparent', border: 'none', padding: '0', margin: '0', outline: 'none', boxSizing: 'content-box',
    width: wrapW + 'px', transformOrigin: 'center center', transform: `rotate(${o.rot || 0}deg)`,
    textTransform: o.upper ? 'uppercase' : 'none', whiteSpace: 'pre-wrap', overflowWrap: 'break-word',
  });
  if (!document.getElementById('inlineTextCss')) {
    const st = document.createElement('style'); st.id = 'inlineTextCss';
    st.textContent = '#inlineText::selection{background:rgba(255,59,127,.35);color:transparent}';
    document.head.appendChild(st);
  }
  document.body.appendChild(ta);
  const cx = r.left + o.x * r.width, cy = r.top + o.y * r.height;
  const fit = () => {
    ta.style.height = lh + 'px';
    const h = Math.max(lh, ta.scrollHeight); ta.style.height = h + 'px';
    ta.style.left = (cx - wrapW / 2) + 'px'; ta.style.top = (cy - h / 2) + 'px';
  };
  pushHistory();
  const before = o.text;
  let done = false;
  const finish = (keep) => {
    if (done) return; done = true;
    if (!keep) o.text = before;
    if (o.text === before) undoStack.pop(); else scheduleSave();
    ta.remove(); renderPanel(); renderTimeline(); draw();
  };
  ta.addEventListener('input', () => { o.text = ta.value; fit(); draw(); if (document.activeElement !== $('#pText')) $('#pText').value = o.text; });
  ta.addEventListener('keydown', (e) => {
    e.stopPropagation();
    if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); finish(true); }
    else if (e.key === 'Escape') { e.preventDefault(); finish(false); }
  });
  ta.addEventListener('blur', () => finish(true));
  ta.addEventListener('pointerdown', (e) => e.stopPropagation());
  fit(); ta.focus(); ta.setSelectionRange(ta.value.length, ta.value.length);
}
canvas.addEventListener('dblclick', (e) => {
  if (!P || document.getElementById('inlineText')) return;
  const r = canvas.getBoundingClientRect(), dpr = canvas.width / r.width;
  const x = (e.clientX - r.left) * dpr, y = (e.clientY - r.top) * dpr;
  const hit = [...drawn].reverse().find(d => d.kind === 'ov' && x >= d.box[0] && x <= d.box[0] + d.box[2] && y >= d.box[1] && y <= d.box[1] + d.box[3]);
  const o = hit && P.overlays.find(z => z.id === hit.id);
  if (o && o.type === 'text') { e.preventDefault(); sel = { type: 'ov', id: o.id }; renderAll(); editTextInline(o, hit.box); }
});

/* =========================================================
   PLAYBACK
   ========================================================= */
/* ---------- Preview audio: the cut is played through Web Audio so you hear exactly
   what the export will sound like, overlapping audio included. ---------- */
const OVERLAP = 0.24; // seconds of audio shared across each cut when "Overlapping audio" is on
/* Overlap only blends across a cut when the sound just past each side of the cut is quiet.
   If a cut-out word sits right there, it uses a clean, tight cut instead, so you never
   hear a sliver of a word that was cut. */
let quietCache = { id: null, thr: 0 };
function quietThr() {
  if (quietCache.id !== P.id + ':' + (P.waveform || []).length) {
    const w = [...(P.waveform || [])].sort((a, b) => a - b);
    const q = (p) => w.length ? w[Math.min(w.length - 1, Math.floor(p * w.length))] : 0;
    quietCache = { id: P.id + ':' + (P.waveform || []).length, thr: q(0.1) + 0.15 * (q(0.92) - q(0.1)) };
  }
  return quietCache.thr;
}
function quietBetween(t0, t1) {
  const w = P.waveform || []; if (!w.length) return true;
  const thr = quietThr();
  for (let i = Math.floor(t0 * 50); i <= Math.ceil(t1 * 50); i++) if ((w[i] || 0) > thr) return false;
  return true;
}
function cutH(prevEnd, nextStart) {
  if (P.settings.overlap_audio === false) return 0;
  const h = OVERLAP / 2;
  // each clip's sound runs a little past its picture and the two blend. Only skip the blend
  // if that would let in a piece of a word that was cut.
  const v = P.voice;
  if (v && v.length) {
    const voiced = (t0, t1) => { for (let i = Math.floor(t0 * 50); i <= Math.ceil(t1 * 50); i++) if (v[i]) return true; return false; };
    return voiced(prevEnd + 0.02, prevEnd + h) || voiced(nextStart - h, nextStart - 0.02) ? 0 : h;
  }
  return quietBetween(prevEnd, prevEnd + h) && quietBetween(nextStart - h, nextStart) ? h : 0;
}
const Preview = (() => {
  let ctx = null, buf = null, bufFor = null, nodes = [], pieces = [], startAt = 0, active = false, loading = null;
  async function load(projId, file) {
    buf = null; bufFor = projId;
    loading = decodeAudio(file, (projects.get(projId) || {}).sync).then(b => { if (bufFor === projId) buf = b; }).catch(() => {});
    return loading;
  }
  function stop() {
    for (const n of nodes) { try { n.stop(); } catch (e) {} }
    nodes = []; active = false;
  }
  function start(fromSrc) {
    stop();
    if (!buf) return false;
    if (!ctx) ctx = new (window.AudioContext || window.webkitAudioContext)();
    if (ctx.state === 'suspended') ctx.resume();
    const ranges = keptRanges();
    pieces = []; let o = 0;
    const oT = outTime(fromSrc); let acc = 0;
    for (const [a, b] of ranges) {
      const r0 = acc; acc += b - a;
      if (acc <= oT + 0.01) continue;
      const a2 = oT > r0 ? a + (oT - r0) : a;
      pieces.push({ a: a2, b, o }); o += b - a2;
    }
    if (!pieces.length) return false;
    const overlap = P.settings.overlap_audio !== false, H = overlap ? OVERLAP / 2 : 0, F = 0.008;
    startAt = ctx.currentTime + 0.06;
    pieces.forEach((p, i) => {
      const pre = i > 0 ? Math.min(H, p.a) : 0, post = i < pieces.length - 1 ? Math.min(H, buf.duration - p.b) : 0;
      const when = startAt + p.o - pre, dur = (p.b - p.a) + pre + post;
      const src = ctx.createBufferSource(); src.buffer = buf;
      const g = ctx.createGain();
      const fin = overlap && i > 0 ? pre * 2 : F, fout = overlap && i < pieces.length - 1 ? post * 2 : F;
      g.gain.setValueAtTime(0, when);
      g.gain.linearRampToValueAtTime(1, when + Math.max(F, fin));
      g.gain.setValueAtTime(1, Math.max(when + Math.max(F, fin), when + dur - Math.max(F, fout)));
      g.gain.linearRampToValueAtTime(0, when + dur);
      src.connect(g).connect(ctx.destination);
      src.start(when, Math.max(0, p.a - pre), dur);
      nodes.push(src);
    });
    active = true;
    return true;
  }
  // where the cut is right now, in original-video time (null when finished)
  function srcNow() {
    if (!active) return null;
    const o = Math.max(0, ctx.currentTime - startAt);
    for (const p of pieces) if (o < p.o + (p.b - p.a)) return p.a + (o - p.o);
    return null;
  }
  function outNow() {
    if (!active || !pieces.length) return null;
    const o = Math.max(0, ctx.currentTime - startAt), last = pieces[pieces.length - 1];
    return o >= last.o + (last.b - last.a) ? null : o;
  }
  return { load, start, stop, srcNow, outNow, pieces: () => pieces, isActive: () => active, ready: () => !!buf };
})();

/* ---------- Player: audio (Web Audio) is the clock; two video elements take turns so
   the picture is already waiting at the next clip when a cut comes (no seeking lag). ---------- */
const video2 = $('#video2');
// The player waiting in the wrong slot stays painted (opacity 0, not visibility: hidden), because a hidden
// video only repaints a few times a second: shown at a cut, it would flash a stale frame.
function showEl(el) {
  for (const v of [video, video2]) { v.style.visibility = 'visible'; v.style.opacity = v === el ? '1' : '0'; v.dataset.shown = v === el ? '1' : ''; }
}
const Player = (() => {
  /* Each video element plays its own sound, so picture and voice can never drift apart.
     The next clip waits, already loaded, in the second element. At a cut the two
     elements hand over; with "Overlapping audio" their sound crossfades across the cut. */
  let actx = null, bus = null;
  const gains = new Map();
  let mode = null, pcs = [], idx = 0, act = video, nxt = video2, xfade = false, timer = null;
  const setIcon = (on) => { $('#playIcon').innerHTML = on ? '<path d="M6 4h4v16H6zM14 4h4v16h-4z"/>' : '<path d="M6 4l14 8-14 8z"/>'; };
  function graph() {
    if (actx) return true;
    try {
      actx = new (window.AudioContext || window.webkitAudioContext)();
      bus = actx.createGain(); bus.connect(actx.destination);   // your voice, so sounds can duck it
      for (const el of [video, video2]) {
        const src = actx.createMediaElementSource(el), g = actx.createGain();
        src.connect(g).connect(bus); gains.set(el, g);
      }
      return true;
    } catch (e) { actx = null; return false; }
  }
  function gain(el, v, ramp) {
    if (!actx) { el.muted = v === 0; return; }
    const g = gains.get(el).gain, t = actx.currentTime;
    g.cancelScheduledValues(t); g.setValueAtTime(g.value, t);
    if (ramp) g.linearRampToValueAtTime(v, t + ramp); else g.setValueAtTime(v, t);
  }
  const vol = (k) => (pcs[k] && pcs[k].mu ? 0 : 1);
  const contig = (k) => k > 0 && k < pcs.length && pcs[k].a >= pcs[k - 1].b - 0.01 && pcs[k].a - pcs[k - 1].b < 0.07;   // touching, or a gap under 2 frames
  const hIn = (k) => (k > 0 && k < pcs.length && !contig(k) ? cutH(pcs[k - 1].b, pcs[k].a) : 0);
  const PREROLL = 0.35; // start the next clip early (silent) so it's truly running when its turn comes
  let st = {};          // hand-off state for the current cut
  let edgeT = null, edgeFor = -1;
  function prep(el, k) {
    el.pause(); gain(el, 0);
    el.dataset.piece = k < pcs.length ? String(k) : '-1';
    if (k < pcs.length) { el.currentTime = Math.max(0, pcs[k].a - hIn(k) - PREROLL * pcs[k].sp); el.playbackRate = pcs[k].sp; el.preservesPitch = true; }
    st = { started: false, fadeOut: false, fadeIn: false, held: false };
  }
  function play() {
    if (!P || mode) return;
    if (hoverBase != null) { video.currentTime = hoverBase; hoverBase = null; const hh = $('#hoverhead'); if (hh) hh.style.display = 'none'; }
    graph(); if (actx && actx.state === 'suspended') actx.resume();
    video.muted = video2.muted = false;
    let t = video.currentTime;
    clearTimeout(timer); clearTimeout(edgeT); edgeFor = -1;
    if ($('#skipCuts').checked) {
      const sg = segAt(t);
      const firstKeep = firstOnTimeline();
      if (outTime(t) >= keptTotal() - 0.15) t = firstKeep ? firstKeep.start : 0;   // at the end: play from the top
      else if (!sg.keep) { const nk = nextKeep(t) || firstKeep; if (nk) t = nk.start; }
      pcs = []; let o = 0;
      const oT = outTime(t); let acc = 0;
      for (const [a, b, sp, mu] of keptRanges()) {
        const len = (b - a) / sp, r0 = acc; acc += len;
        if (r0 + len <= oT + 0.01) continue;
        const a2 = oT > r0 ? a + (oT - r0) * sp : a;
        pcs.push({ a: a2, b, o, sp, mu }); o += (b - a2) / sp;
      }
      if (!pcs.length) return;
      mode = 'edit'; idx = 0; act = video; nxt = video2;
      video.currentTime = pcs[0].a; video.playbackRate = pcs[0].sp; video.preservesPitch = true;
      gain(video, vol(0));
      prep(nxt, 1);
    } else {
      if (video.ended || t >= P.duration - 0.1) video.currentTime = 0;
      video.playbackRate = 1;
      mode = 'plain'; act = video; gain(video, P.videoMuted ? 0 : 1); gain(video2, 0);
    }
    showEl(video); video.play().catch(() => {}); setIcon(true);
    SFX.startPreview(actx, bus, mode === 'plain' ? video.currentTime : pcs[0].a, mode === 'plain');
  }
  function src() {
    const t = act.currentTime;
    if (mode !== 'edit' || !pcs[idx]) return t;
    return Math.min(t, pcs[idx].b - 0.001);   // a late frame past the clip's end still counts as the clip's last frame
  }
  function pause() {
    if (!mode) return;
    const t = src();
    clearTimeout(timer); clearTimeout(edgeT); edgeFor = -1;
    video.pause(); video2.pause();
    SFX.stopPreview(bus);
    mode = null;
    let tt = t;
    const sg = segAt(tt);
    if (sg && !sg.keep && $('#skipCuts').checked) {
      const prev = [...P.segments].reverse().find(x => x.keep && x.end <= tt + 0.001);
      tt = prev ? prev.end - 0.02 : (nextKeep(tt) || { start: tt }).start;
    }
    video.playbackRate = 1; gain(video, 1); gain(video2, 0);
    if (act !== video && Math.abs(video.currentTime - tt) > 0.001) {
      video.currentTime = tt;
      let done = false; const sw = () => { if (done) return; done = true; if (!mode) showEl(video); };
      video.addEventListener('seeked', sw, { once: true }); setTimeout(sw, 500);
    } else { video.currentTime = tt; showEl(video); }
    setIcon(false);
  }
  function restart(t) { const was = !!mode; if (was) pause(); video.currentTime = t; if (was) play(); }
  /* Each player follows its own clock, so a word is never clipped by a player that
     started a little late: the outgoing clip fades out at the end of ITS words,
     the incoming clip fades in at the start of ITS words. */
  function tick() {
    if (!mode) return;
    if (mode === 'plain') { if (video.paused) pause(); return; }
    const p = pcs[idx], t = act.currentTime, h = hIn(idx + 1);
    const last = idx + 1 >= pcs.length;
    // wake up right at this clip's end instead of waiting for the next redraw (which can be 50ms+ late when the page is busy)
    const left = (p.b - t) / (p.sp || 1);
    if (left < 0.3 && edgeFor !== idx) { edgeFor = idx; clearTimeout(edgeT); const go = () => { if (mode === 'edit' && edgeFor === idx0) { tick(); if (idx === idx0 && pcs[idx]) { const l2 = (pcs[idx].b - act.currentTime) / (pcs[idx].sp || 1); if (l2 > -0.05) edgeT = setTimeout(go, Math.max(4, Math.min(30, l2 * 1000 - 6))); } } }; const idx0 = idx; edgeT = setTimeout(go, Math.max(0, left * 1000 - 24)); }
    if (last) { if (t >= p.b - 0.02 || act.ended) pause(); return; }
    const q = pcs[idx + 1];
    // the next piece carries straight on from this one (only the speed or mute changes): no cut,
    // so keep this player going and just switch its speed, no hand-off, no jump
    if (contig(idx + 1)) {
      if (t >= p.b - 0.012 * p.sp) {
        idx++; act.playbackRate = q.sp; gain(act, vol(idx));
      }
      return;
    }
    // load the next clip into the spare player a couple of seconds ahead (loading it right away can stutter this one)
    if (nxt.dataset.piece !== String(idx + 1)) { if (t >= p.b - 2.5 * p.sp) prep(nxt, idx + 1); return; }
    const ready = nxt.dataset.piece === String(idx + 1) && nxt.readyState >= 2 && !nxt.seeking;
    // 1. start the next clip early and silent
    if (!st.started && ready && (p.b - t) / p.sp <= (h + PREROLL * q.sp) / q.sp) { nxt.playbackRate = q.sp; nxt.play().catch(() => {}); st.started = true; }   // seconds left here vs. seconds the next one needs (speeds can differ)
    // 2. outgoing clip: fade out across its cut point (or cut hard)
    if (!st.fadeOut && t >= p.b - 0.012 * p.sp - 0.04) { gain(act, 0, h ? Math.max(0.01, (p.b + h - t) / p.sp) : 0.004); st.fadeOut = true; }   // its sound rings on under the next clip
    // 3. incoming clip: fade in across its own cut point
    if (st.started && !st.fadeIn && nxt.currentTime >= q.a - h - 0.005) { gain(nxt, vol(idx + 1), h ? Math.max(0.01, (q.a - nxt.currentTime) / q.sp) : 0.004); st.fadeIn = true; }   // already full when its picture appears
    // 3b. this clip is at its last frame but the next one isn't there yet: hold this frame (never show cut footage)
    const near = 0.012 * p.sp + 0.04;   // currentTime trails the frame on screen by about a frame
    if (t >= p.b - near && !st.held) {
      if (!st.started) {
        if (!ready) {   // 5. the next clip didn't load at all: jump this player there (sound and picture stay together)
          idx++; act.currentTime = pcs[idx].a; act.playbackRate = pcs[idx].sp; gain(act, vol(idx));
          if (idx + 1 < pcs.length) prep(nxt, idx + 1);
          return;
        }
        nxt.playbackRate = q.sp; nxt.play().catch(() => {}); st.started = true;
      }
      if (nxt.currentTime < q.a + 0.02) { act.pause(); st.held = true; }
    }
    // 4. picture switches when the incoming clip reaches its first frame
    if (st.started && nxt.currentTime >= q.a + 0.02 && (st.held || t >= p.b - near)) {
      if (!st.fadeIn) { gain(nxt, vol(idx + 1), 0.004); }
      const old = act; act = nxt; nxt = old; idx++;
      showEl(act);
      if (typeof draw === 'function') draw();   // zoom/text for the new clip on this same frame (no one-frame pop)
      const oldEnd = p.b + h;
      clearTimeout(timer);
      const settle = () => { if (!mode) return; if (old.currentTime < oldEnd && !old.paused) { timer = setTimeout(settle, 15); return; } prep(old, idx + 1); };
      st = { started: false, fadeOut: false, fadeIn: false, held: false };
      settle();
      return;
    }
  }
  function remix() {   // a clip was muted/unmuted while playing
    if (!mode) return;
    if (mode === 'plain') { gain(video, P.videoMuted ? 0 : 1); return; }
    const t = curSrc(); pause(); video.currentTime = t; play();
  }
  return { play, pause, tick, restart, src, remix, toggle() { mode ? pause() : play(); }, isPlaying: () => !!mode };
})();
const curSrc = () => (Player.isPlaying() ? Player.src() : (hoverBase != null ? hoverBase : video.currentTime));
const shownSrc = () => (Player.isPlaying() ? Player.src() : video.currentTime);   // the frame on screen (the hovered one while you hover)
function togglePlay() { if (P) Player.toggle(); }
$('#playBtn').onclick = togglePlay;
video.addEventListener('seeked', () => { if (!Player.isPlaying()) draw(); });
video.addEventListener('loadeddata', () => draw());

function updateTime() {
  if (!P) return;
  const txt = `${fmt(outTime(curSrc()), true)} / ${fmt(keptTotal(), true)}`;
  $('#timeLabel').textContent = txt;
  $('#tlTime').textContent = txt;
}
let lastNow = -1;
function updatePlayhead() {
  const ph = $('#playhead'); if (!ph || !P) return;
  const t = curSrc();
  const x = outTime(t) * pps;
  ph.style.left = x + 'px';
  if (Player.isPlaying()) {
    const sc = $('#tlScroll');
    if (x < sc.scrollLeft + 20 || x > sc.scrollLeft + sc.clientWidth - 60) sc.scrollLeft = x - 80;
  }
  const sg = segAt(t);
  if (sg && sg.id !== lastNow) {
    lastNow = sg.id; updateQuick();
    let now = null;
    $$('.tline').forEach(r => { const on = +r.dataset.seg === sg.id; r.classList.toggle('now', on); if (on) now = r; });
    // transcript follows along while playing
    if (now && Player.isPlaying() && !$('#workspace').classList.contains('txc')) now.scrollIntoView({ block: 'center', behavior: 'smooth' });
  }
}
let stkLast = 0;
function loop() {
  if (P && Player.isPlaying()) { Player.tick(); updatePlayhead(); updateTime(); draw(); }
  else if (P && !document.hidden && $('#editor') && !$('#editor').classList.contains('hidden') && performance.now() - stkLast > 33) {
    const t = curSrc();
    if ((P.overlays || []).some(o => o.type === 'sticker' && ovOn(o, t))) { stkLast = performance.now(); draw(); }
  }
  requestAnimationFrame(loop);
}
requestAnimationFrame(loop);

$('#zoom').oninput = () => {
  if (!P) return;
  const sc = $('#tlScroll');
  const t = video.currentTime;
  const off = outTime(t) * pps - sc.scrollLeft;
  pps = basePps * parseFloat($('#zoom').value);
  renderTimeline();
  sc.scrollLeft = outTime(t) * pps - off;
};
// pinch on the trackpad (or Ctrl/Cmd + scroll) over the timeline zooms it, around the pointer
let zoomRaf = 0;
$('#tlWrap').addEventListener('wheel', (e) => {
  if (!P || !(e.ctrlKey || e.metaKey)) return;
  e.preventDefault();
  const sc = $('#tlScroll'), zi = $('#zoom');
  const x = e.clientX - sc.getBoundingClientRect().left;
  const at = (sc.scrollLeft + x) / pps;                       // spot under the pointer, in seconds
  const z = Math.min(+zi.max, Math.max(+zi.min, parseFloat(zi.value) * Math.exp(-e.deltaY * 0.012)));
  zi.step = 'any'; zi.value = z;
  pps = basePps * z;
  sc.scrollLeft = at * pps - x;
  cancelAnimationFrame(zoomRaf);
  zoomRaf = requestAnimationFrame(() => { renderTimeline(); sc.scrollLeft = at * pps - x; });
}, { passive: false });
window.addEventListener('resize', () => { if (P) { fitZoom(); renderTimeline(); draw(); } });

/* =========================================================
   KEYBOARD
   ========================================================= */
window.addEventListener('keydown', (e) => {
  if (!P || $('#editor').classList.contains('hidden')) return;
  if (framing) { if (e.key === 'Enter') { e.preventDefault(); endFraming(true); } else if (e.key === 'Escape') { e.preventDefault(); endFraming(false); } return; }
  const tag = (document.activeElement && document.activeElement.tagName) || '';
  if (tag === 'INPUT' && !['checkbox', 'range'].includes(document.activeElement.type) || tag === 'TEXTAREA' || tag === 'SELECT') return;
  const mod = e.metaKey || e.ctrlKey;
  if (mod && e.key.toLowerCase() === 'z') { e.preventDefault(); e.shiftKey ? redo() : undo(); return; }
  if (!mod && !e.altKey && SFX.key(e)) return;
  if (e.code === 'Space') { e.preventDefault(); togglePlay(); }
  else if ((e.key === 'h' || e.key === 'H') && !mod) {
    e.preventDefault();
    const first = firstOnTimeline();
    const t = first ? first.start : 0;
    if (Player.isPlaying()) Player.restart(t); else seek(t);
    $('#tlScroll').scrollLeft = 0;
  }
  else if (e.key === 's' || e.key === 'S') { if (!mod) { e.preventDefault(); splitAtPlayhead(); } }
  else if ((e.key === 'q' || e.key === 'Q') && !mod && !e.altKey) { e.preventDefault(); trimAtPlayhead('left'); }
  else if ((e.key === 'w' || e.key === 'W') && !mod && !e.altKey) { e.preventDefault(); trimAtPlayhead('right'); }
  else if (e.key === 'ArrowUp' && !mod) { e.preventDefault(); jumpEdit(-1); }
  else if (e.key === 'ArrowDown' && !mod) { e.preventDefault(); jumpEdit(1); }
  else if (e.key === 'Delete' || e.key === 'Backspace') { e.preventDefault(); deleteSelected(); }
  else if (e.key === 'ArrowLeft') { e.preventDefault(); Player.pause(); seek(video.currentTime - (e.shiftKey ? 1 : 1 / 30)); }
  else if (e.key === 'ArrowRight') { e.preventDefault(); Player.pause(); seek(video.currentTime + (e.shiftKey ? 1 : 1 / 30)); }
  else if (e.key === 'Escape') { sel = null; renderAll(); }
});


/* =========================================================
   QUICK ACTIONS: punch in, quick zoom, slow push (per clip)
   ========================================================= */
const FX = {
  punch: { s: 1.15, m: 1.3, l: 1.5 },   // how far in
  zoom: { s: 1.15, m: 1.3, l: 1.5 },
  push: { s: 1.08, m: 1.15, l: 1.25 },  // how far it drifts in by the end of the clip
};
const ZOOM_DUR = 0.25;                   // quick zoom speed: 0.25 s with an ease-out
const FX_NAME = { punch: 'Punch', zoom: 'Zoom', push: 'Push' };
const fxDir = { zoom: 'in', push: 'in' };
let framing = null;
const easeOut = (k) => 1 - Math.pow(1 - k, 3);
function originFor(s, cx, cy) {
  if (s <= 1.0001) return { ox: 0.5, oy: 0.5 };
  const half = 0.5 / s, k = 1 - 1 / s;
  const bx = clamp(cx, half, 1 - half), by = clamp(cy, half, 1 - half);
  return { ox: clamp((bx - half) / k, 0, 1), oy: clamp((by - half) / k, 0, 1) };
}
// zoom at a moment of the original video: scale and the fixed point it zooms toward
function viewTransform(t) {
  let s = 1, full = 1, cx = 0.5, cy = 0.5;
  if (framing || !P || !P.effects) return { s: 1, ox: 0.5, oy: 0.5 };
  for (const e of P.effects) {
    if (t < e.start || t >= e.end) continue;
    if (e.type === 'punch') s *= e.scale;
    else if (e.type === 'push') { const k = clamp((t - e.start) / Math.max(0.01, e.end - e.start), 0, 1); s *= 1 + (e.scale - 1) * (e.dir === 'out' ? 1 - k : k); }
    else if (e.type === 'zoom') { const k = easeOut(clamp((t - e.at) / e.dur, 0, 1)); s *= 1 + (e.scale - 1) * (e.dir === 'out' ? 1 - k : k); }
    full *= e.scale; cx = e.cx; cy = e.cy;
  }
  return { s, ...originFor(full, cx, cy) };
}
function applyView() {
  if (!P) return;
  const v = viewTransform(shownSrc());
  const tr = v.s > 1.0001 ? `scale(${v.s.toFixed(4)})` : '';
  const org = `${(v.ox * 100).toFixed(2)}% ${(v.oy * 100).toFixed(2)}%`;
  for (const el of [video, video2]) {
    const sg = segAt(el === video && !Player.isPlaying() ? shownSrc() : el.currentTime);
    // mirror around the middle of the video (same as the export), even when zoomed in somewhere
    const fl = sg && sg.flip ? `translateX(${((0.5 - v.ox) * 200).toFixed(2)}%) scaleX(-1) ` : '';
    el.style.transform = (fl + tr).trim(); el.style.transformOrigin = org;
  }
}
/* flip (mirror) the selected clips, or the clip under the playhead */
function flipClips() {
  if (!P) return;
  let list = msel.filter(m => m.type === 'seg').map(m => P.segments.find(x => x.id === m.id)).filter(Boolean);
  if (!list.length) { const c = targetClip(); if (c) list = [c]; }
  if (!list.length) { toast('Click a clip on the timeline first'); return; }
  const to = !list.every(c => c.flip);
  mutate(() => { for (const c of list) c.flip = to; });
  toast(to ? `Flipped ${list.length > 1 ? list.length + ' clips' : 'clip'}` : `Unflipped ${list.length > 1 ? list.length + ' clips' : 'clip'}`, 1800);
  draw();
}
function targetClip() {
  if (!P) return null;
  if (sel && sel.type === 'seg') { const s = P.segments.find(x => x.id === sel.id); if (s && s.keep) return s; }
  const s = segAt(curSrc());
  return s && s.keep ? s : null;
}
const effectsOn = (clip) => (P.effects || []).filter(e => e.start < clip.end - 0.01 && e.end > clip.start + 0.01);
function updateSpeedUI(clip) {
  const v = clip ? spd(clip) : (P.defaultSpeed || 1);
  const many = msel.filter(m => m.type === 'seg').length;
  $('#spdTarget').textContent = many > 1 ? `${many} selected clips${new Set(speedTargets().map(spd)).size > 1 ? ' (mixed speeds)' : `: ${v}x`}` : clip ? `This clip: ${v}x` + (P.defaultSpeed && P.defaultSpeed !== 1 ? ` · all clips set to ${P.defaultSpeed}x` : '') : 'Click a clip on the timeline';
  $('#spdState').textContent = v + 'x';
  $$('.spdchips button').forEach(b => b.classList.toggle('on', Math.abs(+b.dataset.spd - v) < 0.001));
  if (document.activeElement !== $('#spdRange')) $('#spdRange').value = v;
  $('#spdV').textContent = (+$('#spdRange').value).toFixed(2) + 'x';
}
// the clips a speed change applies to: every selected clip (Shift-click / drag-select), else the clip under the playhead
function speedTargets() {
  const many = msel.filter(m => m.type === 'seg').map(m => P.segments.find(x => x.id === m.id)).filter(s => s && s.keep);
  if (many.length) return many;
  const c = targetClip(); return c ? [c] : [];
}
function setClipSpeed(v, history = true) {
  const list = speedTargets();
  if (!list.length) { toast('Click a clip on the timeline first'); return; }
  v = Math.round(v * 100) / 100;
  const t = curSrc();
  const fn = () => { for (const c of list) c.speed = v; };
  if (history) mutate(fn); else { fn(); renderAll(); scheduleSave(); }
  if (Player.isPlaying()) Player.restart(t);
}
$$('.spdchips button').forEach(b => b.onclick = () => setClipSpeed(+b.dataset.spd));
$('#spdRange').addEventListener('pointerdown', () => pushHistory());
$('#spdRange').addEventListener('input', (e) => { $('#spdV').textContent = (+e.target.value).toFixed(2) + 'x'; setClipSpeed(+e.target.value, false); });
$('#spdAll').onclick = () => {
  if (!P) return;
  const clip = targetClip(), v = clip ? spd(clip) : +$('#spdRange').value;
  const t = curSrc();
  mutate(() => { P.defaultSpeed = v; P.segments.forEach(x => { if (x.keep) x.speed = v; }); });
  fitZoom(); renderAll();
  if (Player.isPlaying()) Player.restart(t);
  toast(`All clips set to ${v}x`);
};
function updateQuick() {
  if (!P) return;
  const clip = targetClip();
  updateSpeedUI(clip);
  $('#qTarget').textContent = clip ? `Clip at ${fmt(outTime(clip.start), true)}${clip.text ? ' · "' + clip.text.slice(0, 28) + (clip.text.length > 28 ? '…' : '') + '"' : ''}` : 'Click a clip on the timeline';
  const fx = clip ? effectsOn(clip) : [];
  for (const card of $$('.qcard')) {
    const type = card.dataset.type, e = fx.find(x => x.type === type);
    card.classList.toggle('active', !!e);
    card.querySelector('.qreset').classList.toggle('invis', !e);   // keeps its space, so nothing jumps
    card.querySelectorAll('.qsizes button').forEach(b => b.classList.toggle('on', !!e && e.size === b.dataset.size));
  }
  $$('.qdir button').forEach(b => {
    const type = b.closest('.qcard').dataset.type, e = fx.find(x => x.type === type);
    b.classList.toggle('on', b.dataset.dir === (e ? (e.dir || 'in') : fxDir[type]));
  });
}
function startFraming(type, size) {
  const clip = targetClip();
  if (!clip) { toast('Click a clip on the timeline first'); return; }
  Player.pause();
  const old = effectsOn(clip).find(e => e.type === type);
  let at = clip.start;
  if (type === 'zoom') { at = clamp(video.currentTime, clip.start, Math.max(clip.start, clip.end - ZOOM_DUR)); }
  else seek(clip.start + 0.02);
  framing = { type, size, scale: FX[type][size], clip, at, cx: old ? old.cx : 0.5, cy: old ? old.cy : 0.5 };   // opens dead center
  $('#zoomBox').classList.remove('hidden');
  layoutBox(); applyView(); draw();
}
/* Snapping while you drag the box: it moves in 5% steps and clicks onto the center and thirds lines
   (and the edges). Hold Option to move it freely. */
const SNAP_STEP = 0.05, SNAP_PULL = 0.035;
function snapPos(v, half, free) {
  const lo = half, hi = 1 - half;
  v = clamp(v, lo, hi);
  if (free) return { v, line: null };
  if (v - lo < 0.005) return { v: lo, line: null };   // pushed all the way to an edge
  if (hi - v < 0.005) return { v: hi, line: null };
  for (const t of [0.5, 1 / 3, 2 / 3]) if (t >= lo && t <= hi && Math.abs(v - t) <= SNAP_PULL) return { v: t, line: t };
  if (v - lo <= SNAP_PULL) return { v: lo, line: null };
  if (hi - v <= SNAP_PULL) return { v: hi, line: null };
  return { v: clamp(Math.round(v / SNAP_STEP) * SNAP_STEP, lo, hi), line: null };
}
function showGuides(x, y) {
  const fr = $('#frame'); if (!fr) return;
  let gv = $('#guideV'), gh = $('#guideH');
  if (!gv) { gv = document.createElement('div'); gv.id = 'guideV'; gv.className = 'snapguide v'; fr.appendChild(gv); }
  if (!gh) { gh = document.createElement('div'); gh.id = 'guideH'; gh.className = 'snapguide h'; fr.appendChild(gh); }
  gv.style.display = x == null ? 'none' : 'block'; if (x != null) gv.style.left = (x * 100) + '%';
  gh.style.display = y == null ? 'none' : 'block'; if (y != null) gh.style.top = (y * 100) + '%';
}
function layoutBox() {
  const f = framing, half = 0.5 / f.scale, box = $('#zoomBox');
  f.cx = clamp(f.cx, half, 1 - half); f.cy = clamp(f.cy, half, 1 - half);
  box.style.width = (100 / f.scale) + '%'; box.style.height = (100 / f.scale) + '%';
  box.style.left = ((f.cx - half) * 100) + '%'; box.style.top = ((f.cy - half) * 100) + '%';
}
function endFraming(apply) {
  const f = framing; if (!f) return;
  framing = null; $('#zoomBox').classList.add('hidden');
  if (apply) {
    mutate(() => {
      P.effects = (P.effects || []).filter(e => !(e.type === f.type && e.start < f.clip.end - 0.01 && e.end > f.clip.start + 0.01));
      P.effects.push({ id: uid(), type: f.type, size: f.size, scale: f.scale, cx: f.cx, cy: f.cy, start: f.clip.start, end: f.clip.end, at: f.at, dur: ZOOM_DUR, dir: fxDir[f.type] || 'in' });
    });
    seek(f.type === 'zoom' ? Math.max(f.clip.start, f.at - 0.4) : f.clip.start + 0.02);
    toast(`${FX_NAME[f.type]} added – press play to see it`);
  }
  applyView(); draw(); updateQuick();
}
$('#zoomBox').addEventListener('pointerdown', (e) => {
  if (!framing || e.target.tagName === 'BUTTON') return;
  e.preventDefault();
  const r = $('#frame').getBoundingClientRect(), x0 = e.clientX, y0 = e.clientY, c0 = framing.cx, d0 = framing.cy;
  const move = (ev) => {
    const half = 0.5 / framing.scale;
    const sx = snapPos(c0 + (ev.clientX - x0) / r.width, half, ev.altKey), sy = snapPos(d0 + (ev.clientY - y0) / r.height, half, ev.altKey);
    framing.cx = sx.v; framing.cy = sy.v; layoutBox();
    showGuides(sx.line, sy.line);
  };
  const up = () => { window.removeEventListener('pointermove', move); window.removeEventListener('pointerup', up); showGuides(null, null); };
  window.addEventListener('pointermove', move); window.addEventListener('pointerup', up);
});
$('#zbDone').onclick = () => endFraming(true);
$('#zbCancel').onclick = () => endFraming(false);
$$('.qsizes button').forEach(b => b.onclick = () => startFraming(b.dataset.act, b.dataset.size));
$$('.qdir button').forEach(b => b.onclick = () => {
  const type = b.closest('.qcard').dataset.type;
  fxDir[type] = b.dataset.dir;
  // flip an effect already on this clip right away
  const clip = targetClip(), e = clip && effectsOn(clip).find(x => x.type === type);
  if (e && e.dir !== fxDir[type]) { mutate(() => { e.dir = fxDir[type]; }); applyView(); }
  updateQuick();
});
$$('.qreset').forEach(b => b.onclick = () => {
  const clip = targetClip(); if (!clip) return;
  mutate(() => { P.effects = (P.effects || []).filter(e => !(e.type === b.dataset.reset && e.start < clip.end - 0.01 && e.end > clip.start + 0.01)); });
  applyView(); updateQuick();
});

/* =========================================================
   EXPORT (WebCodecs H.264 + AAC, muxed to MP4 in the browser)
   ========================================================= */
const OUT_W = 1080, OUT_H = 1920, FPS = 30;
let exportCancel = false, exportBlob = null, exportName = '';
const canExport = () => 'VideoEncoder' in window && 'AudioEncoder' in window && 'VideoFrame' in window;

function muteIcon(off) {
  return `<svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M11 5 6 9H3v6h3l5 4z"/>${off ? '<path d="m22 9-6 6M16 9l6 6"/>' : '<path d="M15.5 8.5a5 5 0 0 1 0 7M18.5 5.5a9 9 0 0 1 0 13"/>'}</svg>`;
}
function keptRanges() {
  const r = [];
  for (const s of [...P.segments].sort(byOrder)) {
    if (!s.keep || s.end - s.start < 0.02) continue;
    const mu = !!(P.videoMuted || s.muted);
    if (r.length && Math.abs(r[r.length - 1][1] - s.start) < 0.005 && r[r.length - 1][2] === spd(s) && r[r.length - 1][3] === mu) r[r.length - 1][1] = s.end;
    else r.push([s.start, s.end, spd(s), mu]);
  }
  return r;
}
function seekTo(v, t) {
  return new Promise((res) => {
    if (Math.abs(v.currentTime - t) < 0.0005 && v.readyState >= 2) return res();
    const done = () => { v.removeEventListener('seeked', done); res(); };
    v.addEventListener('seeked', done);
    v.currentTime = t;
  });
}
function drawFrame(c, v, fit, t) {
  const fsg = t === undefined ? null : segAt(t);
  if (fsg && fsg.flip) { c.save(); c.translate(OUT_W, 0); c.scale(-1, 1); drawFrame0(c, v, fit, t); c.restore(); return; }
  drawFrame0(c, v, fit, t);
}
function drawFrame0(c, v, fit, t) {
  c.fillStyle = '#000'; c.fillRect(0, 0, OUT_W, OUT_H);
  const vw = v.videoWidth, vh = v.videoHeight;
  if (!vw || !vh) return;
  const s = fit === 'fit' ? Math.min(OUT_W / vw, OUT_H / vh) : Math.max(OUT_W / vw, OUT_H / vh);
  const w = vw * s, h = vh * s;
  const z = t === undefined ? { s: 1 } : viewTransform(t);
  c.save();
  if (z.s > 1.0001) { const ox = z.ox * OUT_W, oy = z.oy * OUT_H; c.translate(ox, oy); c.scale(z.s, z.s); c.translate(-ox, -oy); }
  c.drawImage(v, (OUT_W - w) / 2, (OUT_H - h) / 2, w, h);
  c.restore();
}
async function resampleBuffer(buf, rate) {
  const off = new OfflineAudioContext(buf.numberOfChannels, Math.ceil(buf.duration * rate), rate);
  const src = off.createBufferSource(); src.buffer = buf; src.connect(off.destination); src.start();
  return off.startRendering();
}
async function pickVideoCodec() {
  for (const codec of ['avc1.640028', 'avc1.4d0028', 'avc1.42002a', 'avc1.640033']) {
    const cfg = { codec, width: OUT_W, height: OUT_H, bitrate: 20_000_000, framerate: FPS, avc: { format: 'avc' } };
    try { if ((await VideoEncoder.isConfigSupported(cfg)).supported) return cfg; } catch (e) {}
  }
  throw new Error("This browser can't encode H.264 video. Use Google Chrome.");
}

/* Change speed without changing pitch (WSOLA: overlapping 30 ms grains lined up by waveform shape). */
function timeStretch(chans, rate, sr) {
  if (Math.abs(rate - 1) < 0.001) return chans.map(x => x.slice());
  const len = chans[0].length, outLen = Math.max(1, Math.round(len / rate));
  const N = Math.max(64, Math.round(sr * 0.03) & ~1), Hs = N >> 1, tol = Math.round(sr * 0.012);
  const win = new Float32Array(N); for (let i = 0; i < N; i++) win[i] = 0.5 - 0.5 * Math.cos(2 * Math.PI * i / (N - 1));
  const mono = chans.length > 1 ? chans[0].map((v, i) => (v + chans[1][i]) / 2) : chans[0];
  const out = chans.map(() => new Float32Array(outLen + N)), norm = new Float32Array(outLen + N);
  let prev = 0;
  for (let os = 0, k = 0; os < outLen; os += Hs, k++) {
    let pos = Math.min(Math.max(0, Math.round(os * rate)), Math.max(0, len - N));
    if (k > 0) {
      const ref = prev + Hs;
      if (ref + Hs < len) {
        let best = -Infinity, bp = pos;
        for (let d = -tol; d <= tol; d += 4) {
          const p = pos + d; if (p < 0 || p + Hs >= len) continue;
          let c = 0; for (let i = 0; i < Hs; i += 8) c += mono[p + i] * mono[ref + i];
          if (c > best) { best = c; bp = p; }
        }
        pos = bp;
      }
    }
    for (let c = 0; c < chans.length; c++) { const src = chans[c], dst = out[c]; for (let i = 0; i < N && pos + i < len; i++) dst[os + i] += src[pos + i] * win[i]; }
    for (let i = 0; i < N; i++) norm[os + i] += win[i];
    prev = pos;
  }
  return out.map(o => { const r = new Float32Array(outLen); for (let i = 0; i < outLen; i++) r[i] = norm[i] > 1e-3 ? o[i] / norm[i] : 0; return r; });
}
/* Export frames by PLAYING each clip and catching every picture as it comes up, instead of
   jumping to each frame one at a time. Jumping made phone videos stutter (the player lands on
   the wrong picture near every keyframe: a skip, then 3 frozen frames, about once a second). */
async function grabFrames(xv, ranges, FPS, nFrames, emit, queueSize) {
  const half = 1 / 120;
  let acc = 0, k = 0;
  for (let ri = 0; ri < ranges.length && k < nFrames; ri++) {
    const [s, e, sp] = ranges[ri];
    const kEnd = ri === ranges.length - 1 ? nFrames : Math.min(nFrames, Math.round((acc + (e - s) / sp) * FPS));
    const tOf = (kk) => Math.min(e - 0.001, s + (kk / FPS - acc) * sp);
    if (!xv.requestVideoFrameCallback) {            // old browsers: one frame at a time
      for (; k < kEnd; k++) { await seekTo(xv, tOf(k)); await emit(k, tOf(k)); }
      acc += (e - s) / sp; continue;
    }
    xv.pause();
    await seekTo(xv, Math.max(0, s - 0.25));       // run in from a little before, so the first frame is exact
    xv.playbackRate = 1;
    await new Promise((res, rej) => {
      let last = performance.now(), held = false, busy = false, done = false;
      const finish = (err) => { if (done) return; done = true; clearInterval(watch); xv.pause(); err ? rej(err) : res(); };
      const watch = setInterval(async () => {
        if (done || busy) return;
        if (held) { if (queueSize() < 3) { held = false; last = performance.now(); xv.play().catch(() => {}); } return; }
        // nothing new for a while (end of file, or the tab is in the background): finish this clip the slow way
        if (performance.now() - last > 2500 || xv.ended) {
          busy = true;
          try { for (; k < kEnd; k++) { await seekTo(xv, tOf(k)); await emit(k, tOf(k)); } finish(); } catch (err) { finish(err); }
        }
      }, 100);
      // pause on every new frame while it's drawn and encoded: otherwise playback runs ahead while we work,
      // frames get skipped (the same picture is used 2-3 times = choppy) and the drawn picture isn't the frame we were told about
      const onFrame = async (now, meta) => {
        if (done || busy) return;
        xv.pause();
        last = performance.now();
        try {
          const mt = meta.mediaTime;
          while (k < kEnd && tOf(k) <= mt + half) await emit(k, tOf(k)), k++;
          if (k >= kEnd) return finish();
          xv.requestVideoFrameCallback(onFrame);
          if (queueSize() > 8) { held = true; return; }
          last = performance.now();
          xv.play().catch(() => {});
        } catch (err) { finish(err); }
      };
      xv.requestVideoFrameCallback(onFrame);
      xv.play().catch(() => {});
    });
    acc += (e - s) / sp;
  }
}
/* Text posts keep a list of the original clips behind each stretch of the timeline (P.sources).
   Export plays those originals instead of the stitched copy, so the picture is only compressed once.
   Returns false (and the normal path runs) for older posts or if an original clip is gone. */
async function exportFromSources(ranges, nFrames, c2, drawRest, queueSize, check) {
  const src = P.sources;
  if (!Array.isArray(src) || !src.length) return false;
  const files = {};
  for (const x of src) { if (files[x.file]) continue; const f = await Store.getFile(x.file).catch(() => null); if (!f) return false; files[x.file] = f; }
  // split the kept ranges at clip boundaries: [{ si, s, e, sp, acc0 }] in source time
  const runs = []; let acc = 0;
  for (const r of ranges) {
    const [s, e, sp] = r;
    for (let si = 0; si < src.length; si++) {
      const a = Math.max(s, src[si].from), b = Math.min(e, src[si].to);
      if (b - a < 1e-4) continue;
      const last = runs[runs.length - 1];
      const piece = [a - src[si].from, b - src[si].from, sp];
      if (last && last.si === si) last.ranges.push(piece); else runs.push({ si, ranges: [piece], acc0: acc });
      acc += (b - a) / sp;
    }
  }
  if (!runs.length) return false;
  for (let i = 0; i < runs.length; i++) {
    const run = runs[i], sx = src[run.si];
    const k0 = Math.round(run.acc0 * FPS), k1 = i === runs.length - 1 ? nFrames : Math.round(runs[i + 1].acc0 * FPS);
    if (k1 <= k0) continue;
    const url = URL.createObjectURL(files[sx.file]);
    const sv = document.createElement('video'); sv.muted = true; sv.playsInline = true; sv.preload = 'auto'; sv.src = url;
    sv.style.cssText = 'position:fixed;left:0;top:0;width:64px;height:114px;opacity:0.01;pointer-events:none;z-index:-1';
    document.body.appendChild(sv);
    try {
      await new Promise((res, rej) => { sv.onloadeddata = res; sv.onerror = () => rej(new Error('Could not read a clip for export.')); });
      await grabFrames(sv, run.ranges, FPS, k1 - k0, async (k, t) => {
        check();
        const ts = sx.from + t;                 // back to timeline time, for zoom, flip, text and captions
        drawFrame(c2, sv, 'fill', ts);
        drawRest(k0 + k, ts);
      }, queueSize);
    } finally { sv.pause(); sv.remove(); URL.revokeObjectURL(url); }
  }
  return true;
}
/* The finished soundtrack for the kept ranges: cuts joined with tiny fades, speed changes with the
   voice kept natural, muted clips silent, your sounds mixed in. Shared by both renderers. */
async function mixAudio(ranges, progress, noSounds) {
  const file = await Store.getFile(P.id);
  let abuf = null;
  try { abuf = await decodeAudio(file, P.sync); } catch (e) { abuf = null; }
  if (!abuf) return null;
  const sr = abuf.sampleRate, ch = Math.min(2, abuf.numberOfChannels);
  const fade = Math.round(sr * 0.012);
  const srcCh = Array.from({ length: ch }, (_, c) => abuf.getChannelData(c));
  const hc = ranges.map((r, i) => (i < ranges.length - 1 ? Math.round(cutH(r[1], ranges[i + 1][0]) * sr) : 0));
  // each piece (plus a little past its cuts where it's quiet), sped up/slowed down with the voice kept natural
  const pieces = ranges.map(([s0, e0, sp], pi) => {
    const s = Math.min(abuf.length, Math.round(s0 * sr)), e = Math.max(s, Math.min(abuf.length, Math.round(e0 * sr)));
    const pre = pi > 0 ? hc[pi - 1] : 0, post = hc[pi] || 0;
    const a = Math.max(0, s - pre), b = Math.min(abuf.length, e + post);
    const chans = timeStretch(srcCh.map(x => x.subarray(a, b)), sp, sr);
    return { chans, n: Math.round((e - s) / sp), pre: Math.round((s - a) / sp), post: Math.round((b - e) / sp) };
  });
  const totalN = pieces.reduce((t, p) => t + p.n, 0);
  const outCh = Array.from({ length: ch }, () => new Float32Array(totalN));
  let o = 0;
  for (const [pi, p] of pieces.entries()) {
    if (ranges[pi][3]) { o += p.n; continue; }   // muted clip: silent
    const start = o - p.pre, len = p.chans[0].length;
    const fin = p.pre ? Math.max(1, p.pre) : Math.max(1, Math.min(fade, Math.floor(p.n / 4)));
    const fout = p.post ? Math.max(1, p.post) : Math.max(1, Math.min(fade, Math.floor(p.n / 4)));
    for (let c = 0; c < ch; c++) {
      const dst = outCh[c], srcp = p.chans[c];
      for (let k = 0; k < len; k++) {
        const d = start + k; if (d < 0 || d >= totalN) continue;
        dst[d] += srcp[k] * Math.min(1, (k + 1) / fin, (len - k) / fout);
      }
    }
    o += p.n;
  }
  if (!noSounds) { if (progress) progress(0.02, 'Mixing in your sounds…'); await SFX.mixInto(outCh, sr); }
  return { chans: ch === 1 ? [outCh[0], outCh[0]] : outCh, sr, n: totalN };
}
/* opt (Save to my clips): ranges = only these pieces; bare = no text/captions/added sounds;
   keepPics = keep stickers and pictures; keepSounds = keep your added sounds */
async function renderExport(progress, opt = {}) {
  const ranges = opt.ranges || keptRanges();
  const total = ranges.reduce((a, [s, e, sp]) => a + (e - s) / sp, 0);
  progress(0, 'Reading audio…');
  let mix = await mixAudio(ranges, progress, opt.bare && !opt.keepSounds);
  let sr = mix ? mix.sr : 48000; const ch = mix ? 2 : 0;
  const vcfg = await pickVideoCodec();
  let acfg = null;
  if (ch) {
    acfg = { codec: 'mp4a.40.2', sampleRate: sr, numberOfChannels: 2, bitrate: 256000 };
    let ok = await AudioEncoder.isConfigSupported(acfg).catch(() => ({ supported: false }));
    if (!ok.supported) { // fallback: Opus audio in MP4
      acfg = { codec: 'opus', sampleRate: 48000, numberOfChannels: 2, bitrate: 160000 };
      ok = await AudioEncoder.isConfigSupported(acfg).catch(() => ({ supported: false }));
      if (!ok.supported) throw new Error("This browser can't encode audio. Use Google Chrome.");
      if (sr !== 48000) {
        const ab = new AudioBuffer({ length: mix.n, numberOfChannels: 2, sampleRate: sr });
        mix.chans.forEach((x, c) => ab.copyToChannel(x, c));
        const rs = await resampleBuffer(ab, 48000);
        mix = { chans: [rs.getChannelData(0), rs.getChannelData(1)], sr: 48000, n: rs.length }; sr = 48000;
      }
    }
  }
  const muxer = new Mp4Muxer.Muxer({
    target: new Mp4Muxer.ArrayBufferTarget(),
    // no frameRate here: it would make the video track's clock tick in 1/30 s, which TikTok's converter handles badly
    video: { codec: 'avc', width: OUT_W, height: OUT_H },
    // always stereo (mono gets copied to both sides): the most standard audio for TikTok
    audio: ch ? { codec: acfg.codec === 'opus' ? 'opus' : 'aac', numberOfChannels: 2, sampleRate: sr } : undefined,
    fastStart: 'in-memory', firstTimestampBehavior: 'offset',
  });
  let encErr = null;
  if (ch) {
    const ae = new AudioEncoder({ output: (c, m) => muxer.addAudioChunk(c, m), error: (e) => encErr = e });
    ae.configure(acfg);
    const st = mix.chans, totalN = mix.n;
    const CH = 4096;
    for (let i = 0; i < totalN; i += CH) {
      const n = Math.min(CH, totalN - i);
      const data = new Float32Array(n * 2);
      for (let c = 0; c < 2; c++) data.set(st[c].subarray(i, i + n), c * n);
      const ad = new AudioData({ format: 'f32-planar', sampleRate: sr, numberOfFrames: n, numberOfChannels: 2, timestamp: Math.round(i / sr * 1e6), data });
      ae.encode(ad); ad.close();
    }
    await ae.flush(); ae.close();
  }
  if (encErr) throw encErr;

  // ---- video frames
  const ve = new VideoEncoder({ output: (c, m) => muxer.addVideoChunk(c, m), error: (e) => encErr = e });
  ve.configure(vcfg);
  const cv = document.createElement('canvas'); cv.width = OUT_W; cv.height = OUT_H;
  const c2 = cv.getContext('2d');
  c2.imageSmoothingEnabled = true; c2.imageSmoothingQuality = 'high';   // the default ('low') blurs and aliases when footage is resized
  const caps = P.captions.enabled && !opt.bare ? buildCaptions() : [];
  const showOv = (o) => !opt.bare || (opt.keepPics && o.type !== 'text');
  const nFrames = Math.max(1, Math.round(total * FPS));
  const drawRest = (k, t) => {
    for (const o of P.overlays) if (showOv(o) && ovOn(o, t)) drawItem(c2, o, OUT_W, OUT_H, o.type === 'sticker' ? o.start + stickerPhase(o, t, FPS).a : t);
    const cap = caps.find(cc => t >= cc.start && t < cc.end);
    if (cap) drawItem(c2, captionItem(cap), OUT_W, OUT_H);
    const frame = new VideoFrame(cv, { timestamp: Math.round(k * 1e6 / FPS), duration: Math.round(1e6 / FPS) });
    ve.encode(frame, { keyFrame: k % (FPS * 2) === 0 });
    frame.close();
    if (k % 5 === 0) progress(k / nFrames, `Rendering 1080×1920… ${Math.round(k / nFrames * 100)}%`);
  };
  // text posts: draw straight from the original clips (one compression instead of two)
  const fromOriginals = await exportFromSources(ranges, nFrames, c2, drawRest, () => ve.encodeQueueSize, () => { if (exportCancel) throw new Error('cancelled'); if (encErr) throw encErr; });
  if (fromOriginals) {
    await ve.flush(); ve.close();
    if (encErr) throw encErr;
    muxer.finalize();
    return new Blob([muxer.target.buffer], { type: 'video/mp4' });
  }
  const xv = document.createElement('video');
  xv.muted = true; xv.playsInline = true; xv.preload = 'auto'; xv.src = videoUrl;
  await new Promise((res, rej) => { xv.onloadeddata = res; xv.onerror = () => rej(new Error('Could not read the video for export.')); });
  xv.style.cssText = 'position:fixed;left:0;top:0;width:64px;height:114px;opacity:0.01;pointer-events:none;z-index:-1';
  document.body.appendChild(xv);
  try {
    await grabFrames(xv, ranges, FPS, nFrames, async (k, t) => {
      if (exportCancel) throw new Error('cancelled');
      if (encErr) throw encErr;
      drawFrame(c2, xv, P.fit, t);
      drawRest(k, t);
    }, () => ve.encodeQueueSize);
  } finally { xv.pause(); xv.remove(); }
  await ve.flush(); ve.close();
  if (encErr) throw encErr;
  muxer.finalize();
  xv.removeAttribute('src'); xv.load();
  return new Blob([muxer.target.buffer], { type: 'video/mp4' });
}

$('#exportBtn').onclick = async () => {
  if (!P) return;
  if (!canExport()) { toast("This browser can't export video. Open BestTake in Google Chrome."); return; }
  if (keptTotal() < 0.1) { toast('Nothing is kept on the timeline'); return; }
  video.pause();
  exportCancel = false; exportBlob = null;
  const m = $('#exportModal');
  m.classList.remove('hidden');
  $('#exDone').classList.add('hidden'); $('#exErrClose').classList.add('hidden'); $('#exPreview').classList.add('hidden');
  $('#exCancel').classList.remove('hidden');
  $('#exTitle').textContent = 'Exporting'; $('#exBar').style.width = '0%';
  $('#exLabel').textContent = 'Getting ready…';
  exportNative = null; $('#exSave').textContent = 'Save MP4'; $('#exInspect').classList.add('hidden');
  try {
    for (const o of P.overlays) if (o.type === 'image') { const img = loadImg(o.src); if (!img.complete || !img.naturalWidth) await new Promise(r => { img.addEventListener('load', r, { once: true }); setTimeout(r, 3000); }); }
    const prog = (f, label) => { $('#exBar').style.width = Math.round(f * 100) + '%'; $('#exLabel').textContent = label; };
    if (await useNative()) {
      // native: render once from the originals, straight into Downloads
      const d = await Native.getDesk(true);
      const home = (await d.os.homedir()).replace(/\/$/, '');
      const base = P.name.replace(/[^\w\- ]+/g, '').trim() || 'video';
      let out = `${home}/Downloads/${base} - BestTake.mp4`;
      for (let n = 2; await d.fs.exists(out).catch(() => false); n++) out = `${home}/Downloads/${base} - BestTake ${n}.mp4`;
      exportNative = await Native.render(out, prog, () => exportCancel);
      const st = await d.fs.stat(out).catch(() => null);
      exportName = out.split('/').pop();
      $('#exTitle').textContent = 'Saved to your Downloads';
      $('#exLabel').textContent = `${exportName} · ${exportNative.W}×${exportNative.H} · ${exportNative.fps} fps · CRF ${exportNative.crf} · ${st ? (st.size / 1e6).toFixed(1) + ' MB' : ''} · colors match your originals ✓`;
      $('#exBar').style.width = '100%';
      $('#exSave').textContent = 'Show in Finder'; $('#exInspect').classList.remove('hidden');
      $('#exDone').classList.remove('hidden'); $('#exCancel').classList.add('hidden');
      return;
    }
    exportBlob = await renderExport(prog);
    exportName = (P.name.replace(/[^\w\- ]+/g, '').trim() || 'video') + ' - BestTake.mp4';
    $('#exTitle').textContent = 'Your video is ready';
    $('#exLabel').textContent = `${exportName} · ${(exportBlob.size / 1e6).toFixed(1)} MB · ${fmt(keptTotal(), true)}`;
    $('#exBar').style.width = '100%';
    const pv = $('#exPreview'); pv.src = URL.createObjectURL(exportBlob); pv.classList.remove('hidden');
    $('#exDone').classList.remove('hidden'); $('#exCancel').classList.add('hidden');
  } catch (e) {
    $('#exCancel').classList.add('hidden');
    if (String(e.message) === 'cancelled') { m.classList.add('hidden'); return; }
    console.error(e);
    $('#exTitle').textContent = 'Export failed';
    $('#exLabel').textContent = String(e.message || e);
    $('#exErrClose').classList.remove('hidden');
  }
};
$('#exSave').onclick = async () => {
  if (exportNative) { const d = await Native.getDesk(true); if (d) d.shell.showItemInFolder(exportNative.path).catch(() => {}); return; }
  if (!exportBlob) return;
  const dl = await capability('downloads');
  if (dl) {
    try { await dl.save({ filename: exportName, data: exportBlob }); toast('Saved to your Downloads'); }
    catch (e) { if (e && e.code !== 'declined') toast('Could not save: ' + (e.message || e.code)); }
  } else {
    const a = document.createElement('a'); a.href = URL.createObjectURL(exportBlob); a.download = exportName; a.click();
  }
};
const closeExport = () => { const pv = $('#exPreview'); pv.pause(); if (pv.src) URL.revokeObjectURL(pv.src); pv.removeAttribute('src'); $('#exportModal').classList.add('hidden'); };
$('#exClose').onclick = closeExport;
$('#exErrClose').onclick = closeExport;
$('#exCancel').onclick = () => { exportCancel = true; };
$('#exInspect').onclick = () => { if (exportNative) Inspector.open({ originals: exportNative.sources.slice(0, 3).map((s, i, all) => ({ path: s.path, label: all.length > 1 ? `Original ${i + 1}` : 'Original' })), finalPath: exportNative.path }); };
let exportNative = null;
/* Native FFmpeg rendering is used in the Mac app once FFmpeg is set up (Products & settings › Video quality). */
async function useNative() {
  const S = await getSettings();
  if (S.render && S.render.engine === 'browser') return false;
  return Native.ready().catch(() => false);
}

/* =========================================================
   WIRING
   ========================================================= */
$('#projName').addEventListener('change', (e) => { if (P) { P.name = e.target.value.trim() || P.name; scheduleSave(); } });
$('#backBtn').onclick = () => { location.hash = ''; };
$('#procBack').onclick = () => { location.hash = ''; };
function setTranscript(open) {
  $('#workspace').classList.toggle('txc', !open);
  try { localStorage.setItem('bt-tx', open ? '1' : '0'); } catch (e) {}
  requestAnimationFrame(() => { if (P) { draw(); } });
}
$('#txToggle').onclick = () => setTranscript(false);
$('#txOpen').onclick = () => setTranscript(true);
try { if (localStorage.getItem('bt-tx') === '0') $('#workspace').classList.add('txc'); } catch (e) {}
$('#fileInput').onchange = (e) => { handleFiles([...e.target.files]); e.target.value = ''; };
$('#engineFolder').onchange = (e) => { handleFiles([...e.target.files]); e.target.value = ''; };
const drop = $('#drop');
['dragenter', 'dragover'].forEach(ev => document.addEventListener(ev, (e) => { if ($('#home').classList.contains('hidden')) return; e.preventDefault(); drop.classList.add('over'); }));
['dragleave', 'drop'].forEach(ev => document.addEventListener(ev, (e) => { e.preventDefault(); if (ev === 'dragleave' && e.relatedTarget) return; drop.classList.remove('over'); }));
document.addEventListener('drop', async (e) => {
  if ($('#home').classList.contains('hidden')) return;
  const entries = [...(e.dataTransfer.items || [])].map(i => i.webkitGetAsEntry && i.webkitGetAsEntry()).filter(Boolean);
  const plain = [...e.dataTransfer.files];
  let files = plain;
  if (entries.some(en => en.isDirectory)) {
    files = [];
    const walk = async (en) => {
      if (en.isFile) files.push(await new Promise((res, rej) => en.file(res, rej)));
      else if (en.isDirectory) {
        const r = en.createReader(); let batch;
        do { batch = await new Promise((res, rej) => r.readEntries(res, rej)); for (const x of batch) await walk(x); } while (batch.length);
      }
    };
    for (const en of entries) await walk(en);
  }
  if (files.length) handleFiles(files);
});
function handleFiles(files) {
  const eng = files.filter(f => f.name === ENGINE_FILES.wasm.name || f.name === ENGINE_FILES.data.name);
  const vids = files.filter(f => !eng.includes(f) && (/^video\//.test(f.type) || /\.(mov|mp4|m4v)$/i.test(f.name)));
  if (eng.length) installEngine(eng);
  if (vids.length) importFiles(vids);
  else if (!eng.length) toast('Drop video files (.mov or .mp4)');
}
async function installEngine(files) {
  const st = $('#engineSetupStatus');
  const w = files.find(f => f.name === ENGINE_FILES.wasm.name), d = files.find(f => f.name === ENGINE_FILES.data.name);
  if (!w || !d) { st.textContent = 'That folder is missing a file. Drop the whole unzipped folder.'; return; }
  if (w.size !== ENGINE_FILES.wasm.size || d.size !== ENGINE_FILES.data.size) { st.textContent = "Those files don't match the engine version BestTake uses. Use the download link above."; return; }
  st.textContent = 'Saving the speech engine…';
  await Store.putFile(ENGINE_FILES.wasm.key, w);
  await Store.putFile(ENGINE_FILES.data.key, d);
  await checkEngine();
  toast('Speech engine is set up');
  Speech.preload();
  for (const p of projects.values()) if (p.status === 'needs-engine') { p.status = 'queued'; queue.push(p.id); }
  refreshProjects(); runQueue();
}
function renderEngineSetup() {
  $('#engineSetup').classList.toggle('hidden', engineInstalled);
}
if (!canExport()) $('#browserWarn').classList.remove('hidden');

/* =========================================================
   REVIEW PIPELINE: review → approve → export all → TikTok drafts
   ========================================================= */
const ICON_BAG = '<svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M6 7h12l-1 13H7L6 7z"/><path d="M9 7a3 3 0 0 1 6 0"/></svg>';
const ICON_WARN = '<svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 8v5M12 16.5v.5"/><path d="M10.3 3.9 2.4 18a2 2 0 0 0 1.7 3h15.8a2 2 0 0 0 1.7-3L13.7 3.9a2 2 0 0 0-3.4 0z"/></svg>';
const SETTINGS_DEFAULT = {
  products: [],
  contentDir: '~/Library/Mobile Documents/com~apple~CloudDocs/Content',
  uploader: '~/tiktok-draft-uploader/run.sh',
  linkNames: ['Shop now', 'Tap to shop', 'Get yours here', 'Grab it here', 'Shop the deal', 'Limited time deal', 'My daily go-to', 'What I use every day'],
};
let settingsCache = null;
async function getSettings() {
  if (settingsCache) return settingsCache;
  const v = await Store.getFile('__settings');
  settingsCache = Object.assign({}, SETTINGS_DEFAULT, (v && typeof v === 'object' && !(v instanceof Blob)) ? v : {});
  return settingsCache;
}
async function saveSettings() { await Store.putFile('__settings', JSON.parse(JSON.stringify(settingsCache))); }

function stageOf(p) {
  if (p.status !== 'ready') return 'editing';
  const r = p.review || {};
  if (r.exported) return 'exported';
  if (r.approved) return 'approved';
  return 'review';
}
const productOf = (p, prods) => { const k = p.review && p.review.productKey; return k ? (prods || []).find(x => x.key === k) || null : null; };
function parseTags(t) {
  const out = [];
  for (const raw of String(t || '').split(/[\s,]+/)) {
    const w = raw.replace(/^#+/, '').replace(/[^\p{L}\p{N}_]/gu, '');
    if (w && !out.some(x => x.toLowerCase() === '#' + w.toLowerCase())) out.push('#' + w);
  }
  return out;
}
function keptText(p) {
  const segs = (p.segments || []).filter(s => s.keep);
  return (p.words || []).filter(w => !w.auto && segs.some(s => w.start >= s.start - 0.05 && w.end <= s.end + 0.05)).map(w => w.w).join(' ');
}
// the caption the uploader types: your caption, then the product's usual tags and campaign tags it doesn't already have
// every video for a brand gets that brand's required hashtags (e.g. #drglassskin)
function brandTagsFor(prod) {
  if (!prod || !prod.brand) return [];
  const bt = (settingsCache && settingsCache.brandTags) || {};
  const k = Object.keys(bt).find(b => b.toLowerCase() === prod.brand.toLowerCase());
  return k ? parseTags(bt[k]) : [];
}
function fullCaption(p, prod) {
  const r = p.review || {};
  let cap = (r.caption || '').trim();
  const have = new Set((cap.match(/#[\p{L}\p{N}_]+/gu) || []).map(t => t.toLowerCase()));
  const add = [...parseTags(r.tags), ...brandTagsFor(prod), ...parseTags(prod && prod.tags)].filter(t => !have.has(t.toLowerCase()) && have.add(t.toLowerCase()));
  return (cap + (add.length ? (cap ? ' ' : '') + add.join(' ') : '')).trim();
}

async function aiCaption(p, prod) {
  const sample = await capability('sample');
  if (!sample) throw new Error('Claude is not available here');
  const said = keptText(p).slice(0, 6000);
  if (!said) throw new Error('This video has no transcript to write from');
  const prompt = `Write a TikTok caption for a TikTok Shop affiliate video by @ms.lia_love (beauty, wellness and supplements creator). Her voice: casual, lowercase, a little playful, short.

Product linked in the video: ${prod ? prod.name : 'not chosen yet'}.
What she says in the video:
"""${said}"""

Rules (TikTok Shop, non-negotiable):
- Personal experience only ("for me", "i noticed"). No medical, weight-loss or curative claims, no results promises.
- The only call to action is TikTok-native: the orange cart / the linked product. Never "link in bio", DMs, websites or any off-platform CTA.
- Under 150 characters before the hashtags. At most 2 emoji.
- End with 3 to 5 relevant hashtags.

Reply with only JSON: {"caption":"..."}`;
  const out = await sample.json(prompt, { modelTier: 'complex' });
  const c = out && typeof out.caption === 'string' ? out.caption.trim() : '';
  if (!c) throw new Error('No caption came back');
  return c.slice(0, 2000);
}

/* The searchable product picker (search by name, brand or product ID, paste a TikTok Shop link, recent & most used
   on top). Shared by Post details and the home screen's "Set product" for many videos, so both work the same.
   o: { value: () => key, onPick: (key) => void, placeholder, noneOption: 'No product' label to offer a "none" row, onAdded } */
function productPicker(o) {
  const S = settingsCache || SETTINGS_DEFAULT;
  const mk = (tag, cls, text) => { const e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; };
  const cur = () => (o.value ? o.value() : '') || '';
  const pbtn = mk('button', 'prpick'); pbtn.type = 'button'; pbtn.id = 'pp' + uid();
  const pop = mk('div', 'prpop hidden');
  const pq = mk('input', 'prpop-q'); pq.placeholder = 'Search, or paste a TikTok Shop link…'; pq.type = 'search';
  const plist = mk('div', 'prpop-list');
  pop.append(pq, plist);
  const labelPick = () => {
    const pr = S.products.find(x => x.key === cur());
    pbtn.textContent = '';
    if (pr) { pbtn.append(mk('span', 'prpick-n', pr.name), mk('span', 'prpick-b', pr.brand)); }
    else pbtn.append(mk('span', 'prpick-n muted', o.placeholder || (S.products.length ? 'Pick a product…' : 'No products yet')));
    pbtn.append(mk('span', 'prpick-c', '▾'));
  };
  const choose = (v) => {
    closePop(); o.onPick(v); labelPick();
    if (!v || v === '__none') return;
    const u = S.productUse = S.productUse || {}; const e = u[v] = u[v] || { n: 0, last: 0 }; e.n++; e.last = Date.now();
    saveSettings();
  };
  // recent + frequent: score = how often you pick it, weighted toward what you picked lately
  // also counts the videos you already set to each product, so it's useful from day one
  let fromVids = null;
  const vidUse = () => { if (fromVids) return fromVids; fromVids = {}; try { for (const v of projects.values()) { const k = v.review && v.review.productKey; if (!k || v.demo) continue; const e = fromVids[k] = fromVids[k] || { n: 0, last: 0 }; e.n++; e.last = Math.max(e.last, v.created || 0); } } catch (er) {} return fromVids; };
  const useScore = (pr) => { const a = (S.productUse || {})[pr.key], b = vidUse()[pr.key]; if (!a && !b) return 0; const e = { n: (a ? a.n : 0) + (b ? b.n : 0), last: Math.max(a ? a.last : 0, b ? b.last : 0) }; const days = (Date.now() - e.last) / 864e5; return e.n * Math.pow(0.5, days / 14) + (days < 1 ? 3 : days < 3 ? 1 : 0); };
  let hi = 0, shown = [];
  let drawList = () => {
    if (typeof Showcase !== 'undefined' && Showcase.isLink(pq.value)) { drawLink(); return; }
    const q = pq.value.trim().toLowerCase().split(/\s+/).filter(Boolean);
    const all = S.products.slice().sort((a, b) => (a.key === cur() ? -1 : b.key === cur() ? 1 : 0) || (a.showcase?.gone ? 1 : 0) - (b.showcase?.gone ? 1 : 0) || (a.brand || '').localeCompare(b.brand || '') || a.name.localeCompare(b.name));
    shown = all.filter(pr => { const hay = `${pr.name} ${pr.brand} ${pr.showcase?.title || ''} ${pr.tags || ''}`.toLowerCase(); return q.every(w => hay.includes(w) || (w.length >= 4 && /^\d+$/.test(w) && String(pr.id || '').includes(w))); }).slice(0, 80);
    plist.innerHTML = ''; hi = Math.min(hi, Math.max(0, shown.length - 1));
    let lastB = null;
    if (q.length) shown.sort((a, b) => useScore(b) - useScore(a));
    else {
      const top = S.products.filter(pr => useScore(pr) > 0.05 && !pr.showcase?.gone).sort((a, b) => useScore(b) - useScore(a)).slice(0, 6);
      const rest = all.filter(pr => !top.includes(pr) && pr.key !== cur());
      const curP = S.products.find(x => x.key === cur());
      shown = [...(curP && !top.includes(curP) ? [curP] : []), ...top, ...rest].slice(0, 120);
      shown._top = (curP && !top.includes(curP) ? 1 : 0) + top.length;
    }
    shown.forEach((pr, i) => {
      if (!q.length) {
        if (i === 0 && shown._top) { plist.append(mk('div', 'prpop-h', 'Recent & most used')); lastB = '\u0000'; }
        else if (i >= (shown._top || 0) && pr.brand !== lastB) { plist.append(mk('div', 'prpop-h', pr.brand)); lastB = pr.brand; }
      }
      const it = mk('button', 'prpop-it' + (i === hi ? ' hi' : '') + (pr.key === cur() ? ' on' : '')); it.type = 'button';
      const sc = pr.showcase || {};
      const body = mk('div', 'prpop-body');
      const top = mk('div', 'prpop-n', pr.name);
      const sub = [pr.shop || (q.length ? pr.brand : null), sc.price != null ? '$' + Number(sc.price).toFixed(2) : null, sc.bps != null ? Math.round(sc.bps / 100) + '% comm' : null, pr.showcase ? (sc.gone ? 'not in showcase' : sc.inStock === false ? 'out of stock' : null) : null, pr.id ? '…' + String(pr.id).slice(-4) : 'no ID'].filter(Boolean).join(' · ');
      body.append(top); if (sub) body.append(mk('div', 'prpop-s', sub));
      it.append(body);
      if (pr.id) { const ln = document.createElement('a'); ln.className = 'prpop-open'; ln.href = 'https://www.tiktok.com/shop/pdp/' + String(pr.id).replace(/\D/g, ''); ln.target = '_blank'; ln.rel = 'noopener'; ln.textContent = '↗'; ln.title = 'Open on TikTok Shop to check the shop'; ln.onclick = (e) => e.stopPropagation(); ln.onmousedown = (e) => e.preventDefault(); it.append(ln); }
      if (pr.showcase && pr.showcase.title) it.title = pr.showcase.title;
      it.onmousedown = (e) => e.preventDefault();
      it.onclick = () => choose(pr.key);
      plist.append(it);
    });
    if (!shown.length) plist.append(mk('div', 'prpop-e muted small', 'No match'));
    const add = mk('button', 'prpop-it prpop-add', '+ Add a new product…'); add.type = 'button';
    add.onclick = () => { closePop(); openProducts(false, true); };
    plist.append(add);
    if (typeof Showcase !== 'undefined') {
      const syn = mk('button', 'prpop-it prpop-add', S.showcaseSyncedAt ? '↻ Sync TikTok showcase' : '↻ Pull in my TikTok showcase'); syn.type = 'button';
      syn.onclick = () => { closePop(); Showcase.sync(); };
      plist.append(syn);
    }
  };
  // a pasted TikTok Shop link: find that product, or add it from the link
  const drawLink = () => {
    shown = []; plist.innerHTML = '';
    const raw = pq.value.trim();
    const quick = (raw.match(/\/(\d{15,22})(?:[\/?#]|$)/) || raw.match(/^(\d{15,22})$/) || [])[1];
    const hit = quick && S.products.find(p => String(p.id) === quick);
    const it = mk('button', 'prpop-it hi'); it.type = 'button';
    const body = mk('div', 'prpop-body');
    body.append(mk('div', 'prpop-n', hit ? hit.name : 'Use the product in this link'), mk('div', 'prpop-s', hit ? `${hit.brand} · already in your products · …${String(hit.id).slice(-4)}` : quick ? `Product …${quick.slice(-4)} · adds it to your products` : 'Finds the product number in the link'));
    it.append(body);
    const go = async () => {
      if (hit) { choose(hit.key); return; }
      it.disabled = true; body.firstChild.textContent = 'Reading the link…';
      try {
        const { pr, added } = await Showcase.addFromLink(raw);
        if (o.onAdded) o.onAdded(); choose(pr.key); toast(added ? `Added ${pr.name} (${pr.brand}). Fix its name or brand in Products & settings if needed.` : `Picked ${pr.name}`, 5000);
      } catch (e) { it.disabled = false; body.firstChild.textContent = 'Use the product in this link'; body.lastChild.textContent = e.message || String(e); body.lastChild.style.whiteSpace = 'normal'; }
    };
    it.onmousedown = (e) => e.preventDefault(); it.onclick = go;
    shown.push({ key: null, _go: go });
    plist.append(it);
  };
  const onDoc = (e) => { if (!pop.contains(e.target) && e.target !== pbtn && !pbtn.contains(e.target)) closePop(); };
  function closePop() { pop.classList.add('hidden'); document.removeEventListener('pointerdown', onDoc, true); }
  const openPop = () => { fromVids = null; pq.value = ''; hi = 0; pop.classList.remove('hidden'); drawList(); document.addEventListener('pointerdown', onDoc, true); setTimeout(() => pq.focus({ preventScroll: true }), 0); };
  pbtn.onclick = () => pop.classList.contains('hidden') ? openPop() : closePop();
  pq.oninput = () => { hi = 0; drawList(); };
  pq.onkeydown = (e) => {
    e.stopPropagation();
    if (e.key === 'ArrowDown') { e.preventDefault(); hi = Math.min(shown.length - 1, hi + 1); drawList(); plist.querySelector('.hi')?.scrollIntoView({ block: 'nearest' }); }
    else if (e.key === 'ArrowUp') { e.preventDefault(); hi = Math.max(0, hi - 1); drawList(); plist.querySelector('.hi')?.scrollIntoView({ block: 'nearest' }); }
    else if (e.key === 'Enter') { e.preventDefault(); if (shown[hi]) shown[hi]._go ? shown[hi]._go() : choose(shown[hi].key); }
    else if (e.key === 'Escape') { e.preventDefault(); closePop(); pbtn.focus(); }
  };
  labelPick();
  if (o.noneOption) {   // a "no product" row at the top of the list
    const base = drawList;
    drawList = function () { base(); if (pq.value.trim() || (typeof Showcase !== 'undefined' && Showcase.isLink(pq.value))) return; const nb = mk('button', 'prpop-it'); nb.type = 'button'; nb.append(mk('div', 'prpop-n muted', o.noneOption)); nb.onmousedown = (e) => e.preventDefault(); nb.onclick = () => choose('__none'); plist.prepend(nb); };
  }
  const pwrap = mk('div', 'prpick-wrap'); pwrap.append(pbtn, pop);
  return { el: pwrap, button: pbtn, refresh: labelPick, open: openPop, close: closePop };
}

/* ---------- post details form (cards, editor panel, approve popup) ---------- */
const quickOpen = new Set();
function detailsForm(p, opts = {}) {
  const S = settingsCache || SETTINGS_DEFAULT;
  p.review = p.review || {};
  const r = p.review;
  const mk = (tag, cls, text) => { const e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; };
  const wrap = mk('div', 'dform' + (opts.compact ? ' compact' : ''));
  wrap.onclick = (e) => e.stopPropagation();
  wrap.onkeydown = (e) => e.stopPropagation();
  const uidf = 'f' + uid();
  const field = (label, forId) => { const f = mk('div', 'field'); const l = mk('label', 'eyebrow', label); l.htmlFor = forId; f.append(l); return f; };
  // amber "not filled in" line under a field (warnings only, nothing is blocked)
  const warnOf = (f) => { const w = mk('div', 'fwarn hidden'); f.append(w); return (msg) => { w.textContent = msg ? '⚠ ' + msg : ''; w.classList.toggle('hidden', !msg); f.classList.toggle('has-warn', !!msg); }; };
  let saveT = 0;
  // also refresh the TikTok view on the player right away (button name, caption, product)
  const save = () => { if (p === P && typeof TTV !== 'undefined') TTV.update(); clearTimeout(saveT); saveT = setTimeout(async () => { await Store.putProject(p); opts.onChange && opts.onChange(); }, 300); };

  // product
  const fP = field('PRODUCT', uidf + 'p');
  const sel = mk('select'); sel.id = uidf + 'p';
  const info = mk('div', 'muted small');
  const fillProducts = () => {
    sel.innerHTML = '';
    const o0 = mk('option', null, S.products.length ? 'Pick a product…' : 'No products yet'); o0.value = ''; sel.append(o0);
    for (const pr of S.products) { const o = mk('option', null, `${pr.name} (${pr.brand})`); o.value = pr.key; sel.append(o); }
    const on = mk('option', null, '+ Add a new product…'); on.value = '__new'; sel.append(on);
    sel.value = r.productKey && S.products.some(x => x.key === r.productKey) ? r.productKey : '';
  };
  const showInfo = () => { const pr = productOf(p, S.products); info.textContent = pr ? `ID ${pr.id || 'missing'}${pr.shop ? ' · ' + pr.shop : ''} · exports to ${pr.brand}/Approved` : ''; };
  fillProducts(); showInfo();
  // searchable picker on top of the select (the select stays the source of truth)
  sel.classList.add('prsel-hidden'); sel.tabIndex = -1;
  const picker = productPicker({ value: () => sel.value, onPick: (v) => { sel.value = v; sel.dispatchEvent(new Event('change')); }, onAdded: () => fillProducts() });
  const pbtn = picker.button, labelPick = picker.refresh;
  labelPick();
  const pwrap = picker.el; pwrap.append(sel);
  fP.querySelector('label').htmlFor = pbtn.id;
  fP.append(pwrap, info);
  const wP = warnOf(fP); const chkP = () => wP(productOf(p, S.products) ? '' : 'No product picked');

  // button name: whatever you type wins; pick from your Trakr button copy; empty = the default
  const fL = field('BUTTON NAME', uidf + 'l');
  const lrow = mk('div', 'btnname-row');
  const lin = mk('input'); lin.id = uidf + 'l'; lin.maxLength = 30;
  const lpick = mk('button', 'btn sm', 'From Trakr'); lpick.type = 'button'; lpick.title = 'Pick from your Trakr button copy';
  const lclear = mk('button', 'btnname-x', '×'); lclear.type = 'button'; lclear.title = 'Clear (use the default)'; lclear.setAttribute('aria-label', 'Clear button name');
  const lfoot = mk('div', 'btnname-foot');
  const lwarn = mk('span', 'btnname-warn'); const lcount = mk('span', 'muted small');
  lfoot.append(lwarn, mk('span', 'spacer'), lcount);
  const defName = () => { const pr = productOf(p, S.products); return pr ? (pr.linkName || pr.name).slice(0, 30) : ''; };
  const showLink = () => {
    const v = (r.linkName || '').trim();
    lin.value = r.linkName || '';
    lin.placeholder = defName() ? `Default: ${defName()}` : 'Type button text or pick from Trakr';
    lwarn.textContent = v ? '' : `⚠ No button name${defName() ? ' · it’ll use “' + defName() + '”' : ''}`; fL.classList.toggle('has-warn', !v);
    lclear.classList.toggle('hidden', !v);
    lcount.textContent = `${v.length} / 30`;
  };
  const fillLinks = showLink;
  showLink();
  lin.oninput = () => { r.linkName = lin.value.slice(0, 30); r.linkPicked = true; showLink(); save(); };
  lclear.onclick = () => { r.linkName = ''; r.linkPicked = true; showLink(); save(); lin.focus(); };
  lpick.onclick = () => {
    const pr = productOf(p, S.products);
    Trakr.picker(lpick, { kind: 'button', brand: pr && pr.brand, title: 'Button text from Trakr', onPick: (it) => { r.linkName = it.copyText.trim().slice(0, 30); r.linkPicked = true; showLink(); save(); } });
  };
  const lbox = mk('div', 'btnname-box'); lbox.append(lin, lclear);   // the × sits inside the box, on the right
  lrow.append(lbox, lpick);
  fL.append(lrow, lfoot);

  sel.onchange = () => {
    if (sel.value === '__new') { sel.value = r.productKey || ''; openProducts(false, true); return; }
    r.productKey = sel.value || null;
    if (!r.linkPicked) r.linkName = '';
    showInfo(); fillLinks(); chkP(); save();
  };

  // caption
  const fC = field('CAPTION', uidf + 'c');
  const ta = mk('textarea'); ta.id = uidf + 'c'; ta.rows = opts.compact ? 3 : 4;
  ta.placeholder = 'Leave blank and one gets written from what you said';
  ta.value = r.caption || '';
  const src = mk('span', 'muted small', r.caption && r.captionSource === 'ai' ? 'Written by AI, edit freely' : '');
  ta.oninput = () => { r.caption = ta.value; r.captionSource = ta.value.trim() ? 'you' : null; src.textContent = ''; save(); };
  const wb = mk('button', 'btn sm', 'Write from transcript'); wb.type = 'button';
  wb.onclick = async () => {
    wb.disabled = true; wb.textContent = 'Writing…';
    try { ta.value = r.caption = await aiCaption(p, productOf(p, S.products)); r.captionSource = 'ai'; src.textContent = 'Written by AI, edit freely'; save(); }
    catch (e) { toast("Couldn't write a caption: " + (e.message || e)); }
    wb.disabled = false; wb.textContent = 'Write from transcript';
  };
  const tb = mk('button', 'btn sm', 'From Trakr'); tb.type = 'button'; tb.title = 'Pick a caption from your Trakr Copy Vault';
  tb.onclick = () => { const pr = productOf(p, S.products); Trakr.picker(tb, { kind: 'caption', brand: pr && pr.brand, title: 'Captions from Trakr', onPick: (it) => { ta.value = r.caption = it.copyText.trim(); r.captionSource = 'you'; src.textContent = ''; save(); } }); };
  const row = mk('div', 'row-btns'); row.append(wb, tb, src);
  fC.append(ta, row);
  const wC = warnOf(fC); const chkC = () => wC((r.caption || '').trim() ? '' : 'No caption yet · type one or pick From Trakr');
  chkC(); ta.addEventListener('input', chkC); wb.addEventListener('click', () => setTimeout(chkC, 50)); tb.addEventListener('click', () => { const t = setInterval(chkC, 400); setTimeout(() => clearInterval(t), 60000); });

  // sound to add in TikTok when posting (BestTake can't download TikTok sounds, so it's a note)
  const fS = field('SOUND TO ADD IN TIKTOK', uidf + 's');
  const srow = mk('div', 'row-btns');
  const si = mk('input'); si.id = uidf + 's'; si.placeholder = 'e.g. Dance For You x Kiss it Better · bry'; si.style.flex = '1';
  si.value = (r.soundNote && r.soundNote.name) || '';
  si.oninput = () => { r.soundNote = si.value.trim() ? { ...(r.soundNote || {}), name: si.value } : null; chkS(); save(); };
  srow.append(si);
  // ▾ pick from your saved sounds (you can still type any sound)
  if (window.tpSounds) {
    const dd = mk('button', 'btn sm', '▾'); dd.type = 'button'; dd.title = 'Pick from your sounds'; dd.setAttribute('aria-label', 'Pick from your sounds'); dd.setAttribute('aria-haspopup', 'listbox');
    dd.onclick = (e) => {
      e.stopPropagation();
      const old = $('#sndPop'); if (old) { old.remove(); return; }
      const { list, last, note, mark } = window.tpSounds();
      const pop = mk('div', 'sndpop'); pop.id = 'sndPop'; pop.setAttribute('role', 'listbox'); pop.setAttribute('aria-label', 'Your sounds');
      const ago = (ts) => { if (!ts) return 'not used yet'; const d = Math.floor((Date.now() - ts) / 864e5); return d <= 0 ? 'used today' : d === 1 ? 'used yesterday' : `used ${d} days ago`; };
      const sorted = [...list].sort((x, y) => (last[x.id] || 0) - (last[y.id] || 0));   // longest-unused first
      for (const s of sorted) {
        const b = mk('button', 'sndopt' + (r.soundNote && r.soundNote.name === s.name ? ' on' : '')); b.type = 'button'; b.setAttribute('role', 'option');
        b.append(mk('span', 'sndn', s.name), mk('span', 'sndm', [s.note, ago(last[s.id])].filter(Boolean).join(' · ')));
        b.onclick = () => { r.soundNote = note(s.id); si.value = s.name; mark(s.id); pop.remove(); chkS(); save(); };
        pop.append(b);
      }
      document.body.append(pop);
      const rc = srow.getBoundingClientRect();
      pop.style.left = Math.max(8, Math.min(innerWidth - 348, rc.left)) + 'px';
      const below = rc.bottom + 4, h = Math.min(360, pop.scrollHeight);
      pop.style.top = (below + h > innerHeight - 8 ? Math.max(8, rc.top - h - 4) : below) + 'px';
      const off = (ev) => { if (!pop.contains(ev.target) && ev.target !== dd) { pop.remove(); document.removeEventListener('pointerdown', off, true); } };
      document.addEventListener('pointerdown', off, true);
      pop.addEventListener('keydown', (ev) => { if (ev.key === 'Escape') { pop.remove(); dd.focus(); } });
      const first = pop.querySelector('.sndopt'); if (first) first.focus();
    };
    srow.append(dd);
  }
  const slink = r.soundNote && (r.soundNote.url || r.soundNote.video);
  if (slink && /^https:\/\//.test(slink)) { const a = mk('a', 'btn sm', '↗'); a.href = slink; a.target = '_blank'; a.rel = 'noopener'; a.title = r.soundNote.url ? 'Open the sound on TikTok' : 'Open the video that used it'; srow.append(a); }
  fS.append(srow, mk('div', 'muted small', 'In TikTok: tap Add sound → Favorites → this one, before you post.'));
  const wS = warnOf(fS); function chkS() { wS(r.soundNote && (r.soundNote.name || '').trim() ? '' : 'No sound picked'); } chkS();

  // campaign tags
  const fT = field('CAMPAIGN HASHTAGS', uidf + 't');
  const ti = mk('input'); ti.id = uidf + 't'; ti.placeholder = '#campaigntag #another';
  ti.value = parseTags(r.tags).join(' ');
  ti.oninput = () => { r.tags = ti.value; chkT(); save(); };
  ti.onblur = () => { r.tags = parseTags(ti.value).join(' '); ti.value = r.tags; save(); };
  const tagNote = mk('div', 'muted small');
  const noteTags = () => { const pr = productOf(p, S.products); const b = brandTagsFor(pr); tagNote.textContent = (b.length ? `${pr.brand} always gets ${b.join(' ')}. ` : '') + "The product's usual hashtags get added too."; };
  noteTags(); sel.addEventListener('change', noteTags);
  fT.append(ti, tagNote);
  const wT = warnOf(fT); function chkT() { wT(parseTags(r.tags).length ? '' : 'No campaign hashtags (only the product’s usual ones go on)'); } chkT();
  chkP();

  // text posts: clips that still have their own sound (could be music from another video)
  const mW = mk('div', 'mutewarn hidden');
  if (r.framework) wrap.append(mW);
  wrap._muteCheck = () => {
    if (!r.framework) return;
    const loud = p.videoMuted ? [] : (p.segments || []).filter(sg => sg.keep !== false && !sg.muted && hasSound(p, sg));
    mW.classList.toggle('hidden', !loud.length);
    if (!loud.length) return;
    const names = loud.map(sg => String(sg.text || 'clip').split(' · ')[0]);
    mW.innerHTML = '';
    mW.append(mk('div', null, `⚠ ${loud.length === 1 ? '1 clip still has its sound' : loud.length + ' clips still have their sound'}: ${names.join(', ')}. It could be music from another video.`));
    const b = mk('button', 'btn sm', 'Mute all clip sound'); b.type = 'button';
    b.onclick = () => { if (p !== P) { p.videoMuted = true; save(); wrap._muteCheck(); return; } pushHistory(); P.videoMuted = true; afterChange(); Player.remix(); toast('Clip sound off (sounds you add in TikTok still play)'); };
    mW.append(b);
  };
  wrap._muteCheck();

  wrap.append(fP, fL, fC, fS, fT);
  return wrap;
}
function hasSound(p, sg) {
  const wf = p.waveform; if (!wf || !wf.length) return true;   // no waveform: assume it has sound
  let pk = 0; for (let k = Math.floor(sg.start * 50); k <= Math.floor(sg.end * 50) && k < wf.length; k++) pk = Math.max(pk, wf[k]);
  return pk > 0.04;
}
// muting a clip on the timeline updates the warning in Post details
{ const _ra = renderAll; renderAll = function () { const out = _ra.apply(this, arguments); const f = document.querySelector('#edDetails .dform'); if (f && f._muteCheck) f._muteCheck(); return out; }; }
async function quickApprove(p) {
  const S = await getSettings();
  const pr = productOf(p, S.products);
  if (!pr) { quickOpen.add(p.id); refreshProjects(); toast('Pick a product first'); return; }
  if (!pr.id) { toast(`${pr.name} has no product ID yet. Add it under Products & settings.`); return; }
  p.review.approved = true; p.review.approvedAt = Date.now();
  await learnFrom(p).catch((e) => console.warn('learning skipped', e));
  quickOpen.delete(p.id);
  await Store.putProject(p);
  refreshProjects();
  toast('Approved. Export the batch when you’re ready.');
}
function renderEditorDetails() {
  const box = $('#edDetails'); if (!box || !P) return;
  const p = P;
  const st = $('#edDetailsState');
  const mark = () => { const pr = productOf(p, (settingsCache || SETTINGS_DEFAULT).products); st.textContent = p.review && p.review.approved ? 'Approved' : (pr ? 'Ready' : 'Needs product'); st.style.color = p.review && p.review.approved ? '#7FE0B5' : (pr ? '' : '#FFC27A'); };
  box.replaceChildren(detailsForm(p, { onChange: mark }));
  mark();
  $('#approveBtn').textContent = '';
  $('#approveBtn').insertAdjacentHTML('afterbegin', '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M5 12l5 5L20 7"/></svg>');
  $('#approveBtn').append(document.createTextNode(p.review && p.review.approved ? ' Approved' : ' Approve'));
  paintApproveExit();
}
/* the next video waiting for review (oldest first), so she can approve a whole batch without going home */
function nextReview(exceptId) {
  return [...projects.values()].filter(x => !x.demo && x.id !== exceptId && stageOf(x) === 'review').sort((a, b) => a.created - b.created)[0] || null;
}
function paintApproveExit() {
  const b = $('#approveExitBtn'); if (!b || !P) return;
  const n = [...projects.values()].filter(x => !x.demo && x.id !== P.id && stageOf(x) === 'review').length;
  b.textContent = n ? `Approve & next (${n})` : 'Approve & exit';
  b.title = (n ? `Approve this one and open the next video waiting for review (${n} left)` : 'Approve and go back to your videos') + ' (⌘↩)';
  const h = $('#approveHomeBtn'); if (h) h.classList.toggle('hidden', !n);   // when there's a next one, also offer a plain "approve & go home"
}
$('#approveHomeBtn').onclick = async () => {
  if (!P) return;
  const p = P;
  if (!(p.review && p.review.approved)) {
    const pr = productOf(p, (await getSettings()).products);
    if (!pr) { $('#edDetailsBox').open = true; toast('Pick a product in Post details first'); return; }
    await quickApprove(p);
    if (!(p.review && p.review.approved)) return;
  }
  location.hash = ''; toast('Approved ✓ It’s in Approved, ready to export.');
};
$('#approveExitBtn').onclick = async () => {
  if (!P) return;
  const p = P;
  if (!(p.review && p.review.approved)) {
    const pr = productOf(p, (await getSettings()).products);
    if (!pr) { $('#edDetailsBox').open = true; toast('Pick a product in Post details first'); return; }
    await quickApprove(p);
    if (!(p.review && p.review.approved)) return;
  }
  const next = nextReview(p.id);
  if (next) { const left = [...projects.values()].filter(x => !x.demo && stageOf(x) === 'review').length; location.hash = '#' + next.id; toast(`Approved ✓ ${left === 1 ? 'Last one to review' : `${left} left to review`}`); }
  else { location.hash = ''; toast('All approved ✓ Export the batch when you’re ready.'); }
};
$('#approveBtn').onclick = async () => {
  if (!P) return;
  if (P.review && P.review.approved) { toast('Already approved. It’s waiting in Approved on the home screen.'); return; }
  const pr = productOf(P, (await getSettings()).products);
  if (!pr) { $('#edDetailsBox').open = true; toast('Pick a product in Post details first'); return; }
  await quickApprove(P); renderEditorDetails();
};
function openApprove(id) { const p = projects.get(id); if (!p) return; quickOpen.add(id); location.hash = ''; refreshProjects(); }

/* ---------- learning from her tweaks ----------
   When she approves a video, compare her final cut with what the AI cut (p.baseline) and keep
   the differences per video. New videos then get: her usual edge trims, her usual speed/captions,
   and Claude sees examples of lines she restored or cut. */
const segText = (p, a, b) => (p.words || []).filter(w => !w.auto && (w.start + w.end) / 2 >= a && (w.start + w.end) / 2 < b).map(w => w.w).join(' ').trim();
async function learnFrom(p) {
  const S = await getSettings();
  if (S.learnOff) return;
  if (p.kind === 'textpost') return tpLearnFrom(p, S);
  if (!p.baseline || !p.baseline.length) return;
  const base = p.baseline, fin = p.segments || [];
  const at = (segs, t) => segs.find(x => t >= x.start && t < x.end);
  const lesson = { at: Date.now(), restored: [], cut: [], dStart: [], dEnd: [] };
  const dur = p.duration || (fin.length ? fin[fin.length - 1].end : 0);
  for (const f of fin) {
    const mid = (f.start + f.end) / 2, b = at(base, mid);
    if (!b) continue;
    const text = segText(p, f.start, f.end);
    if (f.keep && !b.keep && text && text.split(' ').length >= 2) lesson.restored.push({ reason: b.reason || 'cut', text: text.slice(0, 140) });
    if (!f.keep && b.keep && text) lesson.cut.push({ where: mid < dur * 0.15 ? 'start' : mid > dur * 0.85 ? 'end' : 'middle', text: text.slice(0, 140) });
    if (f.keep && b.keep) {
      const ov = Math.min(f.end, b.end) - Math.max(f.start, b.start);
      if (ov > 0.5 * (b.end - b.start)) {
        if (Math.abs(f.start - b.start) < 1) lesson.dStart.push(+(f.start - b.start).toFixed(3));
        if (Math.abs(f.end - b.end) < 1) lesson.dEnd.push(+(f.end - b.end).toFixed(3));
      }
    }
  }
  const speeds = fin.filter(x => x.keep).map(x => x.speed > 0 ? x.speed : 1);
  lesson.speed = speeds.length ? speeds.sort((a, b) => a - b)[Math.floor(speeds.length / 2)] : 1;
  lesson.captions = !!(p.captions && p.captions.enabled);
  S.learn = S.learn || { byProject: {} };
  S.learn.byProject[p.id] = lesson;
  const ids = Object.keys(S.learn.byProject).sort((a, b) => S.learn.byProject[b].at - S.learn.byProject[a].at);
  for (const k of ids.slice(40)) delete S.learn.byProject[k];
  await saveSettings();
}
/* ---------- learning from her text-post edits ----------
   On approve, compare the post with what BestTake made (p.tpBase): clips she dropped / added / swapped,
   where she moved the text and how big she made it, her speed, how much she trims off clip edges,
   and stickers she keeps adding to the same section. All local math: no AI calls. */
const TP_TEXT0 = { x: 0.5, y: 0.3, size: 64 };
async function tpLearnFrom(p, S) {
  const lib = window.tpLibrary ? window.tpLibrary() : { clips: [] };
  const clipOf = (id) => lib.clips.find(c => c.id === id);
  const src = p.sources || [], segs = p.segments || [], base = p.tpBase || null;
  const keptIn = (a, b) => segs.filter(s => s.keep && s.end > a + 0.02 && s.start < b - 0.02);
  const L = { at: Date.now(), out: [], in: [], kept: [], secs: [], heads: [], tails: [], text: null, stickers: [], speed: 1, hasBase: !!base };
  const fin = [];
  for (const s of src) {
    const id = s.file.replace(/^tp:/, ''), k = keptIn(s.from, s.to);
    if (!k.length) { L.out.push(id); continue; }   // every bit of it cut = she took it out
    fin.push(id);
    const c = clipOf(id); if (c && c.section) L.secs.push(c.section);
    const head = k[0].start - s.from, tail = s.to - k[k.length - 1].end;
    if (head >= 0 && head < 1.5) L.heads.push(+head.toFixed(3));
    if (tail >= 0 && tail < 1.5) L.tails.push(+tail.toFixed(3));
  }
  if (base && base.clips) {
    for (const id of base.clips) if (!fin.includes(id) && !L.out.includes(id)) L.out.push(id);   // swapped out
    for (const id of fin) (base.clips.includes(id) ? L.kept : L.in).push(id);
  } else L.kept.push(...fin);
  const t0 = (base && base.text) || TP_TEXT0;
  const baseTx = base && Array.isArray(base.texts) ? base.texts : null;
  const tx = (p.overlays || []).filter(o => o.type === 'text' && (baseTx ? baseTx.includes(o.id) : o.v2style));
  if (tx.length) {
    const m = (f) => tx.reduce((a, o) => a + f(o), 0) / tx.length;
    L.text = { dx: +m(o => (o.x ?? 0.5) - t0.x).toFixed(4), dy: +m(o => (o.y ?? 0.3) - t0.y).toFixed(4), sr: +m(o => (o.size || 64) / t0.size).toFixed(4) };
  }
  const baseSt = new Set((base && base.stickers) || []);
  for (const o of p.overlays || []) {
    if (o.type !== 'sticker' || baseSt.has(o.id)) continue;   // only ones she added herself
    const s = src.find(x => o.start >= x.from - 0.01 && o.start < x.to) || src[src.length - 1]; if (!s) continue;
    const c = clipOf(s.file.replace(/^tp:/, ''));
    L.stickers.push({ kind: o.kind, sec: c ? c.section : '', color: o.color, x: o.x, y: o.y, w: o.w, rot: o.rot || 0, dt: +(o.start - s.from).toFixed(3), len: +(o.end - o.start).toFixed(3) });
  }
  const sp = segs.filter(x => x.keep).map(x => x.speed > 0 ? x.speed : 1).sort((a, b) => a - b);
  L.speed = sp.length ? sp[Math.floor(sp.length / 2)] : 1;
  // text she added on top of the framework's (a CTA from the vault, or her own words), and vault copy she used
  L.fw = (p.review && p.review.framework) || '';
  L.copyIds = [...new Set((p.overlays || []).filter(o => o.trakrId).map(o => o.trakrId))];
  L.added = baseTx ? [] : null;
  if (baseTx) {
    const nS = src.length;
    for (const o of p.overlays || []) {
      if (o.type !== 'text' || baseTx.includes(o.id) || !(o.text || '').trim()) continue;
      let k = src.findIndex(x => o.start >= x.from - 0.01 && o.start < x.to); if (k < 0) k = nS - 1;
      const s = src[k]; if (!s) continue;
      L.added.push({ text: o.text.trim().slice(0, 200), trakrId: o.trakrId || '', kind: o.trakrKind || '', fromEnd: nS - 1 - k, dt: +(o.start - s.from).toFixed(3), toEnd: o.end >= (p.duration || 0) - 0.05, len: +(o.end - o.start).toFixed(3), x: o.x, y: o.y, size: o.size, style: o.style, color: o.color, bg: o.bg });
    }
  }
  S.tpLearn = S.tpLearn || { byProject: {} };
  S.tpLearn.byProject[p.id] = L;
  const ids = Object.keys(S.tpLearn.byProject).sort((a, b) => S.tpLearn.byProject[b].at - S.tpLearn.byProject[a].at);
  for (const k of ids.slice(40)) delete S.tpLearn.byProject[k];
  await saveSettings();
}
function tpLearnedSummary(S) {
  S = S || settingsCache || {};
  const Ls = Object.values((S.tpLearn && S.tpLearn.byProject) || {}), n = Ls.length;
  const mean = (a) => a.length ? a.reduce((x, y) => x + y, 0) / a.length : 0;
  const agree = (a) => a.length && Math.max(a.filter(v => v > 0).length, a.filter(v => v < 0).length) / a.length >= 0.7;
  // clips: ones she keeps taking out get skipped, ones she keeps adding get picked more
  const sc = {};
  const bump = (id, k) => { (sc[id] = sc[id] || { out: 0, in: 0, kept: 0 })[k]++; };
  for (const l of Ls) { l.out.forEach(id => bump(id, 'out')); l.in.forEach(id => bump(id, 'in')); l.kept.forEach(id => bump(id, 'kept')); }
  const avoid = new Set(Object.keys(sc).filter(id => sc[id].out >= 2 && sc[id].out > sc[id].in + sc[id].kept));
  const weight = (id) => { const s = sc[id]; return s ? Math.max(0.2, (1 + s.in * 1.5 + s.kept * 0.3) / (1 + s.out)) : 1; };
  // text spot + size
  const T = Ls.map(l => l.text).filter(Boolean);
  let text = null;
  if (T.length >= 3) {
    const dx = T.map(t => t.dx), dy = T.map(t => t.dy), sr = T.map(t => t.sr - 1);
    const mx = mean(dx), my = mean(dy), ms = mean(sr);
    text = {
      dx: Math.abs(mx) >= 0.02 && agree(dx) ? clamp(mx, -0.3, 0.3) : 0,
      dy: Math.abs(my) >= 0.02 && agree(dy) ? clamp(my, -0.4, 0.5) : 0,
      sr: Math.abs(ms) >= 0.05 && agree(sr) ? clamp(1 + ms, 0.6, 1.6) : 1,
    };
    if (!text.dx && !text.dy && text.sr === 1) text = null;
  }
  // speed
  const spc = {}; for (const l of Ls) spc[l.speed] = (spc[l.speed] || 0) + 1;
  const [topS, topN] = Object.entries(spc).sort((a, b) => b[1] - a[1])[0] || [1, 0];
  const speed = n >= 3 && topN / n >= 0.7 && +topS !== 1 ? +topS : 0;
  // clip edges
  const H = Ls.flatMap(l => l.heads), Tl = Ls.flatMap(l => l.tails);
  const head = n >= 3 && H.length >= 5 && mean(H) >= 0.05 ? Math.min(0.8, mean(H)) : 0;
  const tail = n >= 3 && Tl.length >= 5 && mean(Tl) >= 0.05 ? Math.min(0.8, mean(Tl)) : 0;
  // stickers she adds again and again to the same section
  const groups = {};
  for (const l of Ls) {
    const seen = new Set();
    for (const s of l.stickers) { const k = s.kind + '|' + s.sec; if (seen.has(k)) continue; seen.add(k); (groups[k] = groups[k] || []).push(s); }
  }
  const stickers = [];
  for (const [k, arr] of Object.entries(groups)) {
    const sec = arr[0].sec, withSec = Ls.filter(l => l.secs.includes(sec)).length;
    if (arr.length < 3 || !withSec || arr.length / withSec < 0.6) continue;
    const cc = {}; arr.forEach(s => cc[s.color] = (cc[s.color] || 0) + 1);
    stickers.push({ kind: arr[0].kind, sec, color: Object.entries(cc).sort((a, b) => b[1] - a[1])[0][0],
      x: mean(arr.map(s => s.x)), y: mean(arr.map(s => s.y)), w: mean(arr.map(s => s.w)), rot: mean(arr.map(s => s.rot)),
      dt: Math.max(0, mean(arr.map(s => s.dt))), len: Math.max(0.8, mean(arr.map(s => s.len))), n: arr.length, of: withSec });
  }
  // text she keeps adding to the same framework (≥2 times and in at least half its posts) gets added for her
  const nz = (t) => String(t || '').toLowerCase().replace(/[^a-z0-9]+/g, ' ').trim();
  const byFw = {}; for (const l of Ls) if (l.fw && Array.isArray(l.added)) (byFw[l.fw] = byFw[l.fw] || []).push(l);
  const addRules = {};
  for (const [fw, arr] of Object.entries(byFw)) {
    arr.sort((x, y) => y.at - x.at);
    const g = {};
    for (const l of arr) { const seen = new Set(); for (const ad of l.added) { const k = nz(ad.text); if (!k || seen.has(k)) continue; seen.add(k); (g[k] = g[k] || []).push(ad); } }
    for (const list of Object.values(g)) if (list.length >= 2 && list.length / arr.length >= 0.5) (addRules[fw] = addRules[fw] || []).push({ ...list[0], n: list.length, of: arr.length });
  }
  const copyUse = {};
  for (const l of Ls) for (const id of (l.copyIds || [])) { const f = l.fw || ''; const m = copyUse[f] = copyUse[f] || {}; m[id] = (m[id] || 0) + 1; }
  return { n, avoid, weight, text, speed, head, tail, stickers, sc, addRules, copyUse };
}
window.btTPLearned = () => { const S = settingsCache || {}; return S.learnOff ? null : tpLearnedSummary(S); };
function learnedSummary(S) {
  const L = Object.values((S.learn && S.learn.byProject) || {});
  const n = L.length;
  const mean = (a) => a.length ? a.reduce((x, y) => x + y, 0) / a.length : 0;
  const dS = mean(L.flatMap(l => l.dStart)), dE = mean(L.flatMap(l => l.dEnd));
  const nTrims = L.flatMap(l => l.dStart).length;
  const speedCounts = {}; for (const l of L) speedCounts[l.speed] = (speedCounts[l.speed] || 0) + 1;
  const [topSpeed, topSpeedN] = Object.entries(speedCounts).sort((a, b) => b[1] - a[1])[0] || [1, 0];
  const capOn = L.filter(l => l.captions).length;
  const restored = L.flatMap(l => l.restored), cut = L.flatMap(l => l.cut);
  return {
    n, restored, cut,
    trimStart: n >= 3 && nTrims >= 5 && Math.abs(dS) >= 0.03 ? Math.max(-0.3, Math.min(0.3, dS)) : 0,
    trimEnd: n >= 3 && nTrims >= 5 && Math.abs(dE) >= 0.03 ? Math.max(-0.3, Math.min(0.3, dE)) : 0,
    speed: n >= 3 && topSpeedN / n >= 0.7 && +topSpeed !== 1 ? +topSpeed : 0,
    captions: n >= 3 && capOn / n >= 0.7,
    cutsStart: cut.filter(c => c.where === 'start').length,
  };
}
async function learnedHints() {
  const S = await getSettings();
  if (S.learnOff) return '';
  const m = learnedSummary(S);
  if (!m.restored.length && !m.cut.length) return '';
  const pick = (a, k) => [...new Set(a.map(x => x.text))].slice(-k).map(t => `- "${t}"`).join('\n');
  let out = `How SHE edits (learned from her last ${m.n} approved video${m.n > 1 ? 's' : ''}; follow her taste):\n`;
  if (m.restored.length) out += `Lines an AI cut that she put BACK (so be slower to cut lines like these):\n${pick(m.restored.filter(r => r.reason === 'retake'), 6) || pick(m.restored, 6)}\n`;
  if (m.cut.length) out += `Lines an AI kept that she CUT herself (cut lines like these):\n${pick(m.cut, 6)}\n`;
  if (m.cutsStart >= 2) out += `She usually cuts the chatter before her script actually starts.\n`;
  return out + '\n';
}
async function applyLearned(p, segs) {
  const S = await getSettings();
  if (S.learnOff) return [];
  const m = learnedSummary(S), done = [];
  if (m.trimStart || m.trimEnd) {
    for (let i = 0; i < segs.length; i++) {
      const x = segs[i]; if (!x.keep) continue;
      const pv = segs[i - 1], nx = segs[i + 1];
      if (m.trimStart && pv && !pv.keep) { const t = Math.min(x.end - 0.15, Math.max(pv.start + 0.02, x.start + m.trimStart)); pv.end = x.start = +t.toFixed(3); }
      if (m.trimEnd && nx && !nx.keep) { const t = Math.max(x.start + 0.15, Math.min(nx.end - 0.02, x.end + m.trimEnd)); nx.start = x.end = +t.toFixed(3); }
    }
    done.push('edge trims');
  }
  if (m.speed) { for (const x of segs) if (x.keep) x.speed = m.speed; p.defaultSpeed = m.speed; done.push(`${m.speed}x speed`); }
  if (m.captions) { p.captions = Object.assign({ ...DEFAULT_CAPTIONS }, p.captions || {}, { enabled: true, v2: true }); done.push('captions on'); }
  if (m.restored.length || m.cut.length) done.push('your take choices');
  return done;
}
function renderLearned() { renderLearnedTH(); renderLearnedTP(); }
function renderLearnedTP() {
  const S = settingsCache; const box = $('#lrBox'); if (!box) return;
  const m = tpLearnedSummary(S);
  const h = document.createElement('div'); h.className = 'lr-sub'; h.textContent = 'TEXT POSTS'; h.style.cssText = 'margin-top:10px;font-weight:600;font-size:11px;letter-spacing:.06em;opacity:.7'; box.append(h);
  const line = (t) => { const d = document.createElement('div'); d.textContent = t; box.append(d); };
  if (!m.n) { line('Nothing yet. Every text post you approve teaches it: clips you swap or delete, where you move the text and how big, speed, clip-edge trims and stickers you keep adding.'); return; }
  line(`Learned from ${m.n} approved text post${m.n > 1 ? 's' : ''}${m.n < 3 ? ' (it starts changing new posts after 3)' : ''}.`);
  const lib = window.tpLibrary ? window.tpLibrary() : { clips: [], sectionName: (x) => x };
  if (m.avoid.size) { const nm = [...m.avoid].map(id => (lib.clips.find(c => c.id === id) || {}).name).filter(Boolean); line(`Skipping ${m.avoid.size} clip${m.avoid.size > 1 ? 's' : ''} you keep taking out${nm.length ? ': ' + nm.slice(0, 4).join(', ') + (nm.length > 4 ? '…' : '') : ''}.`); }
  const liked = Object.entries(m.sc).filter(([, s]) => s.in >= 2).length;
  if (liked) line(`Picking ${liked} clip${liked > 1 ? 's' : ''} you keep adding more often.`);
  if (m.text) { const p = []; if (m.text.dy) p.push(`${m.text.dy < 0 ? 'higher' : 'lower'}`); if (m.text.dx) p.push(m.text.dx < 0 ? 'more left' : 'more right'); if (m.text.sr !== 1) p.push(`${Math.round(Math.abs(m.text.sr - 1) * 100)}% ${m.text.sr > 1 ? 'bigger' : 'smaller'}`); line(`Text: starts ${p.join(', ')}.`); }
  if (m.speed) line(`Speed: starts every post at ${m.speed}x.`);
  if (m.head || m.tail) line(`Clip edges: trims ${[m.head ? m.head.toFixed(2) + 's off the start' : '', m.tail ? m.tail.toFixed(2) + 's off the end' : ''].filter(Boolean).join(' and ')} of each clip.`);
  for (const [fw, rules] of Object.entries(m.addRules || {})) for (const r of rules) line(`Adds “${r.text.slice(0, 40)}${r.text.length > 40 ? '…' : ''}” to ${fw.replace(/_/g, ' ')} posts (you did it ${r.n} of ${r.of} times).`);
  for (const s of m.stickers) line(`Sticker: adds ${s.kind} on ${lib.sectionName ? lib.sectionName(s.sec) : s.sec} clips (you did it ${s.n} of ${s.of} times).`);
}
function renderLearnedTH() {
  const S = settingsCache; const box = $('#lrBox'); if (!box) return;
  const m = learnedSummary(S);
  box.innerHTML = '';
  const line = (t) => { const d = document.createElement('div'); d.textContent = t; box.append(d); };
  if (!m.n) { line('Nothing yet. Every video you approve teaches it: lines you restore or cut, how you trim clip edges, your speed and captions.'); return; }
  line(`Learned from ${m.n} approved video${m.n > 1 ? 's' : ''}.`);
  if (m.restored.length) line(`You put back ${m.restored.length} line${m.restored.length > 1 ? 's' : ''} the AI cut. Claude now sees examples and cuts less like that.`);
  if (m.cut.length) line(`You cut ${m.cut.length} line${m.cut.length > 1 ? 's' : ''} the AI kept${m.cutsStart >= 2 ? ', often the chatter before your script starts' : ''}.`);
  if (m.trimStart || m.trimEnd) line(`Clip edges: ${m.trimStart ? (m.trimStart > 0 ? 'trims ' : 'adds ') + Math.abs(m.trimStart).toFixed(2) + 's at the start' : ''}${m.trimStart && m.trimEnd ? ', ' : ''}${m.trimEnd ? (m.trimEnd < 0 ? 'trims ' : 'adds ') + Math.abs(m.trimEnd).toFixed(2) + 's at the end' : ''} of each clip, like you do.`);
  else line('Clip edges: no steady pattern yet, so it leaves them as the AI cuts them.');
  if (m.speed) line(`Speed: starts every video at ${m.speed}x.`);
  if (m.captions) line('Captions: turned on by default.');
}
$('#lrOn').onchange = async () => { settingsCache.learnOff = !$('#lrOn').checked; await saveSettings(); };
$('#lrReset').onclick = async () => { if (!(await ask('Forget everything BestTake learned from your edits?', 'Forget'))) return; settingsCache.learn = { byProject: {} }; settingsCache.tpLearn = { byProject: {} }; await saveSettings(); renderLearned(); };

/* ---------- saved products + folders ---------- */
let prEditKey = null;
async function openProducts(_unused, addNew) {
  const s = await getSettings();
  $('#prDir').value = s.contentDir; $('#prUp').value = s.uploader;
  $('#prNames').value = (s.linkNames || []).join('\n');
  $('#lrOn').checked = !s.learnOff; renderLearned();
  prClearForm();
  $('#prFormBox').open = !!addNew || !s.products.length;
  renderProducts();
  renderBrandTags();
  $('#productsModal').classList.remove('hidden');
}
function renderProducts() {
  const s = settingsCache; const box = $('#prList'); box.innerHTML = '';
  if (!s.products.length) { box.innerHTML = '<div class="muted small">No products yet. Press Sync TikTok showcase to pull them all in, or add one: its ID comes from the product’s TikTok Shop link (the long number).</div>'; return; }
  const q = (($('#prFind') && $('#prFind').value) || '').trim().toLowerCase().split(/\s+/).filter(Boolean);
  const list = s.products.filter(pr => { const hay = `${pr.name} ${pr.brand} ${pr.id || ''} ${pr.showcase?.title || ''}`.toLowerCase(); return q.every(w => hay.includes(w)); });
  const cnt = $('#prCount'); if (cnt) cnt.textContent = `${q.length ? list.length + ' of ' : ''}${s.products.length} products${s.showcaseSyncedAt ? ' · showcase synced ' + new Date(s.showcaseSyncedAt).toLocaleDateString() : ''}`;
  if (!list.length) { box.innerHTML = '<div class="muted small">No match</div>'; return; }
  for (const pr of list) {
    const it = document.createElement('div'); it.className = 'pritem';
    const m = document.createElement('div'); m.className = 'pmain';
    const b = document.createElement('b'); b.textContent = pr.name;
    const d = document.createElement('span'); d.className = 'muted small';
    d.textContent = `${pr.brand} · ID ${pr.id || 'missing'}${pr.shop ? ' · ' + pr.shop : ''} · button: “${(pr.linkName || pr.name).slice(0, 30)}”${pr.showcase && pr.showcase.bps != null ? ' · ' + Math.round(pr.showcase.bps / 100) + '% comm' : ''}${pr.showcase ? (pr.showcase.gone ? ' · no longer in showcase' : pr.showcase.inStock === false ? ' · out of stock' : ' · showcase') : ''}`;
    m.append(b, d);
    const e = document.createElement('button'); e.className = 'btn sm'; e.textContent = 'Edit';
    e.onclick = () => { prEditKey = pr.key; $('#prName').value = pr.name; $('#prBrand').value = pr.brand; $('#prId').value = pr.id || ''; $('#prShop').value = pr.shop || ''; $('#prLink').value = pr.linkName || ''; $('#prTags').value = pr.tags || ''; $('#prSaveOne').textContent = 'Update product'; $('#prFormBox').open = true; };
    const x = document.createElement('button'); x.className = 'btn sm danger'; x.textContent = 'Remove';
    x.onclick = async () => { if (!(await ask(`Remove ${pr.name}? Videos already set to it will need a product again.`, 'Remove'))) return; s.products = s.products.filter(y => y.key !== pr.key); await saveSettings(); renderProducts(); };
    it.append(m, e, x); box.append(it);
  }
}
function prClearForm() { prEditKey = null; ['#prName', '#prBrand', '#prId', '#prShop', '#prLink', '#prTags'].forEach(k => $(k).value = ''); $('#prSaveOne').textContent = 'Save product'; }
$('#prClear').onclick = prClearForm;
$('#prSaveOne').onclick = async () => {
  const s = settingsCache;
  const name = $('#prName').value.trim(), brand = $('#prBrand').value.trim().replace(/[\/\\:]/g, '-');
  const id = $('#prId').value.replace(/\D/g, '');
  if (!name || !brand) { toast('Add at least a product name and a brand'); return; }
  if (!id) { toast('Add the product ID (the long number in its TikTok Shop link)'); return; }
  const rec = { key: prEditKey || 'pr' + uid(), name, brand, id, shop: $('#prShop').value.trim(), linkName: ($('#prLink').value.trim() || name).slice(0, 30), tags: parseTags($('#prTags').value).join(' ') };
  const i = s.products.findIndex(x => x.key === rec.key);
  if (i >= 0) { const old = s.products[i]; if (old.source) { rec.source = old.source; rec.showcase = old.showcase; rec.edited = true; } s.products[i] = rec; } else s.products.push(rec);
  await saveSettings(); prClearForm(); $('#prFormBox').open = false; renderProducts(); toast('Product saved');
};
$('#prDone').onclick = async () => {
  const s = settingsCache;
  s.contentDir = $('#prDir').value.trim().replace(/\/+$/, '') || SETTINGS_DEFAULT.contentDir;
  s.uploader = $('#prUp').value.trim() || SETTINGS_DEFAULT.uploader;
  s.brandTags = s.brandTags || {};
  for (const inp of document.querySelectorAll('#btList input')) s.brandTags[inp.dataset.brand] = parseTags(inp.value).join(' ');
  s.linkNames = $('#prNames').value.split('\n').map(x => x.trim().slice(0, 30)).filter(Boolean);
  await saveSettings();
  $('#productsModal').classList.add('hidden');
  refreshProjects();
  if (P && !$('#editor').classList.contains('hidden')) renderEditorDetails();
};
function renderBrandTags() {
  const S = settingsCache, box = $('#btList'); box.innerHTML = '';
  S.brandTags = S.brandTags || {};
  const brands = [...new Set([...S.products.map(x => x.brand), ...Object.keys(S.brandTags)].filter(Boolean))].sort((a, b) => a.localeCompare(b));
  if (!brands.length) { box.innerHTML = '<div class="muted small">Add a product first; each brand shows up here.</div>'; return; }
  for (const b of brands) {
    const row = document.createElement('label'); row.className = 'btrow';
    const nm = document.createElement('span'); nm.textContent = b;
    const inp = document.createElement('input'); inp.dataset.brand = b; inp.placeholder = '#brandtag (added to every ' + b + ' video)';
    inp.value = S.brandTags[b] || '';
    row.append(nm, inp); box.append(row);
  }
}
/* ---------- bulk add products from a sheet (CSV) ---------- */
const SHEET_COLS = ['Product name', 'Brand', 'Product ID', 'Shop name', 'Button name', 'Usual hashtags'];
function csvCell(v) { v = String(v == null ? '' : v); return /[",\n\r]/.test(v) ? '"' + v.replace(/"/g, '""') + '"' : v; }
function parseCSV(text) {
  text = text.replace(/^﻿/, '');
  const sep = (text.split('\n')[0].match(/\t/g) || []).length > (text.split('\n')[0].match(/,/g) || []).length ? '\t' : (text.split('\n')[0].match(/;/g) || []).length > (text.split('\n')[0].match(/,/g) || []).length ? ';' : ',';
  const rows = []; let row = [], cell = '', q = false;
  for (let i = 0; i < text.length; i++) {
    const c = text[i];
    if (q) { if (c === '"' && text[i + 1] === '"') { cell += '"'; i++; } else if (c === '"') q = false; else cell += c; continue; }
    if (c === '"') q = true;
    else if (c === sep) { row.push(cell); cell = ''; }
    else if (c === '\n' || c === '\r') { if (c === '\r' && text[i + 1] === '\n') i++; row.push(cell); rows.push(row); row = []; cell = ''; }
    else cell += c;
  }
  if (cell || row.length) { row.push(cell); rows.push(row); }
  return rows.filter(r => r.some(x => String(x).trim()));
}
async function downloadProductSheet() {
  const S = await getSettings();
  const rows = [SHEET_COLS];
  if (S.products.length) for (const pr of S.products) rows.push([pr.name, pr.brand, pr.id, pr.shop || '', pr.linkName || '', pr.tags || '']);
  else rows.push(['EXAMPLE (delete this row) LeeFar Cutting Mix', 'Leefar', '1732441717126369927', 'LeeFar US', 'Shop now', '#leefar #cuttingmix']);
  // product IDs are long: the ="..." form stops Excel/Numbers turning them into 1.73E+18
  const csv = rows.map((r, n) => r.map((v, k) => (n > 0 && k === 2 && v) ? `="${v}"` : csvCell(v)).join(',')).join('\r\n');
  const blob = new Blob(['﻿' + csv], { type: 'text/csv' });
  const name = 'BestTake products.csv';
  const dl = await capability('downloads');
  if (dl) { try { await dl.save({ filename: name, data: blob }); toast('Saved “BestTake products.csv” to your Downloads'); } catch (e) { if (e && e.code !== 'declined') toast('Could not save: ' + (e.message || e.code)); } }
  else { const a = document.createElement('a'); a.href = URL.createObjectURL(blob); a.download = name; a.click(); }
}
async function importProductSheet(file) {
  const S = await getSettings();
  let rows;
  try { rows = parseCSV(await file.text()); } catch (e) { toast("Couldn't read that file. Save the sheet as CSV and try again."); return; }
  if (/\.(xlsx|xls|numbers)$/i.test(file.name)) { toast('Save the sheet as CSV first (File › Export / Download › CSV), then import that.'); return; }
  if (rows.length < 2) { toast('That sheet has no product rows.'); return; }
  const head = rows[0].map(h => String(h).trim().toLowerCase());
  const col = (re, dflt) => { const k = head.findIndex(h => re.test(h)); return k >= 0 ? k : dflt; };
  const c = { name: col(/product\s*name|^name$/, 0), brand: col(/brand/, 1), id: col(/id/, 2), shop: col(/shop/, 3), link: col(/button|link/, 4), tags: col(/hashtag|tags?/, 5) };
  let added = 0, updated = 0; const skipped = [];
  for (let r = 1; r < rows.length; r++) {
    const row = rows[r], get = (k) => String(row[c[k]] == null ? '' : row[c[k]]).trim();
    const name = get('name'), brand = get('brand').replace(/[\/\\:]/g, '-');
    if (/^example/i.test(name)) continue;
    let id = get('id').replace(/^="?|"$/g, '');
    if (/e\+?\d+$/i.test(id)) { skipped.push(`row ${r + 1}: ID got turned into a number (${id})`); continue; }
    id = id.replace(/\D/g, '');
    if (!name && !id) continue;
    if (!name || !brand || !id) { skipped.push(`row ${r + 1}: needs product name, brand and ID`); continue; }
    const rec = { name, brand, id, shop: get('shop'), linkName: (get('link') || name).slice(0, 30), tags: parseTags(get('tags')).join(' ') };
    const ex = S.products.find(x => x.id === id);
    if (ex) { Object.assign(ex, rec); updated++; } else { S.products.push({ key: 'pr' + uid(), ...rec }); added++; }
  }
  await saveSettings();
  renderProducts(); refreshProjects();
  if (P && !$('#editor').classList.contains('hidden')) renderEditorDetails();
  const msg = `Added ${added}, updated ${updated}` + (skipped.length ? `, skipped ${skipped.length}` : '') + '.';
  $('#prImportMsg').textContent = msg + (skipped.length ? ' ' + skipped.slice(0, 4).join('; ') + (skipped.length > 4 ? '…' : '') : '');
  toast(msg);
}
$('#prSheetDl').onclick = () => downloadProductSheet();
$('#prSheetIn').onchange = (e) => { const f = e.target.files && e.target.files[0]; e.target.value = ''; if (f) importProductSheet(f); };

$('#productsBtn').onclick = () => openProducts(false);

/* ---------- export all approved → folders → uploader ---------- */
let batchCancel = false;
/* the export/upload dialog can shrink to a status bar at the bottom while it keeps working */
let bxMin = false, bxRunning = false, bxLast = '';
const bxDock = (() => {
  const d = document.createElement('div'); d.id = 'bxDock'; d.className = 'bxdock hidden'; d.setAttribute('role', 'status');
  d.innerHTML = '<div class="bxd-main"><div class="bxd-t"></div><span class="bxd-p"></span><div class="bxd-l"></div><div class="bxd-bar"><div></div></div></div><button class="btn sm bxd-open" type="button" title="Show details" aria-label="Show details">▲</button><button class="btn sm bxd-x hidden" type="button" title="Dismiss" aria-label="Dismiss">×</button>';
  document.body.append(d);
  d.querySelector('.bxd-open').onclick = () => bxExpand();
  d.querySelector('.bxd-main').onclick = () => bxExpand();
  d.querySelector('.bxd-x').onclick = () => { d.classList.add('hidden'); bxMin = false; refreshProjects(); };
  return d;
})();
function bxSyncDock() {
  bxDock.querySelector('.bxd-t').textContent = $('#bxTitle').textContent;
  bxDock.querySelector('.bxd-l').textContent = $('#bxLabel').textContent + (bxRunning && bxLast ? ' · ' + bxLast : '');
  bxDock.querySelector('.bxd-bar > div').style.width = $('#bxBar').style.width || '0%';
  bxDock.querySelector('.bxd-p').textContent = $('#bxPct').textContent;
  bxDock.querySelector('.bxd-x').classList.toggle('hidden', bxRunning);
  bxDock.classList.toggle('done', !bxRunning);
}
function bxMinimize() { bxMin = true; $('#batchModal').classList.add('hidden'); bxSyncDock(); bxDock.classList.remove('hidden'); refreshProjects(); }
function bxExpand() { bxMin = false; bxDock.classList.add('hidden'); $('#batchModal').classList.remove('hidden'); }
(() => {
  const card = $('#batchModal .modal-card'); if (!card) return;
  const b = document.createElement('button'); b.className = 'btn sm bxmin'; b.type = 'button'; b.id = 'bxMinBtn'; b.textContent = '▾ Minimize'; b.title = 'Keep working; it continues in a bar at the bottom';
  b.onclick = bxMinimize; card.prepend(b);
})();
function bx(title, label, frac) {
  bxRunning = !$('#bxCancel').classList.contains('hidden');
  if (!bxMin) $('#batchModal').classList.remove('hidden');
  if (title != null) $('#bxTitle').textContent = title;
  if (label != null) $('#bxLabel').textContent = label;
  if (frac != null) $('#bxBar').style.width = Math.round(frac * 100) + '%';
  bxPctSync();
  if (bxMin) bxSyncDock();
}
function bxLog(line) { const l = $('#bxLog'); l.classList.remove('hidden'); l.textContent += line; l.scrollTop = l.scrollHeight; const last = String(line).trim().split('\n').pop().replace(/^\[[^\]]*\]\s*/, ''); if (last) bxLast = last.slice(0, 120); if (bxMin) bxSyncDock(); }
$('#bxCancel').onclick = () => { batchCancel = true; exportCancel = true; $('#bxLabel').textContent = 'Stopping after this step…'; };
$('#bxClose').onclick = () => { $('#batchModal').classList.add('hidden'); bxDock.classList.add('hidden'); bxMin = false; refreshProjects(); };
function bxDone(title, label) { $('#bxCancel').classList.add('hidden'); $('#bxClose').classList.remove('hidden'); $('#bxDrafts').classList.add('hidden'); bx(title, label, 1); bxRunning = false; bxPctSync(); if (bxMin) { bxSyncDock(); refreshProjects(); } }
/* the % next to the bar; green "✓ 100%" once it's finished */
function bxPctSync() {
  const pct = parseInt($('#bxBar').style.width, 10) || 0;
  const done = !bxRunning && pct >= 100;
  $('#bxPct').textContent = done ? '✓ 100%' : pct + '%';
  $('#batchModal').classList.toggle('bx-done', done);
}

async function desktopFull() {
  const desk = await capability('desktop');
  if (!desk || !desk.fs) { toast('Exporting to your folders works in the BestTake Mac app. Open it from your apps.'); return null; }
  let st = await desk.permissions.state().catch(() => ({}));
  if (st['full-access'] !== 'granted' || st.notifications === 'prompt') st = await desk.permissions.request(['full-access', 'notifications']).catch(() => st);
  if (st['full-access'] !== 'granted') {
    toast(st['full-access'] === 'denied' ? 'BestTake needs file access to export. Turn it on in the app’s Permissions.' : 'BestTake needs file access to export.');
    if (st['full-access'] === 'denied') desk.permissions.manage().catch(() => {});
    return null;
  }
  return desk;
}
async function homePath(desk, p) {
  if (!p.startsWith('~')) return p;
  const home = await desk.os.homedir();
  return home + p.slice(1);
}
const safeName = (s) => (s.replace(/[^\w\- ]+/g, '').replace(/\s+/g, ' ').trim() || 'video').slice(0, 60);

async function exportAllApproved() {
  if (bxRunning) { bxExpand(); toast('Still working on the last run'); return; }
  const s = await getSettings();
  const list = [...projects.values()].filter(p => stageOf(p) === 'approved').sort((a, b) => (a.review.approvedAt || 0) - (b.review.approvedAt || 0));
  if (!list.length) return;
  if (!canExport()) { toast("This window can't export video. Use the BestTake Mac app."); return; }
  const desk = await desktopFull(); if (!desk) return;
  const contentDir = await homePath(desk, s.contentDir);
  batchCancel = false;
  $('#bxLog').textContent = ''; $('#bxLog').classList.add('hidden');
  $('#bxCancel').classList.remove('hidden'); $('#bxClose').classList.add('hidden'); bxRunning = true; bxLast = ''; if (bxMin) bxDock.classList.remove('hidden');
  let done = 0;
  for (let i = 0; i < list.length && !batchCancel; i++) {
    const p = list[i];
    const pr = productOf(p, s.products);
    const step = (f, label) => bx(`Exporting ${i + 1} of ${list.length}`, `${p.name}: ${label}`, (i + f) / list.length);
    try {
      if (!pr || !pr.id) throw new Error('no product with an ID');
      step(0, 'opening…');
      await openEditor(p.id);
      if (!P || P.id !== p.id) throw new Error('could not open the project');
      for (const o of P.overlays) if (o.type === 'image') { const img = loadImg(o.src); if (!img.complete || !img.naturalWidth) await new Promise(r => { img.addEventListener('load', r, { once: true }); setTimeout(r, 3000); }); }
      exportCancel = false;
      const native = await useNative();
      const dir = `${contentDir}/${pr.brand}/Approved`;
      await desk.fs.mkdir(dir, { recursive: true });
      const base = `${safeName(p.name)} - ${p.id.slice(-5)}`;
      // native: one render from the originals, written straight into the Approved folder (the exact file TikTok gets)
      if (native) await Native.render(`${dir}/${base}.mp4`, (f, label) => step(f * 0.85, label), () => exportCancel || batchCancel);
      const blob = native ? null : await renderExport((f, label) => step(f * 0.85, label));
      if (!p.review.caption || !p.review.caption.trim()) {
        step(0.88, 'writing a caption from the transcript…');
        try { p.review.caption = await aiCaption(p, pr); p.review.captionSource = 'ai'; } catch (e) { bxLog(`${p.name}: no AI caption (${e.message || e}); hashtags only\n`); }
      }
      step(0.92, 'saving to your folder…');
      if (!native) await desk.fs.writeFile(`${dir}/${base}.mp4`, new Uint8Array(await blob.arrayBuffer()));
      const exportId = uid();
      const note = {
        v: 1, exportId, video: `${base}.mp4`, project: p.id, name: p.name, brand: pr.brand,
        product: { id: pr.id, name: pr.name, shop: pr.shop || '', linkName: (p.review.linkName || pr.linkName || pr.name).slice(0, 30) },
        caption: fullCaption(p, pr), captionSource: p.review.captionSource || 'tags-only',
        sound: p.review.soundNote || null,
        approvedAt: new Date(p.review.approvedAt || Date.now()).toISOString(), exportedAt: new Date().toISOString(),
      };
      await desk.fs.writeFile(`${dir}/${base}.json`, JSON.stringify(note, null, 2), 'utf8');
      Object.assign(p.review, { exported: true, exportedAt: Date.now(), exportId, exportDir: dir, exportBase: base, upload: 'waiting', uploadError: null, archived: false });
      await Store.putProject(p);
      done++;
    } catch (e) {
      if (String(e.message) === 'cancelled') break;
      console.error(e);
      bxLog(`${p.name}: export failed (${e.message || e})\n`);
    }
  }
  location.hash = ''; await showHome();
  if (!done) { bxDone('Nothing exported', batchCancel ? 'Stopped.' : 'See the notes below.'); return; }
  if (batchCancel) { bxDone(`Exported ${done}`, 'Stopped before uploading. Use “Run uploader” when you’re ready.'); return; }
  await runUploader(desk, `Exported ${done} video${done > 1 ? 's' : ''}`);
}

async function openTikTokDrafts() {
  const desk = await desktopFull(); if (!desk) return;
  const s = await getSettings();
  const up = await homePath(desk, s.uploader);
  toast('Opening your drafts in the TikTok Chrome window…', 4000);
  try {
    const r = await desk.childProcess.exec(`/bin/bash -lc ${JSON.stringify('bash ' + JSON.stringify(up) + ' --open-drafts')}`, { timeout: 60000 });
    if (r.code !== 0) toast('Couldn’t open drafts: ' + ((r.stdout + r.stderr).trim().split('\n').pop() || 'code ' + r.code));
  } catch (e) { toast('Couldn’t open drafts: ' + (e.message || e)); }
}
$('#bxDrafts').onclick = () => openTikTokDrafts();

async function runUploaderUI() {
  if (bxRunning) { bxExpand(); toast('Still working on the last run'); return; }
  const desk = await desktopFull(); if (!desk) return;
  batchCancel = false;
  $('#bxLog').textContent = ''; $('#bxCancel').classList.remove('hidden'); $('#bxClose').classList.add('hidden'); bxRunning = true; bxLast = ''; if (bxMin) bxDock.classList.remove('hidden');
  await runUploader(desk, 'Uploader');
}

async function runUploader(desk, head) {
  const s = await getSettings();
  const contentDir = await homePath(desk, s.contentDir);
  const up = await homePath(desk, s.uploader);
  bx(s.uploadTest ? `${head}: TEST posting privately (Only you)` : `${head}: saving TikTok drafts`, s.uploadTest ? 'Test mode: no product, and each video posts as Only you. Leave the TikTok window be until this finishes.' : 'The TikTok Chrome window opens and fills in each draft. Leave it be until this finishes.', 0.02);
  const waiting = [...projects.values()].filter(p => stageOf(p) === 'exported' && p.review.upload !== 'drafted');
  let proc;
  try { proc = desk.childProcess.spawn('/bin/bash', ['-lc', `bash ${JSON.stringify(up)} --batch${s.uploadTest ? ' --test' : ''} --content-dir ${JSON.stringify(contentDir)}`]); }
  catch (e) { bxDone('Couldn’t start the uploader', String(e.message || e)); return; }
  let seen = 0;
  const onOut = (chunk) => {
    bxLog(chunk);
    const m = chunk.match(/\[(\d+)\/(\d+)\]/g);
    if (m) { const last = m[m.length - 1].match(/(\d+)\/(\d+)/); seen = +last[1]; $('#bxBar').style.width = Math.round(Math.min(0.98, seen / Math.max(1, +last[2])) * 100) + '%'; bxPctSync(); $('#bxLabel').textContent = `Video ${last[1]} of ${last[2]}…`; }
  };
  proc.stdout.on('data', onOut); proc.stderr.on('data', onOut);
  $('#bxCancel').onclick = () => { proc.kill('SIGTERM').catch(() => {}); batchCancel = true; };
  const code = await new Promise((res) => { proc.on('exit', (c) => res(c)); proc.on('error', (e) => { bxLog('\n' + (e.message || e) + '\n'); res(-1); }); });
  $('#bxCancel').onclick = () => { batchCancel = true; exportCancel = true; $('#bxLabel').textContent = 'Stopping after this step…'; };
  // read back what the uploader did: it moves finished videos into Approved/Uploaded and leaves an .error.txt for failures
  let drafted = 0, failed = 0;
  for (const p of waiting) {
    const r = p.review; if (!r.exportDir || !r.exportBase) continue;
    // only count it if the file in Uploaded is THIS export (an older upload of the same video doesn't count)
    const up = await desk.fs.readFile(`${r.exportDir}/Uploaded/${r.exportBase}.json`, 'utf8').then(JSON.parse).catch(() => null);
    const stillWaiting = await desk.fs.exists(`${r.exportDir}/${r.exportBase}.json`).catch(() => false);
    if (up && !stillWaiting && (!r.exportId || up.exportId === r.exportId)) { r.upload = 'drafted'; r.uploadError = null; drafted++; }
    else if (await desk.fs.exists(`${r.exportDir}/${r.exportBase}.error.txt`).catch(() => false)) {
      r.upload = 'failed'; failed++;
      r.uploadError = ((await desk.fs.readFile(`${r.exportDir}/${r.exportBase}.error.txt`, 'utf8').catch(() => '')) || '').split('\n')[0].slice(0, 120);
    } else r.upload = 'waiting';
    await Store.putProject(p);
  }
  refreshProjects();
  const msg = drafted ? `${drafted} draft${drafted > 1 ? 's' : ''} ready to review in TikTok Studio${failed ? `, ${failed} failed` : ''}.` : (failed ? `${failed} upload${failed > 1 ? 's' : ''} failed.` : (code === 0 ? 'Nothing was waiting to upload.' : `The uploader stopped (code ${code}).`));
  bxDone(drafted ? 'Drafts ready' : 'Uploader finished', msg + (drafted ? ' They’re open in the TikTok Chrome window.' : ''));
  $('#bxDrafts').classList.toggle('hidden', !drafted);
  if (drafted || failed) desk.notification.show({ body: 'BestTake: ' + msg }).catch(() => {});
}

getSettings().then(() => { if (!$('#home').classList.contains('hidden')) refreshProjects(); });

/* left panel: collapse or expand every section at once */
function syncCollapseAll() {
  const ds = $$('.panel.left details.collapse');
  $('#collapseAll').textContent = ds.some(d => d.open) ? 'Collapse all' : 'Expand all';
}
$('#collapseAll').onclick = () => {
  const ds = $$('.panel.left details.collapse'), open = !ds.some(d => d.open);
  ds.forEach(d => { d.open = open; });
  syncCollapseAll();
};
$$('.panel.left details.collapse').forEach(d => d.addEventListener('toggle', syncCollapseAll));
syncCollapseAll();

/* the cover on the home screen = the first frame you actually keep. When the first clip changes
   (swapped, added before it, trimmed or deleted), grab a new one. */
function coverFrame(file, t, flip) {
  return new Promise((res) => {
    const url = URL.createObjectURL(file), v = document.createElement('video');
    v.muted = true; v.preload = 'auto'; v.playsInline = true; v.src = url;
    const done = (x) => { v.removeAttribute('src'); v.load(); URL.revokeObjectURL(url); res(x); };
    v.onloadeddata = async () => {
      try {
        await new Promise((r) => { v.onseeked = r; v.currentTime = Math.min(Math.max(0, t), Math.max(0, v.duration - 0.05)); });
        const c = document.createElement('canvas'); c.width = 270; c.height = Math.round(270 * v.videoHeight / v.videoWidth) || 480;
        const g = c.getContext('2d'); if (flip) { g.translate(c.width, 0); g.scale(-1, 1); }
        g.drawImage(v, 0, 0, c.width, c.height);
        done(c.toDataURL('image/jpeg', 0.7));
      } catch (e) { done(null); }
    };
    v.onerror = () => done(null);
    setTimeout(() => done(null), 20000);
  });
}
async function refreshCover(p, force) {
  if (!p || !Array.isArray(p.segments)) return false;
  const first = firstOnTimeline(p); if (!first) return false;
  const at = +(first.start + 0.05).toFixed(3), key = at + (first.flip ? 'f' : '');
  if (!force && p.coverKey === key) return false;
  if (!force && p.coverKey == null && first.start < 0.06 && !first.flip) { p.coverKey = key; return false; }   // untouched post: its cover is already the first frame
  const file = await Store.getFile(p.id).catch(() => null); if (!file) return false;
  const th = await coverFrame(file, at, first.flip); if (!th) return false;
  p.thumb = th; p.coverKey = key;
  await Store.putProject(p);
  if (typeof refreshProjects === 'function') refreshProjects();
  return true;
}
window.btRefreshCover = refreshCover;
let routeLast = null;
function route() {
  const id = location.hash.replace(/^#/, '');
  if (routeLast && routeLast !== id && projects.has(routeLast)) refreshCover(projects.get(routeLast)).catch(() => {});   // leaving a post: update its cover if the first clip changed
  routeLast = id;
  if (id && projects.has(id)) openEditor(id); else showHome();
}
window.addEventListener('hashchange', route);

(async () => {
  for (const p of await Store.allProjects()) {
    if (['queued', 'preparing', 'transcribing'].includes(p.status)) p.status = 'interrupted';
    projects.set(p.id, p);
  }
  route();
  // resume batch work that was interrupted by closing the page
  await checkEngine();
  for (const p of projects.values()) if (p.status === 'interrupted' || (p.status === 'needs-engine' && engineInstalled)) { p.status = 'queued'; queue.push(p.id); }
  if (queue.length) { Speech.preload(); runQueue(); }
  // one-click install as a desktop app (inside the Claude desktop app)
  const desk = await capability('desktop');
  if (desk && desk.install) {
    try {
      const st = await desk.install.state();
      const b = $('#installBtn');
      if (st === 'available') { b.textContent = 'Install as Mac app'; b.classList.remove('hidden'); b.onclick = () => desk.install.request(); }
      else if (st === 'installed' && desk.install.open) { b.textContent = 'Open Mac app'; b.classList.remove('hidden'); b.onclick = () => desk.install.open(); }
    } catch (e) {}
  }
})();

/* drag the top edge of the timeline to make it taller or shorter; the player resizes to fit */
(() => {
  const wrap = $('#tlWrap'); if (!wrap) return;
  const grip = document.createElement('div'); grip.className = 'tlgrip'; grip.title = 'Drag to resize the timeline';
  grip.setAttribute('role', 'separator'); grip.setAttribute('aria-orientation', 'horizontal'); grip.setAttribute('aria-label', 'Resize timeline'); grip.tabIndex = 0;
  wrap.prepend(grip);
  const clampH = (h) => Math.round(clamp(h, 150, window.innerHeight * 0.7));
  const apply = (h) => { wrap.style.height = clampH(h) + 'px'; if (P) requestAnimationFrame(draw); };
  try { const v = +localStorage.getItem('bt-tlh'); if (v) apply(v); } catch (e) {}
  const save = () => { try { localStorage.setItem('bt-tlh', wrap.offsetHeight); } catch (e) {} };
  grip.addEventListener('pointerdown', (e) => {
    e.preventDefault(); const y0 = e.clientY, h0 = wrap.offsetHeight; grip.classList.add('on');
    const move = (ev) => apply(h0 + (y0 - ev.clientY));
    const up = () => { window.removeEventListener('pointermove', move); window.removeEventListener('pointerup', up); grip.classList.remove('on'); save(); };
    window.addEventListener('pointermove', move); window.addEventListener('pointerup', up);
  });
  grip.addEventListener('dblclick', () => { wrap.style.height = ''; save(); if (P) requestAnimationFrame(draw); });
  grip.addEventListener('keydown', (e) => { if (e.key === 'ArrowUp' || e.key === 'ArrowDown') { e.preventDefault(); apply(wrap.offsetHeight + (e.key === 'ArrowUp' ? 20 : -20)); save(); } });
})();

/* breathing room above and below the tracks (so you can start a selection box up there too),
   with the tracks sitting in the middle of the timeline */
function layoutTlPad() {
  const inner = $('#tlInner'), sc = $('#tlScroll'), labels = $('#tlLabels'); if (!inner || !sc || !labels) return;
  const ruler = inner.querySelector('.ruler'); if (!ruler) return;
  let pad = inner.querySelector('.tl-pad');
  if (!pad) { pad = document.createElement('div'); pad.className = 'tl-pad'; ruler.after(pad); }
  const lanes = [...inner.querySelectorAll(':scope > .lane')];
  const lanesH = lanes.reduce((h, l) => h + l.offsetHeight + (parseFloat(getComputedStyle(l).marginBottom) || 0), 0);
  const free = sc.clientHeight - ruler.offsetHeight - lanesH;
  const top = Math.max(26, Math.round(free / 2));
  pad.style.height = top + 'px';
  labels.style.paddingTop = (ruler.offsetHeight + top) + 'px';
  inner.style.paddingBottom = '26px';
}
{
  const _rt = renderTimeline;
  renderTimeline = function () { const r = _rt.apply(this, arguments); layoutTlPad(); return r; };
  new ResizeObserver(() => { if (P) layoutTlPad(); }).observe($('#tlScroll'));
}

/* drag the inner edge of either side panel to make it wider or narrower (double-click resets) */
(() => {
  const ws = $('#workspace'), left = ws && ws.querySelector('.panel.left'), right = $('#txPanel');
  if (!ws || !left || !right) return;
  const lim = { lw: [220, 520], rw: [240, 560] };
  const setW = (k, v) => { if (v == null) ws.style.removeProperty('--' + k); else ws.style.setProperty('--' + k, Math.round(clamp(v, ...lim[k])) + 'px'); };
  try { const s = JSON.parse(localStorage.getItem('bt-panels') || '{}'); if (s.lw) setW('lw', s.lw); if (s.rw) setW('rw', s.rw); } catch (e) {}
  const save = () => { try { localStorage.setItem('bt-panels', JSON.stringify({ lw: parseFloat(ws.style.getPropertyValue('--lw')) || null, rw: parseFloat(ws.style.getPropertyValue('--rw')) || null })); } catch (e) {} };
  const settle = () => { save(); if (P) { fitZoom(); renderTimeline(); draw(); } };
  for (const [k, panel, after] of [['lw', left, true], ['rw', right, false]]) {
    const g = document.createElement('div'); g.className = 'pgrip'; g.title = 'Drag to resize · double-click to reset';
    g.setAttribute('role', 'separator'); g.setAttribute('aria-orientation', 'vertical'); g.setAttribute('aria-label', k === 'lw' ? 'Resize left panel' : 'Resize right panel'); g.tabIndex = 0;
    if (after) panel.after(g); else panel.before(g);
    g.addEventListener('pointerdown', (e) => {
      if (k === 'rw' && ws.classList.contains('txc')) return;   // collapsed transcript: nothing to resize
      e.preventDefault(); g.classList.add('on'); document.body.classList.add('resizing');
      const x0 = e.clientX, w0 = panel.getBoundingClientRect().width;
      const move = (ev) => setW(k, w0 + (after ? ev.clientX - x0 : x0 - ev.clientX));
      const up = () => { window.removeEventListener('pointermove', move); window.removeEventListener('pointerup', up); g.classList.remove('on'); document.body.classList.remove('resizing'); settle(); };
      window.addEventListener('pointermove', move); window.addEventListener('pointerup', up);
    });
    g.addEventListener('dblclick', () => { setW(k, null); settle(); });
    g.addEventListener('keydown', (e) => {
      if (e.key !== 'ArrowLeft' && e.key !== 'ArrowRight') return;
      e.preventDefault(); const d = (e.key === 'ArrowRight' ? 20 : -20) * (after ? 1 : -1);
      setW(k, panel.getBoundingClientRect().width + d); settle();
    });
  }
})();

$('#flipBtn').onclick = flipClips;
$('#dupBtn').onclick = () => duplicateSelected();

/* Demo editor: opens the editor on a small built-in sample video, so you can try the buttons
   anywhere (like on your phone) without importing anything. It never shows in your lists. */
async function openDemo() {
  try {
    toast('Opening the demo…', 1500);
    const res = await fetch('demo.mp4'); if (!res.ok) throw new Error('demo video missing');
    const file = new File([await res.blob()], 'demo.mp4', { type: 'video/mp4' });
    const id = 'demo';
    const segs = [0, 3, 6].map((a, i) => ({ id: i, start: a, end: a + 3, keep: true, reason: 'keep', text: ['Before', 'Reveal', 'B-roll'][i] + ' · demo clip' }));
    const p = {
      id, demo: true, kind: 'textpost', name: 'Demo (try anything)', created: 0, status: 'ready', progress: 1,
      duration: 9, width: 720, height: 1280, thumb: null, segments: segs, words: [], waveform: [], voice: [], sync: [], fixed: true, ai: null, picks: [],
      overlays: [
        { id: uid(), type: 'text', v2style: true, text: 'POV: testing on my phone', x: 0.5, y: 0.28, size: 60, color: '#000000', bg: '#FFFFFF', style: 'box', start: 0, end: 3 },
        { id: uid(), type: 'text', v2style: true, text: 'it actually works', x: 0.5, y: 0.28, size: 60, color: '#FFFFFF', style: 'outline', start: 3, end: 9 },
      ],
      sounds: [], effects: [], captions: { ...DEFAULT_CAPTIONS, v2: true }, settings: { ...Engine.DEFAULTS, best_take: false }, fit: 'fill',
      review: { productKey: (settingsCache && settingsCache.products && settingsCache.products[0] || {}).key || null },
    };
    await Store.putFile(id, file);
    projects.set(id, p); await Store.putProject(p);
    location.hash = '#demo';
    if (openId !== id) openEditor(id);
  } catch (e) { console.error(e); toast("Couldn't open the demo: " + (e.message || e)); }
}
{
  const b = document.createElement('button'); b.className = 'btn'; b.id = 'demoBtn'; b.type = 'button';
  b.title = 'Open the editor on a sample video to try things out (changes here never go anywhere)';
  b.innerHTML = '<svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="3" y="5" width="18" height="14" rx="2"/><path d="M10 9.5v5l4-2.5z"/></svg> <span>Demo editor</span>';
  b.onclick = openDemo;
  const pb = $('#productsBtn'); if (pb) pb.before(b);
}

// the demo is for trying things: Approve / Export there only explain, never send anything
for (const sel of ['#approveBtn', '#approveExitBtn', '#approveHomeBtn', '#exportBtn']) {
  const b = $(sel); if (!b) continue;
  b.addEventListener('click', (e) => { if (P && P.demo) { e.stopImmediatePropagation(); e.preventDefault(); toast('This is the demo, so Approve and Export are off here. Everything else works.'); } }, true);
}

/* ---- Player zoom, CapCut-style: the whole frame grows inside the player panel; mini map in the panel corner ---- */
const PZ = { z: 1, x: 0, y: 0 };
(function () {
  const stage = $('#pzStage'), frame = $('#frame'), map = $('#pzMap'), mc = $('#pzMapC'), view = $('#pzView'), pct = $('#pzPct');
  if (!stage || !frame) return;
  const MAX = 6;
  const dims = () => ({ W: frame.offsetWidth, H: frame.offsetHeight, sw: stage.clientWidth, sh: stage.clientHeight });
  function clampPan() {
    const { W, H, sw, sh } = dims(), fw = W * PZ.z, fh = H * PZ.z;
    const mx = Math.max(0, (fw - sw) / 2 + 12), my = Math.max(0, (fh - sh) / 2 + 12);
    PZ.x = fw + 24 > sw ? Math.min(mx, Math.max(-mx, PZ.x)) : 0;
    PZ.y = fh + 24 > sh ? Math.min(my, Math.max(-my, PZ.y)) : 0;
  }
  function apply() {
    clampPan();
    frame.style.transform = PZ.z === 1 ? '' : `translate(${PZ.x}px,${PZ.y}px) scale(${PZ.z})`;
    pct.textContent = Math.round(PZ.z * 100) + '%';
    const { W, H, sw, sh } = dims(), fw = W * PZ.z, fh = H * PZ.z;
    const over = fw > sw + 1 || fh > sh + 1;
    map.classList.toggle('hidden', !over);
    if (over) {  // which part of the frame is on screen, as fractions of the frame
      const l = Math.max(0, ((fw - sw) / 2 - PZ.x) / fw), t = Math.max(0, ((fh - sh) / 2 - PZ.y) / fh);
      const w = Math.min(1 - l, sw / fw), h = Math.min(1 - t, sh / fh);
      Object.assign(view.style, { left: l * 100 + '%', top: t * 100 + '%', width: w * 100 + '%', height: h * 100 + '%' });
      mapLoop();
    }
    if (typeof P !== 'undefined' && P) draw();
  }
  // zoom keeping the point (px, py) — relative to the panel's center — fixed on screen
  function zoomTo(z, px = 0, py = 0) {
    z = Math.max(1, Math.min(MAX, z));
    const ux = (px - PZ.x) / PZ.z, uy = (py - PZ.y) / PZ.z;
    PZ.z = z; PZ.x = px - ux * z; PZ.y = py - uy * z;
    if (z === 1) { PZ.x = 0; PZ.y = 0; }
    apply();
  }
  const rel = (cx, cy) => { const r = stage.getBoundingClientRect(); return [cx - r.left - r.width / 2, cy - r.top - r.height / 2]; };
  window.playerZoomReset = () => zoomTo(1);
  $('#pzIn').onclick = () => zoomTo(PZ.z * 1.25);
  $('#pzOut').onclick = () => zoomTo(PZ.z / 1.25);
  pct.onclick = () => zoomTo(1);
  // trackpad pinch arrives as ctrl+wheel; ⌘/Ctrl+scroll zooms; plain scroll moves around when zoomed in
  stage.addEventListener('wheel', (e) => {
    if (e.ctrlKey || e.metaKey) { e.preventDefault(); zoomTo(PZ.z * Math.exp(-e.deltaY * 0.01), ...rel(e.clientX, e.clientY)); }
    else if (PZ.z > 1) { e.preventDefault(); PZ.x -= e.deltaX; PZ.y -= e.deltaY; apply(); }
  }, { passive: false });
  // touch pinch
  let pinch = null;
  stage.addEventListener('touchstart', (e) => {
    if (e.touches.length !== 2) return;
    const [a, b] = e.touches;
    pinch = { d: Math.hypot(a.clientX - b.clientX, a.clientY - b.clientY), z: PZ.z, c: rel((a.clientX + b.clientX) / 2, (a.clientY + b.clientY) / 2), x: PZ.x, y: PZ.y };
    e.preventDefault();
  }, { passive: false });
  stage.addEventListener('touchmove', (e) => {
    if (!pinch || e.touches.length !== 2) return;
    e.preventDefault();
    const [a, b] = e.touches, d = Math.hypot(a.clientX - b.clientX, a.clientY - b.clientY);
    const c = rel((a.clientX + b.clientX) / 2, (a.clientY + b.clientY) / 2);
    PZ.z = pinch.z; PZ.x = pinch.x + c[0] - pinch.c[0]; PZ.y = pinch.y + c[1] - pinch.c[1];
    zoomTo(pinch.z * d / pinch.d, ...c);
  }, { passive: false });
  stage.addEventListener('touchend', (e) => { if (e.touches.length < 2) pinch = null; });
  // hold Space (or use the middle mouse button) and drag; dragging the empty panel around the frame also moves it
  let space = false;
  addEventListener('keydown', (e) => { if (e.code === 'Space' && PZ.z > 1 && !/INPUT|TEXTAREA|SELECT/.test(document.activeElement?.tagName || '') && !document.activeElement?.isContentEditable) { space = true; stage.classList.add('panning'); } });
  addEventListener('keyup', (e) => { if (e.code === 'Space') { space = false; stage.classList.remove('panning'); } });
  stage.addEventListener('pointerdown', (e) => {
    if (PZ.z <= 1 || e.target.closest('#pzMap')) return;
    const bare = e.target === stage;
    if (!(space || e.button === 1 || bare)) return;
    e.preventDefault(); e.stopPropagation();
    const x0 = e.clientX, y0 = e.clientY, px = PZ.x, py = PZ.y;
    const mv = (ev) => { PZ.x = px + ev.clientX - x0; PZ.y = py + ev.clientY - y0; apply(); };
    const up = () => { removeEventListener('pointermove', mv); removeEventListener('pointerup', up); };
    addEventListener('pointermove', mv); addEventListener('pointerup', up);
  }, true);
  // mini map: click or drag to choose what part of the frame is on screen
  map.addEventListener('pointerdown', (e) => {
    e.preventDefault(); e.stopPropagation();
    const go = (ev) => {
      const r = map.getBoundingClientRect(), { W, H } = dims();
      const u = Math.min(1, Math.max(0, (ev.clientX - r.left) / r.width)), v = Math.min(1, Math.max(0, (ev.clientY - r.top) / r.height));
      PZ.x = -(u - 0.5) * W * PZ.z; PZ.y = -(v - 0.5) * H * PZ.z; apply();
    };
    go(e);
    const up = () => { removeEventListener('pointermove', go); removeEventListener('pointerup', up); };
    addEventListener('pointermove', go); addEventListener('pointerup', up);
  });
  // mini map picture, a few times a second while it's showing
  let looping = false, last = 0;
  function mapLoop() {
    if (looping) return; looping = true;
    const tick = (t) => {
      if (map.classList.contains('hidden')) { looping = false; return; }
      if (t - last > 120) {
        last = t;
        const g = mc.getContext('2d');
        const v = [$('#video2'), $('#video')].find(x => x && x.dataset.shown === '1' && x.videoWidth) || $('#video');
        g.fillStyle = '#000'; g.fillRect(0, 0, mc.width, mc.height);
        try {
          if (v && v.videoWidth) { const s = Math.max(mc.width / v.videoWidth, mc.height / v.videoHeight), w = v.videoWidth * s, h = v.videoHeight * s; g.drawImage(v, (mc.width - w) / 2, (mc.height - h) / 2, w, h); }
          g.drawImage(canvas, 0, 0, mc.width, mc.height);
        } catch (_) {}
      }
      requestAnimationFrame(tick);
    };
    requestAnimationFrame(tick);
  }
  addEventListener('resize', () => { if (PZ.z > 1) apply(); });
})();

/* ---- Save to my clips: the selected clips, exactly as you edited them (speed, quick actions, flip, cuts, mute),
   rendered into ONE new clip in your library. No text (or captions / added sounds unless you ask), so next time
   you just pick it in Build a post instead of redoing the edits. ---- */
(function () {
  const btn = $('#saveClipBtn'); if (!btn) return;
  const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  let m = null, segsNow = [], busy = false;
  // the clips to save: the ones you selected (Shift-click / drag a box), else the clicked clip, else every kept clip
  function pick() {
    let list = msel.filter(x => x.type === 'seg').map(x => P.segments.find(g => g.id === x.id)).filter(g => g && g.keep);
    if (!list.length && sel && sel.type === 'seg') { const g = P.segments.find(x => x.id === sel.id); if (g && g.keep) list = [g]; }
    const all = !list.length;
    if (all) list = P.segments.filter(g => g.keep);
    return { list: [...list].sort(byOrder), all };
  }
  function rangesOf(list) {
    const r = [];
    for (const g of list) {
      if (g.end - g.start < 0.02) continue;
      const mu = !!(P.videoMuted || g.muted);
      const l = r[r.length - 1];
      if (l && Math.abs(l[1] - g.start) < 0.005 && l[2] === spd(g) && l[3] === mu) l[1] = g.end; else r.push([g.start, g.end, spd(g), mu]);
    }
    return r;
  }
  function modal() {
    if (m) return m;
    m = document.createElement('div'); m.id = 'saveClipModal'; m.className = 'modal hidden';
    m.innerHTML = `<div class="modal-card cp-card" role="dialog" aria-modal="true" aria-labelledby="scTitle" style="max-width:440px">
      <div class="cp-head"><h2 id="scTitle">Save to my clips</h2><button class="btn icon sm" id="scX" aria-label="Close">×</button></div>
      <p class="muted small" id="scWhat"></p>
      <div class="cp-row"><label for="scName">Name</label><input id="scName" maxlength="40" style="flex:1"></div>
      <div class="cp-row"><label for="scSec">Section</label><select id="scSec" style="flex:1"></select></div>
      <div class="cp-row"><label for="scProd">Product</label><select id="scProd" style="flex:1"></select></div>
      <label class="check small"><input type="checkbox" id="scPics"> Also keep stickers and pictures</label>
      <label class="check small"><input type="checkbox" id="scSnd"> Also keep sounds I added</label>
      <p class="muted small">Text and captions are left out. Speed, quick actions (zoom, push), flips, cuts and muted parts are kept.</p>
      <div class="sc-prog hidden" id="scProg"><div class="bar"><div id="scBar"></div></div><span class="muted small" id="scLabel"></span></div>
      <div class="row-btns" style="justify-content:flex-end;gap:8px;margin-top:6px"><button class="btn" id="scCancel">Cancel</button><button class="btn primary" id="scSave">Save clip</button></div>
    </div>`;
    document.body.appendChild(m);
    const close = () => { if (busy) { exportCancel = true; return; } m.classList.add('hidden'); };
    m.querySelector('#scX').onclick = close; m.querySelector('#scCancel').onclick = close;
    m.addEventListener('pointerdown', (e) => { if (e.target === m && !busy) close(); });
    m.addEventListener('keydown', (e) => { if (e.key === 'Escape') close(); if (e.key === 'Enter' && e.target.id === 'scName') m.querySelector('#scSave').click(); });
    m.querySelector('#scSave').onclick = save;
    return m;
  }
  async function open() {
    if (!P) return;
    if (!canExport()) { toast("Saving clips needs Google Chrome (it renders the video)."); return; }
    if (!window.tpAddRendered) { toast('Open the Text posts tab once, then try again'); return; }
    const { list, all } = pick();
    if (!list.length) { toast('Nothing is kept on the timeline'); return; }
    segsNow = list;
    modal();
    const lib = window.tpLibrary(), st = await getSettings();
    const len = rangesOf(list).reduce((a, [s, e, sp]) => a + (e - s) / sp, 0);
    $('#scWhat').textContent = all ? `Every kept clip in this video (${fmt(len, true)}). To save just some, Shift-click or drag a box over them on the timeline first.` : `${list.length} clip${list.length > 1 ? 's' : ''} you selected (${fmt(len, true)}), saved as one clip.`;
    const nm = (list[0].text || '').split(' · ').pop() || P.name || 'Edited clip';
    $('#scName').value = (list.length > 1 ? nm + ' combo' : nm).slice(0, 40);
    const sec = $('#scSec'); sec.innerHTML = '';
    for (const x of lib.sections) { const o = document.createElement('option'); o.value = x.id; o.textContent = x.name; sec.append(o); }
    const firstSrc = (P.sources || []).find(x => list[0].start >= x.from - 1e-3 && list[0].start < x.to);
    const srcClip = firstSrc && lib.clips.find(c => 'tp:' + c.id === firstSrc.file);
    sec.value = [st.tpSaveSec, srcClip && srcClip.section].find(v => v && [...sec.options].some(o => o.value === v)) || sec.options[0].value;
    // added sounds are timed to the whole video, so they only come along when you save all of it
    $('#scSnd').checked = false; $('#scSnd').closest('label').classList.toggle('hidden', !all);
    const pr = $('#scProd'); pr.innerHTML = '<option value="">No product</option>';
    for (const p of (st.products || [])) { const o = document.createElement('option'); o.value = p.key; o.textContent = p.name; pr.append(o); }
    pr.value = (P.review && P.review.productKey) || (srcClip && srcClip.product) || '';
    $('#scProg').classList.add('hidden'); $('#scSave').disabled = false;
    m.classList.remove('hidden'); setTimeout(() => $('#scName').select(), 30);
  }
  async function save() {
    if (busy) return;
    busy = true; exportCancel = false; video.pause();
    const name = $('#scName').value.trim() || 'Edited clip', section = $('#scSec').value, product = $('#scProd').value;
    $('#scSave').disabled = true; $('#scProg').classList.remove('hidden');
    const prog = (f, label) => { $('#scBar').style.width = Math.round(f * 100) + '%'; $('#scLabel').textContent = label; };
    try {
      const blob = await renderExport(prog, { ranges: rangesOf(segsNow), bare: true, keepPics: $('#scPics').checked, keepSounds: $('#scSnd').checked });
      const st = await getSettings(); st.tpSaveSec = section; saveSettings();
      await window.tpAddRendered(blob, { name, section, product, from: P.id });
      const secName = (window.tpLibrary().sections.find(x => x.id === section) || {}).name || 'your clips';
      busy = false; m.classList.add('hidden');
      toast(`Saved “${name}” to ${secName}. Pick it in Build a post like any clip.`, 4000);
    } catch (e) {
      busy = false;
      if (String(e.message) === 'cancelled') { m.classList.add('hidden'); return; }
      console.error(e); $('#scLabel').textContent = 'Could not save: ' + (e.message || e); $('#scSave').disabled = false;
    }
  }
  btn.onclick = open;
  window.btSaveToClips = open;
})();

/* ---- Add clip (text posts): pick any clip from any section of your library and slot it in after the current clip ---- */
(function () {
  const btn = $('#addClip'); if (!btn) return;
  const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  let m = null, mode = 'add', where = 0;
  function modal() {
    if (m) return m;
    m = document.createElement('div'); m.id = 'clipPick'; m.className = 'modal hidden';
    m.innerHTML = `<div class="modal-card cp-card" role="dialog" aria-modal="true" aria-labelledby="cpTitle">
      <div class="cp-head"><h2 id="cpTitle">Add a clip</h2><button class="btn icon sm" id="cpX" aria-label="Close">×</button></div>
      <p class="muted small" id="cpWhere"></p>
      <div class="cp-row"><label for="cpSec">Section</label><select id="cpSec"></select></div>
      <div id="cpGrid" class="cp-grid"></div>
    </div>`;
    document.body.appendChild(m);
    const close = () => m.classList.add('hidden');
    m.querySelector('#cpX').onclick = close;
    m.addEventListener('pointerdown', (e) => { if (e.target === m) close(); });
    m.addEventListener('keydown', (e) => { if (e.key === 'Escape') close(); });
    m.querySelector('#cpSec').onchange = async (e) => { const s = await getSettings(); s.tpAddSec = e.target.value; saveSettings(); grid(); };
    return m;
  }
  const fmtD = (s) => `${Math.floor(s / 60)}:${String(Math.round(s % 60)).padStart(2, '0')}`;
  function grid() {
    const lib = window.tpLibrary(), sec = $('#cpSec').value, g = $('#cpGrid');
    const used = new Set((P.sources || []).map(s => s.file.replace(/^tp:/, '')));
    const list = lib.clips.filter(c => sec === '*' || c.section === sec).sort((a, b) => (b.fav ? 1 : 0) - (a.fav ? 1 : 0));
    g.innerHTML = list.length ? '' : '<p class="muted small">No clips in this section yet.</p>';
    for (const c of list) {
      const b = document.createElement('button'); b.className = 'cp-clip' + (used.has(c.id) ? ' used' : ''); b.type = 'button';
      b.title = mode === 'replace' ? 'Swap in this clip' : used.has(c.id) ? 'Already in this post (you can still add it again)' : 'Add this clip';
      b.innerHTML = `<span class="cp-th"><span class="cp-dur">${fmtD(c.dur || 0)}</span>${c.fav ? '<span class="cp-star">★</span>' : ''}${used.has(c.id) ? '<span class="cp-used">In post</span>' : ''}</span><span class="cp-name">${esc(c.name)}</span>`;
      lib.paintThumb(b.querySelector('.cp-th'), c.id);
      b.onclick = () => add(c);
      g.append(b);
    }
  }
  // the clip to swap: the selected clip on the timeline, else the one under the playhead
  function pickedTime() {
    const s = (typeof sel !== 'undefined' && sel && sel.type === 'seg') ? P.segments.find(x => x.id === sel.id) : null;
    const t = curSrc();
    return s && !(t >= s.start && t < s.end) ? (s.start + s.end) / 2 : t;   // playhead wins when it's inside the selected piece
  }
  async function open(md) {
    if (!P) return;
    mode = md === 'replace' ? 'replace' : 'add';
    if (P.kind !== 'textpost' || !Array.isArray(P.sources) || !window.tpInsertClip) { toast('Adding clips works on text posts'); return; }
    modal();
    const lib = window.tpLibrary(), st = await getSettings();
    const sel = $('#cpSec'); sel.innerHTML = '';
    for (const s of lib.sections) { const o = document.createElement('option'); o.value = s.id; o.textContent = `${s.name} (${lib.clips.filter(c => c.section === s.id).length})`; sel.append(o); }
    const all = document.createElement('option'); all.value = '*'; all.textContent = `All clips (${lib.clips.length})`; sel.append(all);
    const demo = lib.sections.find(s => /demo/i.test(s.name));
    sel.value = [st.tpAddSec, demo && demo.id].find(v => v && [...sel.options].some(o => o.value === v)) || sel.options[0].value;
    const t = mode === 'replace' ? pickedTime() : curSrc(), i = Math.max(0, P.sources.findIndex(s => t >= s.from - 1e-6 && t < s.to - 1e-6));
    where = t;
    const sg = P.segments.find(s => Math.abs(s.start - P.sources[i].from) < 0.01);
    const nm = sg && sg.text ? sg.text.split(' · ').pop() : `clip ${i + 1}`;
    $('#cpTitle').textContent = mode === 'replace' ? 'Replace clip' : 'Add a clip';
    $('#cpWhere').textContent = mode === 'replace'
      ? `Swapping out “${nm}” (clip ${i + 1} of ${P.sources.length}). Its text stays and stretches to the new clip's length; everything after it moves to fit.`
      : `It goes in right after the clip you're on${sg && sg.text ? ` (${sg.text.split(' · ')[0]})` : ''}. Text, effects and cuts after it move over to make room.`;
    grid();
    m.classList.remove('hidden');
    setTimeout(() => sel.focus(), 30);
  }
  async function add(c) {
    m.classList.add('hidden');
    if (!canExport()) { toast('Adding clips works in the BestTake Mac app (or Chrome).'); return; }
    if (Player.isPlaying()) Player.pause();
    const rep = mode === 'replace', id = P.id, t = rep ? where : curSrc();
    const verb = rep ? 'Replacing the clip' : 'Adding the clip', fn = rep ? window.tpReplaceClip : window.tpInsertClip;
    exportCancel = false;
    $('#bxLog').textContent = ''; $('#bxLog').classList.add('hidden');
    $('#bxCancel').classList.remove('hidden'); $('#bxClose').classList.add('hidden'); $('#bxDrafts').classList.add('hidden');
    try {
      const r = await fn(id, c.id, t, (f, label) => bx(verb, label, f));
      // finished: release the progress window so exports and other jobs can run
      if (bxMin) bxDone(rep ? 'Clip replaced' : 'Clip added', `${rep ? 'Swapped in' : 'Added'} ${c.name}`); else { bxRunning = false; $('#bxCancel').classList.add('hidden'); $('#bxClose').classList.remove('hidden'); }
      $('#batchModal').classList.add('hidden');
      undoStack.length = 0; redoStack = [];   // the old history points at the old timeline
      await openEditor(id);
      video.currentTime = r.at + 0.01;
      toast(`${rep ? 'Swapped in' : 'Added'} ${c.name}`);
    } catch (e) {
      if (String(e.message) === 'cancelled') { bxRunning = false; $('#bxCancel').classList.add('hidden'); $('#bxClose').classList.remove('hidden'); $('#batchModal').classList.add('hidden'); if (bxMin) bxDone('Cancelled', 'Nothing was changed'); return; }
      console.error(e); bxDone(rep ? 'Couldn’t replace the clip' : 'Couldn’t add the clip', String(e.message || e));
    }
  }
  btn.onclick = () => open('add');
  const rb = $('#replaceClip'); if (rb) rb.onclick = () => open('replace');
  // Duplicate (⌘D) on a clip of a text post: rebuilt with the clip twice
  window.btDupClip = async (t) => {
    if (!canExport()) { toast('Duplicating clips works in the BestTake Mac app (or Chrome).'); return; }
    if (Player.isPlaying()) Player.pause();
    const id = P.id;
    exportCancel = false;
    $('#bxLog').textContent = ''; $('#bxLog').classList.add('hidden');
    $('#bxCancel').classList.remove('hidden'); $('#bxClose').classList.add('hidden'); $('#bxDrafts').classList.add('hidden');
    try {
      const r = await window.tpDuplicateClip(id, t, (f, label) => bx('Duplicating the clip', label, f));
      if (bxMin) bxDone('Clip duplicated', 'The copy is right after it'); else { bxRunning = false; $('#bxCancel').classList.add('hidden'); $('#bxClose').classList.remove('hidden'); }
      $('#batchModal').classList.add('hidden');
      undoStack.length = 0; redoStack = [];
      await openEditor(id);
      video.currentTime = r.at + 0.01;
      toast('Clip duplicated · the copy is right after it');
    } catch (e) {
      if (String(e.message) === 'cancelled') { bxRunning = false; $('#bxCancel').classList.add('hidden'); $('#bxClose').classList.remove('hidden'); $('#batchModal').classList.add('hidden'); if (bxMin) bxDone('Cancelled', 'Nothing was changed'); return; }
      console.error(e); bxDone('Couldn’t duplicate the clip', String(e.message || e));
    }
  };
})();

/* ---- Duplicate (⌘D): copies of the selected text, stickers, pictures and sounds go right after the originals;
   a selected clip of a text post is stitched in twice (its edits come along, its text doesn't) ---- */
function duplicateSelected() {
  if (!P) return;
  const items = msel.length ? msel.slice() : (sel ? [{ type: sel.type, id: sel.id }] : []);
  if (!items.length) { toast('Select something on the timeline first'); return; }
  const ovs = items.filter(m => m.type === 'ov').map(m => P.overlays.find(o => o.id === m.id)).filter(Boolean);
  const snds = items.filter(m => m.type === 'snd').map(m => (P.sounds || []).find(x => x.id === m.id)).filter(Boolean);
  const segs = items.filter(m => m.type === 'seg').map(m => P.segments.find(g => g.id === m.id)).filter(g => g && g.keep);
  if (ovs.length || snds.length) {
    const end = outTime(P.duration || video.duration || 0) || keptTotal();
    const made = [];
    mutate(() => {
      for (const o of ovs) {
        const a = outTime(o.start), b = outTime(o.end), len = Math.max(0.1, b - a);
        const na = Math.min(b, Math.max(0, end - 0.1)), nb = Math.min(end, na + len);
        const c = JSON.parse(JSON.stringify(o)); c.id = uid(); c.start = +srcTime(na).toFixed(3); c.end = +srcTime(nb).toFixed(3);
        if (c.end - c.start < 0.05) c.end = +(c.start + 0.05).toFixed(3);
        P.overlays.push(c); made.push({ type: 'ov', id: c.id });
      }
      for (const x of snds) {
        const a = outTime(x.at), na = Math.min(a + (+x.dur || 1), Math.max(0, end - 0.1));
        const c = JSON.parse(JSON.stringify(x)); c.id = uid(); c.at = +srcTime(na).toFixed(3);
        P.sounds.push(c); made.push({ type: 'snd', id: c.id });
      }
    });
    msel = made.length > 1 ? made : []; sel = made.length === 1 ? { ...made[0] } : null;
    renderAll();
    toast(`Duplicated ${made.length} item${made.length > 1 ? 's' : ''} · the copies are right after the originals`);
    if (!segs.length) return;
  }
  if (segs.length) {
    if (!(P.kind === 'textpost' && Array.isArray(P.sources) && P.sources.length && window.btDupClip)) { toast('Duplicating clips works on text posts. Text, stickers, pictures and sounds duplicate anywhere.'); return; }
    const src = new Set(segs.map(g => P.sources.findIndex(s => (g.start + g.end) / 2 >= s.from && (g.start + g.end) / 2 < s.to)));
    if (src.size > 1) toast('Duplicating one clip at a time: the first one you picked', 3000);
    const g = segs.sort(byOrder)[0];
    window.btDupClip((g.start + g.end) / 2);
  }
}

/* =========================================================
   KEYBOARD SHORTCUTS: one list drives the keys, the hover tips and the ? sheet
   ========================================================= */
const SHORTCUTS = (() => {
  const click = (q) => () => { const el = typeof q === 'string' ? $(q) : q(); if (el && !el.disabled) el.click(); else toast('Not available here'); };
  const tab = (k) => () => { const b = document.querySelector(`.drail button[data-tab="${k}"]`); if (b) b.click(); else toast('Panels are in the side bar on wider screens'); };
  const quick = (act) => () => { const b = document.querySelector(`.qsizes button[data-act="${act}"][data-size="m"]`); if (b) b.click(); };
  const stepSpeed = (dir) => () => {
    const vals = [...$$('.spdchips button')].map(b => +b.dataset.spd).sort((x, y) => x - y);
    const list = speedTargets(); if (!list.length) { toast('Click a clip on the timeline first'); return; }
    const cur = spd(list[0]);
    const to = dir > 0 ? vals.find(v => v > cur + 0.001) : [...vals].reverse().find(v => v < cur - 0.001);
    if (to == null) return;
    setClipSpeed(to); toast(`${list.length > 1 ? list.length + ' clips' : 'Speed'}: ${to}x`, 1200);
  };
  const tlZoom = (d) => () => { const z = $('#zoom'); z.value = Math.max(+z.min, Math.min(+z.max, +z.value + d)); z.dispatchEvent(new Event('input')); };
  const pz = (id) => () => { const b = $(id); if (b) b.click(); };
  // [group, keys shown, label, match(e), run, element(s) that get the hover tip]
  const L = [
    ['Play and move', 'Space', 'Play / pause', null, null, '#playBtn'],
    ['Play and move', '← / →', 'Back / forward one frame (hold ⇧ for 1 second)', null, null],
    ['Play and move', '↑ / ↓', 'Previous / next edit point (cuts, text, stickers, sounds, effects)', null, null],
    ['Play and move', 'H', 'Go to the start', null, null],
    ['Edit', 'S', 'Split at the playhead', null, null, '#splitBtn'],
    ['Edit', 'Q', 'Split and delete everything to the left', null, null],
    ['Edit', 'W', 'Split and delete everything to the right', null, null],
    ['Edit', 'Delete', 'Cut / restore the clip, or delete what’s selected', null, null, '#toggleBtn'],
    ['Edit', 'F', 'Flip (mirror) the clip', (e) => e.code === 'KeyF', () => flipClips(), '#flipBtn'],
    ['Edit', 'M', 'Mute / unmute the clip', (e) => e.code === 'KeyM', () => { const c = targetClip(); if (!c) { toast('Click a clip first'); return; } pushHistory(); c.muted = !c.muted; afterChange(); Player.remix(); toast(c.muted ? 'Clip muted' : 'Clip unmuted', 1200); }, () => document.querySelector('.dclip [data-a=mute]')],
    ['Edit', '[ / ]', 'Slower / faster (the selected clips, or the clip under the playhead)', (e) => e.code === 'BracketLeft' || e.code === 'BracketRight', (e) => stepSpeed(e.code === 'BracketRight' ? 1 : -1)()],
    ['Edit', '⌘Z / ⇧⌘Z', 'Undo / redo', null, null, ['#undoBtn', '#redoBtn']],
    ['Add', 'T', 'Add text', (e) => e.code === 'KeyT', click('#addText'), '#addText'],
    ['Add', 'I', 'Add a picture', (e) => e.code === 'KeyI', () => $('#addImage').click(), () => $('#addImage') && $('#addImage').closest('label')],
    ['Add', 'K', 'Add an animated sticker', (e) => e.code === 'KeyK', click('#addSticker'), '#addSticker'],
    ['Edit', '⌘D', 'Duplicate what’s selected (text, stickers, pictures, sounds, or a text-post clip)', (e) => e.code === 'KeyD' && (e.metaKey || e.ctrlKey) && !e.shiftKey, () => duplicateSelected(), '#dupBtn'],
    ['Add', '⇧S', 'Save the selected clips (with your edits, no text) to your clip library', (e) => e.code === 'KeyS' && e.shiftKey && !e.metaKey && !e.ctrlKey, () => { if (window.btSaveToClips) window.btSaveToClips(); }, '#saveClipBtn'],
    ['Add', 'C', 'Add a clip from any section (text posts)', (e) => e.code === 'KeyC' && !e.shiftKey, () => { const b = $('#addClip'); if (b && !b.classList.contains('hidden')) b.click(); else toast('Adding clips works on text posts'); }, '#addClip'],
    ['Add', '⇧C', 'Replace the selected clip with one from any section (text posts)', (e) => e.code === 'KeyC' && e.shiftKey, () => { const b = $('#replaceClip'); if (b && !b.classList.contains('hidden')) b.click(); else toast('Replacing clips works on text posts'); }, '#replaceClip'],
    ['Quick actions', 'P', 'Punch in (medium) on the clip', (e) => e.code === 'KeyP', quick('punch'), () => document.querySelector('.qsizes button[data-act="punch"][data-size="m"]')],
    ['Quick actions', 'Z', 'Quick zoom (medium) at the playhead', (e) => e.code === 'KeyZ', quick('zoom'), () => document.querySelector('.qsizes button[data-act="zoom"][data-size="m"]')],
    ['Quick actions', 'U', 'Slow push (medium) on the clip', (e) => e.code === 'KeyU', quick('push'), () => document.querySelector('.qsizes button[data-act="push"][data-size="m"]')],
    ['Panels', '⇧1', 'Details', (e) => e.shiftKey && e.code === 'Digit1', tab('details'), () => document.querySelector('.drail [data-tab=details]')],
    ['Panels', '⇧2', 'Text', (e) => e.shiftKey && e.code === 'Digit2', tab('text'), () => document.querySelector('.drail [data-tab=text]')],
    ['Panels', '⇧3', 'Sounds', (e) => e.shiftKey && e.code === 'Digit3', tab('sounds'), () => document.querySelector('.drail [data-tab=sounds]')],
    ['Panels', '⇧4', 'Captions', (e) => e.shiftKey && e.code === 'Digit4', tab('captions'), () => document.querySelector('.drail [data-tab=captions]')],
    ['Panels', '⇧5', 'Quick actions', (e) => e.shiftKey && e.code === 'Digit5', tab('quick'), () => document.querySelector('.drail [data-tab=quick]')],
    ['Panels', '⇧6', 'Frame', (e) => e.shiftKey && e.code === 'Digit6', tab('frame'), () => document.querySelector('.drail [data-tab=frame]')],
    ['Panels', '⇧7', 'Transcript', (e) => e.shiftKey && e.code === 'Digit7', tab('transcript'), () => document.querySelector('.drail [data-tab=transcript]')],
    ['Panels', '⇧8', 'Copy vault (post text & CTAs)', (e) => e.shiftKey && e.code === 'Digit8', tab('copy'), () => document.querySelector('.drail [data-tab=copy]')],
    ['View', 'X', 'Skip cuts on / off', (e) => e.code === 'KeyX', () => { const c = $('#skipCuts'); c.click(); toast(c.checked ? 'Skip cuts: on' : 'Skip cuts: off', 1200); }, () => $('#skipCuts') && $('#skipCuts').closest('label')],
    ['View', 'V', 'TikTok view on / off', (e) => e.code === 'KeyV', click('#ttvBtn'), '#ttvBtn'],
    ['View', 'O', 'Hover preview on / off', (e) => e.code === 'KeyO', click('#hoverBtn')],
    ['View', '= / −', 'Zoom the timeline in / out', (e) => (e.code === 'Equal' || e.code === 'Minus') && !e.shiftKey, (e) => tlZoom(e.code === 'Equal' ? 1 : -1)(), '#zoom'],
    ['View', '⇧+ / ⇧−', 'Zoom the player in / out', (e) => (e.code === 'Equal' || e.code === 'Minus') && e.shiftKey, (e) => pz(e.code === 'Equal' ? '#pzIn' : '#pzOut')(), ['#pzIn', '#pzOut']],
    ['View', '⇧0', 'Player back to full view', (e) => e.shiftKey && e.code === 'Digit0', pz('#pzPct'), '#pzPct'],
    ['Post', '⌘↩', 'Approve & next', (e) => (e.metaKey || e.ctrlKey) && !e.shiftKey && e.key === 'Enter', click('#approveExitBtn')],
    ['Post', '⇧⌘↩', 'Approve & exit (back to your videos)', (e) => (e.metaKey || e.ctrlKey) && e.shiftKey && e.key === 'Enter', () => { const b = $('#approveHomeBtn'); (b && !b.classList.contains('hidden') ? b : $('#approveExitBtn')).click(); }],
    ['Post', '⌘E', 'Export', (e) => (e.metaKey || e.ctrlKey) && e.code === 'KeyE', click('#exportBtn'), '#exportBtn'],
    ['Post', '⇧R', 'Re-run the AI cut', (e) => e.shiftKey && e.code === 'KeyR', click('#recutBtn'), '#recutBtn'],
    ['Help', '?', 'Show these shortcuts', (e) => e.key === '?', () => sheet(), '#kbBtn'],
  ];
  const plain = (e) => !e.metaKey && !e.ctrlKey && !e.altKey;
  // hover tips: keep the button's own words, add the key
  function tips() {
    for (const [, keys, label, , , els] of L) {
      if (!els) continue;
      for (const q of [].concat(els)) {
        const el = typeof q === 'function' ? q() : $(q); if (!el) continue;
        const base = (el.dataset.tipBase != null ? el.dataset.tipBase : (el.dataset.tipBase = (el.getAttribute('title') || el.getAttribute('aria-label') || '').replace(/\s*\((?:[^()]*|\([^()]*\))*\)\s*$/, '') || label));
        const k = Array.isArray(els) && keys.includes(' / ') ? keys.split(' / ')[[].concat(els).indexOf(q)] || keys : keys;
        el.title = `${base} (${k})`;
        el.setAttribute('aria-keyshortcuts', k.replace('⌘', 'Meta+').replace('⇧', 'Shift+'));
      }
    }
  }
  let sh = null;
  function sheet() {
    if (!sh) {
      sh = document.createElement('div'); sh.id = 'kbSheet'; sh.className = 'modal hidden';
      const groups = [...new Set(L.map(r => r[0]))];
      sh.innerHTML = `<div class="modal-card kb-card" role="dialog" aria-modal="true" aria-labelledby="kbT"><div class="kb-head"><h2 id="kbT">Keyboard shortcuts</h2><button class="btn icon sm" id="kbX" aria-label="Close">×</button></div>
        <div class="kb-grid">${groups.map(g => `<section><h3>${g}</h3>${L.filter(r => r[0] === g).map(r => `<div class="kb-row"><span>${r[2]}</span><kbd>${r[1]}</kbd></div>`).join('')}</section>`).join('')}</div>
        <p class="muted small">Number keys 1–9 drop in your sound shortcuts. Shortcuts pause while you type in a box.</p></div>`;
      document.body.append(sh);
      const close = () => sh.classList.add('hidden');
      sh.querySelector('#kbX').onclick = close;
      sh.addEventListener('pointerdown', (e) => { if (e.target === sh) close(); });
      sh.addEventListener('keydown', (e) => { if (e.key === 'Escape' || e.key === '?') { e.preventDefault(); e.stopPropagation(); close(); } });
    }
    sh.classList.remove('hidden'); setTimeout(() => sh.querySelector('#kbX').focus(), 20);
  }
  window.addEventListener('keydown', (e) => {
    if (!P || $('#editor').classList.contains('hidden') || framing || e.repeat && !['BracketLeft', 'BracketRight', 'Equal', 'Minus'].includes(e.code)) return;
    if (document.querySelector('.modal:not(.hidden)')) return;
    const ae = document.activeElement, tag = (ae && ae.tagName) || '';
    if (tag === 'INPUT' && !['checkbox', 'range', 'button'].includes(ae.type) || tag === 'TEXTAREA' || tag === 'SELECT' || (ae && ae.isContentEditable)) return;
    for (const r of L) {
      const [, , , match, run] = r;
      if (!match || !run) continue;
      const needsMod = /⌘/.test(r[1]);
      if (!needsMod && (e.metaKey || e.ctrlKey || e.altKey)) continue;
      if (!needsMod && !/⇧|\?/.test(r[1]) && e.shiftKey && !['Equal', 'Minus'].includes(e.code)) continue;
      if (match(e)) { e.preventDefault(); run(e); return; }
    }
  });
  // a keyboard button in the timeline toolbar opens the sheet
  const redo = $('#redoBtn');
  if (redo && !$('#kbBtn')) {
    const b = document.createElement('button'); b.className = 'tbtn2'; b.id = 'kbBtn'; b.type = 'button'; b.setAttribute('aria-label', 'Keyboard shortcuts'); b.title = 'Keyboard shortcuts';
    b.innerHTML = '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="2" y="6" width="20" height="12" rx="2"/><path d="M6 10h.01M10 10h.01M14 10h.01M18 10h.01M7 14h10"/></svg>';
    b.onclick = sheet;
    const rc = $('#recutBtn'); (rc || redo).after(b);
  }
  return { tips, sheet, list: L };
})();
SHORTCUTS.tips();
setTimeout(() => SHORTCUTS.tips(), 1500);   // buttons other scripts add (TikTok view, side panels)


/* =========================================================
   COPY VAULT PANEL (editor side rail): post text + CTAs from Trakr, one click to drop them on the video
   ========================================================= */
const CopyVault = (() => {
  let q = '', allBrands = false;
  const kinds = () => { const d = Trakr.data(); const ks = d ? [...new Set(d.items.map(i => i.kind))] : []; return { post: ks.find(k => /post/i.test(k)) || 'post_text', cta: ks.find(k => /cta/i.test(k)) || 'cta' }; };
  const baseStyle = () => {
    const ids = (P.tpBase && P.tpBase.texts) || [];
    const o = P.overlays.find(x => x.type === 'text' && ids.includes(x.id)) || P.overlays.find(x => x.type === 'text');
    return o ? { style: o.style, color: o.color, bg: o.bg, size: o.size || 64, x: o.x ?? 0.5, y: o.y ?? 0.3 } : { style: 'box', color: '#111114', bg: '#FFFFFF', size: 64, x: 0.5, y: 0.3 };
  };
  // the stretch of the post a piece of text should cover: the clip under the playhead (text posts), else 3s
  function spanAt(t) {
    const src = P.sources || [];
    const s = src.find(x => t >= x.from - 0.01 && t < x.to);
    return s ? { start: s.from, end: s.to, idx: src.indexOf(s) } : { start: t, end: Math.min(P.duration, t + 3), idx: -1 };
  }
  function use(item, kind) {
    if (!P) return;
    const bl = Trakr.blocks(item.copyText), st = baseStyle(), t = curSrc(), K = kinds();
    const mkText = (text, start, end, y) => ({ id: uid(), type: 'text', v2style: true, text, x: st.x, y: y ?? st.y, size: st.size, color: st.color, bg: st.bg, style: st.style, start: +start.toFixed(3), end: +end.toFixed(3), trakrId: item.id, trakrKind: kind === 'cta' ? K.cta : K.post });
    const selOv = sel && sel.type === 'ov' && P.overlays.find(o => o.id === sel.id && o.type === 'text');
    let firstId = null, msg = '';
    mutate(() => {
      if (kind === 'cta') {
        if (selOv) { selOv.text = item.copyText.trim(); selOv.trakrId = item.id; selOv.trakrKind = K.cta; firstId = selOv.id; msg = 'Swapped in the CTA'; return; }
        const sp = spanAt(t), o = mkText(item.copyText.trim(), Math.max(sp.start, Math.min(t, sp.end - 0.5)), sp.end, Math.min(0.85, st.y + 0.42));
        P.overlays.push(o); firstId = o.id; msg = 'Added the CTA on this clip'; return;
      }
      // post text: one block → the selected text, or a new text on this clip; several blocks → fill the post's texts in order
      if (bl.length <= 1) {
        const txt = item.copyText.trim();
        if (selOv) { selOv.text = txt; selOv.trakrId = item.id; selOv.trakrKind = K.post; firstId = selOv.id; msg = 'Swapped in the post text'; return; }
        const sp = spanAt(t), o = mkText(txt, sp.start, sp.end); P.overlays.push(o); firstId = o.id; msg = 'Added on this clip'; return;
      }
      const ids = (P.tpBase && P.tpBase.texts) || [];
      let slots = P.overlays.filter(o => o.type === 'text' && (ids.length ? ids.includes(o.id) : !o.trakrKind || /post/.test(o.trakrKind))).sort((x, y) => x.start - y.start);
      const src = P.sources || [];
      bl.forEach((b, i) => {
        if (slots[i]) { slots[i].text = b; slots[i].trakrId = item.id; slots[i].trakrKind = K.post; if (!firstId) firstId = slots[i].id; return; }
        // more blocks than texts: put the extra ones over the next clips
        const prev = i ? P.overlays.find(o => o.id === (slots[i - 1] || {}).id) : null;
        const after = prev ? prev.end : t;
        const s = src.find(x => x.from >= after - 0.01) || null;
        const o = s ? mkText(b, s.from, s.to) : mkText(b, Math.min(after, P.duration - 1), Math.min(P.duration, after + 3));
        P.overlays.push(o); slots[i] = o; if (!firstId) firstId = o.id;
      });
      msg = `Filled ${bl.length} text blocks`;
    });
    if (firstId) sel = { type: 'ov', id: firstId };
    renderAll(); toast(msg);
  }
  async function copy(item) {
    try { await navigator.clipboard.writeText(item.copyText); toast('Copied'); }
    catch (e) { const ta = document.createElement('textarea'); ta.value = item.copyText; document.body.append(ta); ta.select(); try { document.execCommand('copy'); toast('Copied'); } catch (er) { toast('Couldn’t copy'); } ta.remove(); }
  }
  function render(box) {
    box = box || $('#cvBox'); if (!box) return;
    box.innerHTML = '';
    const head = document.createElement('div'); head.className = 'cv-head';
    head.innerHTML = '<div class="eyebrow">COPY VAULT</div><span class="spacer"></span><button class="linkbtn cv-ref" type="button">Refresh from Trakr</button>';
    head.querySelector('.cv-ref').onclick = () => Trakr.refreshUI(() => render());
    box.append(head);
    if (!Trakr.data()) {
      const p = document.createElement('p'); p.className = 'muted small'; p.textContent = 'Your post text and CTAs from Trakr show up here.';
      const b = document.createElement('button'); b.className = 'btn full'; b.textContent = 'Connect Trakr'; b.onclick = () => Trakr.refreshUI(() => render());
      box.append(p, b); return;
    }
    const pr = P ? productOf(P, (settingsCache || {}).products || []) : null, brand = pr && pr.brand;
    const sq = document.createElement('input'); sq.type = 'search'; sq.className = 'cv-q'; sq.placeholder = 'Search post text & CTAs'; sq.setAttribute('aria-label', 'Search your copy'); sq.value = q;
    box.append(sq);
    if (brand) {
      const lb = document.createElement('label'); lb.className = 'check small cv-all';
      lb.innerHTML = `<input type="checkbox"${allBrands ? ' checked' : ''}> Show all brands (not just ${brand.replace(/[<>&]/g, '')})`;
      lb.querySelector('input').onchange = (e) => { allBrands = e.target.checked; paint(); };
      box.append(lb);
    }
    const hint = document.createElement('p'); hint.className = 'muted small cv-hint';
    hint.textContent = 'Add puts it on the video: CTAs go on the clip under the playhead, post text with several blocks fills your texts in order. Select a text first to swap it.';
    const lists = document.createElement('div'); box.append(lists, hint);
    const K = kinds(), LR = window.btTPLearned && window.btTPLearned(), fw = P && P.review && P.review.framework;
    const used = (LR && LR.copyUse && fw && LR.copyUse[fw]) || {};
    function section(title, kind, key) {
      const term = q.trim().toLowerCase();
      const rows = Trakr.items(kind, allBrands ? '' : brand).filter(i => !term || i.copyText.toLowerCase().includes(term))
        .sort((x, y) => (used[y.id] || 0) - (used[x.id] || 0));
      const sec = document.createElement('div'); sec.className = 'cv-sec';
      sec.innerHTML = `<div class="cv-h"><span>${title}</span><span class="muted">${rows.length}</span></div>`;
      const list = document.createElement('div'); list.className = 'cv-list';
      if (!rows.length) list.innerHTML = `<div class="muted small cv-none">${term ? 'No matches.' : brand && !allBrands ? 'Nothing for this brand. Try Show all brands.' : 'None saved in Trakr yet.'}</div>`;
      for (const i of rows) {
        const n = Trakr.blocks(i.copyText).length;
        const it = document.createElement('div'); it.className = 'cv-item';
        const tx = document.createElement('div'); tx.className = 'cv-txt'; tx.textContent = i.copyText;
        const meta = document.createElement('div'); meta.className = 'cv-meta';
        meta.textContent = [i.favorite ? '★' : '', (i.brandNames && i.brandNames.length ? i.brandNames.join(', ') : i.brandName) || 'General', n > 1 ? `${n} blocks` : '', used[i.id] ? `used ${used[i.id]}× in this framework` : ''].filter(Boolean).join(' · ');
        const bt = document.createElement('div'); bt.className = 'cv-btns';
        const add = document.createElement('button'); add.className = 'btn sm primary'; add.type = 'button'; add.textContent = 'Add'; add.title = key === 'cta' ? 'Put this CTA on the clip under the playhead (or swap the selected text)' : n > 1 ? 'Fill your texts in order with these blocks' : 'Put this on the clip under the playhead (or swap the selected text)';
        add.onclick = () => use(i, key);
        const cp = document.createElement('button'); cp.className = 'btn sm'; cp.type = 'button'; cp.textContent = 'Copy'; cp.onclick = () => copy(i);
        bt.append(add, cp);
        it.append(tx, meta, bt); list.append(it);
      }
      sec.append(list); return sec;
    }
    function paint() { lists.replaceChildren(section('POST TEXT', K.post, 'post'), section('CTAS', K.cta, 'cta')); }
    sq.oninput = () => { q = sq.value; paint(); };
    paint();
  }
  return { render };
})();

/* ---- fast hover tips: the browser waits 1–2 s before showing a title tooltip (a page can't change that),
   so every title becomes our own tip that shows after 0.2 s ---- */
(function () {
  const tip = document.createElement('div'); tip.id = 'fastTip'; tip.setAttribute('role', 'tooltip'); document.body.appendChild(tip);
  let timer = null, cur = null;
  const hide = () => { clearTimeout(timer); timer = null; cur = null; tip.classList.remove('on'); };
  function place(el) {
    const r = el.getBoundingClientRect(), w = tip.offsetWidth, h = tip.offsetHeight, vw = innerWidth, vh = innerHeight;
    let x = r.left + r.width / 2 - w / 2, y = r.bottom + 6;
    if (y + h > vh - 4) y = r.top - h - 6;
    x = Math.max(4, Math.min(vw - w - 4, x));
    tip.style.left = x + 'px'; tip.style.top = Math.max(4, y) + 'px';
  }
  document.addEventListener('pointerover', (e) => {
    if (e.pointerType && e.pointerType !== 'mouse') return;
    const el = e.target.closest && e.target.closest('[title],[data-tip]');
    if (!el || el === cur) return;
    const t = el.getAttribute('title');
    if (t) { el.dataset.tip = t; el.removeAttribute('title'); }   // no slow browser tooltip on top of ours
    if (!el.dataset.tip) return;
    hide(); cur = el;
    timer = setTimeout(() => { if (cur !== el || !el.isConnected) return; tip.textContent = el.dataset.tip; tip.classList.add('on'); place(el); }, 200);
  });
  document.addEventListener('pointerout', (e) => { if (cur && !(e.relatedTarget && cur.contains(e.relatedTarget))) hide(); });
  ['pointerdown', 'scroll', 'keydown', 'blur'].forEach(ev => window.addEventListener(ev, hide, true));
})();
