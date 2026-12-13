/* BestTake speech worker: on-device speech recognition (sherpa-onnx 1.12.20, zipformer GigaSpeech).
   The engine files (.wasm + .data) come from the person's own download of the sherpa-onnx release.
   in:  {type:'transcribe', id, samples: Float32Array (16 kHz mono)}
   out: {type:'progress'|'status'|'result'|'error', ...}  */
'use strict';
let ready = null, recognizer = null, engine = null;

self.Module = {};

function boot() {
  if (ready) return ready;
  if (!engine) return Promise.reject(new Error('ENGINE_MISSING'));
  ready = (async () => {
    postMessage({ type: 'status', stage: 'init' });
    await new Promise((resolve, reject) => {
      const data = engine.data;
      Module.wasmBinary = engine.wasm;
      Module.getPreloadedPackage = () => data;
      Module.locateFile = (p) => p;
      Module.print = () => {}; Module.printErr = () => {};
      Module.setStatus = () => {};
      Module.onRuntimeInitialized = resolve;
      Module.onAbort = (e) => reject(new Error('Speech engine failed: ' + e));
      importScripts('sherpa-onnx-asr.js', 'sherpa-onnx-vad.js', 'sherpa-onnx-wasm-main-vad-asr.js');
    });
    engine = null; // the engine now lives inside the runtime
    recognizer = new OfflineRecognizer({
      modelConfig: {
        transducer: { encoder: './transducer-encoder.onnx', decoder: './transducer-decoder.onnx', joiner: './transducer-joiner.onnx' },
        tokens: './tokens.txt', modelType: 'transducer', debug: 0, numThreads: 1,
      },
    }, Module);
    postMessage({ type: 'status', stage: 'ready' });
  })();
  ready.catch(() => { ready = null; });
  return ready;
}

function decodeSegment(samples, offsetSec, words) {
  const stream = recognizer.createStream();
  stream.acceptWaveform(16000, samples);
  recognizer.decode(stream);
  const r = recognizer.getResult(stream);
  stream.free();
  const toks = r.tokens || [], ts = r.timestamps || [];
  const segEnd = offsetSec + samples.length / 16000;
  let cur = null;
  for (let i = 0; i < toks.length; i++) {
    const t = toks[i];
    const at = offsetSec + (ts[i] || 0);
    const starts = t.startsWith('▁') || t.startsWith(' ') || !cur;
    const piece = t.replace(/^[▁ ]/, '');
    if (starts) {
      if (cur) words.push(cur);
      cur = { w: piece, start: at, last: at };
    } else { cur.w += piece; cur.last = at; }
  }
  if (cur) words.push(cur);
  // end of each word: up to the next word's start (refined later with the audio envelope)
  for (let i = words.length - 1; i >= 0 && words[i].end === undefined; i--) {
    const nxt = words[i + 1];
    const lim = nxt && nxt.start < segEnd + 0.01 ? nxt.start : segEnd;
    words[i].end = Math.min(lim, words[i].last + 0.4);
  }
}

async function transcribe(id, samples) {
  await boot();
  const vad = createVad(Module, {
    sileroVad: { model: './silero_vad.onnx', threshold: 0.45, minSilenceDuration: 0.3, minSpeechDuration: 0.1, maxSpeechDuration: 18, windowSize: 512 },
    tenVad: { model: '', threshold: 0.5, minSilenceDuration: 0.5, minSpeechDuration: 0.25, maxSpeechDuration: 20, windowSize: 256 },
    sampleRate: 16000, numThreads: 1, provider: 'cpu', debug: 0, bufferSizeInSeconds: 60,
  });
  const words = [];
  const PAD = 0.15;
  const handle = (seg) => {
    // give the recognizer a little context on both sides of the speech
    const s0 = Math.max(0, seg.start - Math.round(PAD * 16000));
    const s1 = Math.min(samples.length, seg.start + seg.samples.length + Math.round(PAD * 16000));
    decodeSegment(samples.subarray(s0, s1), s0 / 16000, words);
  };
  const W = 512;
  for (let i = 0; i + W <= samples.length; i += W) {
    vad.acceptWaveform(samples.subarray(i, i + W));
    while (!vad.isEmpty()) { const seg = vad.front(); vad.pop(); handle(seg); }
    if ((i / W) % 200 === 0) postMessage({ type: 'progress', id, progress: i / samples.length });
  }
  vad.flush();
  while (!vad.isEmpty()) { const seg = vad.front(); vad.pop(); handle(seg); }
  vad.free();
  postMessage({ type: 'result', id, words: words.map(w => ({ w: w.w, start: +w.start.toFixed(3), end: +w.end.toFixed(3) })) });
}

self.onmessage = async (e) => {
  const m = e.data;
  try {
    if (m.type === 'engine') { if (!ready) engine = { wasm: m.wasm, data: m.data }; await boot(); }
    else if (m.type === 'preload') await boot();
    else if (m.type === 'transcribe') await transcribe(m.id, m.samples);
  } catch (err) {
    postMessage({ type: 'error', id: m.id, error: String(err && err.message || err) });
  }
};
