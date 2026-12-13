/* =========================================================
   SOUNDS: your sound-effect library + a Sounds lane on the timeline.
   Placed sounds live in P.sounds: {id, sid, name, at (original-video time), off, dur, vol, duck, fin, fout}
   Library: imports are stored as files ('snd:<id>'), the starter pack is generated here (original sounds).
   ========================================================= */
const STARTER = [
  { sid: 'st-riser', name: 'Riser', dur: 2.0 },
  { sid: 'st-whoosh', name: 'Whoosh', dur: 0.6 },
  { sid: 'st-ding', name: 'Ding', dur: 0.9 },
  { sid: 'st-chaching', name: 'Cha-ching', dur: 1.0 },
  { sid: 'st-pop', name: 'Pop', dur: 0.25 },
  { sid: 'st-boom', name: 'Boom', dur: 1.4 },
  { sid: 'st-scratch', name: 'Record scratch', dur: 0.8 },
  { sid: 'st-swish', name: 'Swish in', dur: 0.5 },
];
const SFX = (() => {
  const bufs = new Map();        // sid -> AudioBuffer
  const loading = new Map();
  let tab = 'fav', query = '';
  const lib = () => (settingsCache && settingsCache.sounds) || [];
  const meta = (sid) => STARTER.find(x => x.sid === sid) || lib().find(x => x.sid === sid);
  const favs = () => (settingsCache && settingsCache.soundFavs) || ['st-chaching', 'st-riser', 'st-ding', 'st-whoosh', 'st-pop', 'st-boom'];
  const keyed = () => favs().filter(meta).slice(0, 9);

  /* ---- the starter pack, drawn with Web Audio (no recordings) ---- */
  async function synth(sid) {
    const m = STARTER.find(x => x.sid === sid), sr = 44100;
    const oc = new OfflineAudioContext(2, Math.ceil(sr * m.dur), sr);
    const out = oc.createGain(); out.gain.value = 0.9; out.connect(oc.destination);
    const noise = (len) => { const b = oc.createBuffer(1, Math.ceil(sr * len), sr), d = b.getChannelData(0); for (let i = 0; i < d.length; i++) d[i] = Math.random() * 2 - 1; const s = oc.createBufferSource(); s.buffer = b; return s; };
    const tone = (type, f0, f1, t0, len, g0, curve) => {
      const o = oc.createOscillator(), g = oc.createGain(); o.type = type;
      o.frequency.setValueAtTime(f0, t0); if (f1 !== f0) o.frequency[curve || 'exponentialRampToValueAtTime'](f1, t0 + len);
      g.gain.setValueAtTime(0.0001, t0); g.gain.exponentialRampToValueAtTime(g0, t0 + 0.005); g.gain.exponentialRampToValueAtTime(0.0001, t0 + len);
      o.connect(g).connect(out); o.start(t0); o.stop(t0 + len + 0.02);
    };
    if (sid === 'st-riser') {
      const n = noise(2), bp = oc.createBiquadFilter(), g = oc.createGain();
      bp.type = 'bandpass'; bp.Q.value = 3; bp.frequency.setValueAtTime(300, 0); bp.frequency.exponentialRampToValueAtTime(6000, 1.95);
      g.gain.setValueAtTime(0.001, 0); g.gain.exponentialRampToValueAtTime(0.7, 1.9); g.gain.linearRampToValueAtTime(0, 2);
      n.connect(bp).connect(g).connect(out); n.start(0);
      const o = oc.createOscillator(), og = oc.createGain(); o.type = 'sawtooth';
      o.frequency.setValueAtTime(110, 0); o.frequency.exponentialRampToValueAtTime(880, 1.95);
      og.gain.setValueAtTime(0.001, 0); og.gain.exponentialRampToValueAtTime(0.12, 1.9); og.gain.linearRampToValueAtTime(0, 2);
      o.connect(og).connect(out); o.start(0); o.stop(2);
    } else if (sid === 'st-whoosh' || sid === 'st-swish') {
      const L = m.dur, n = noise(L), bp = oc.createBiquadFilter(), g = oc.createGain();
      bp.type = 'bandpass'; bp.Q.value = 1.2;
      const up = sid === 'st-swish';
      bp.frequency.setValueAtTime(up ? 400 : 2500, 0); bp.frequency.exponentialRampToValueAtTime(up ? 4000 : 300, L);
      g.gain.setValueAtTime(0.001, 0); g.gain.exponentialRampToValueAtTime(0.9, L * (up ? 0.85 : 0.35)); g.gain.exponentialRampToValueAtTime(0.001, L);
      n.connect(bp).connect(g).connect(out); n.start(0);
    } else if (sid === 'st-ding') {
      tone('sine', 1318.5, 1318.5, 0, 0.9, 0.6); tone('sine', 2637, 2637, 0, 0.5, 0.18); tone('triangle', 3951, 3951, 0, 0.25, 0.06);
    } else if (sid === 'st-chaching') {
      // drawer clunk, then two bright bell hits and a little coin shimmer
      const n = noise(0.08), lp = oc.createBiquadFilter(), g = oc.createGain(); lp.type = 'lowpass'; lp.frequency.value = 900;
      g.gain.setValueAtTime(0.8, 0); g.gain.exponentialRampToValueAtTime(0.001, 0.08); n.connect(lp).connect(g).connect(out); n.start(0);
      for (const [t, f] of [[0.12, 2093], [0.3, 2637]]) { tone('sine', f, f, t, 0.7, 0.45); tone('sine', f * 1.5, f * 1.5, t, 0.4, 0.15); tone('square', f * 2.01, f * 2.01, t, 0.12, 0.04); }
      for (let k = 0; k < 7; k++) { const t = 0.32 + k * 0.05 + Math.random() * 0.02, f = 4000 + Math.random() * 2500; tone('sine', f, f, t, 0.12, 0.08); }
    } else if (sid === 'st-pop') {
      tone('sine', 900, 140, 0, 0.12, 0.9);
      const n = noise(0.03), hp = oc.createBiquadFilter(), g = oc.createGain(); hp.type = 'highpass'; hp.frequency.value = 2000;
      g.gain.setValueAtTime(0.25, 0); g.gain.exponentialRampToValueAtTime(0.001, 0.03); n.connect(hp).connect(g).connect(out); n.start(0);
    } else if (sid === 'st-boom') {
      tone('sine', 70, 32, 0, 1.4, 1.0);
      const ws = oc.createWaveShaper(), cv = new Float32Array(256); for (let i = 0; i < 256; i++) { const x = i / 128 - 1; cv[i] = Math.tanh(3 * x); } ws.curve = cv;
      const o = oc.createOscillator(), g = oc.createGain(); o.frequency.setValueAtTime(110, 0); o.frequency.exponentialRampToValueAtTime(40, 0.5);
      g.gain.setValueAtTime(0.6, 0); g.gain.exponentialRampToValueAtTime(0.001, 0.9); o.connect(ws).connect(g).connect(out); o.start(0); o.stop(1);
      const n = noise(0.2), lp = oc.createBiquadFilter(), ng = oc.createGain(); lp.type = 'lowpass'; lp.frequency.value = 400;
      ng.gain.setValueAtTime(0.7, 0); ng.gain.exponentialRampToValueAtTime(0.001, 0.2); n.connect(lp).connect(ng).connect(out); n.start(0);
    } else if (sid === 'st-scratch') {
      const n = noise(0.8), bp = oc.createBiquadFilter(), g = oc.createGain(); bp.type = 'bandpass'; bp.Q.value = 6;
      const pts = [[0, 300], [0.12, 2200], [0.2, 600], [0.34, 2600], [0.46, 500], [0.62, 1800], [0.8, 200]];
      for (const [t, f] of pts) bp.frequency.linearRampToValueAtTime(f, t);
      g.gain.setValueAtTime(0.9, 0); g.gain.linearRampToValueAtTime(0.9, 0.6); g.gain.linearRampToValueAtTime(0, 0.8);
      n.connect(bp).connect(g).connect(out); n.start(0);
    }
    return oc.startRendering();
  }
  async function buffer(sid) {
    if (bufs.has(sid)) return bufs.get(sid);
    if (loading.has(sid)) return loading.get(sid);
    const job = (async () => {
      let b = null;
      if (sid.startsWith('st-')) b = await synth(sid);
      else {
        const blob = await Store.getFile('snd:' + sid);
        if (!blob) return null;
        const ac = new OfflineAudioContext(2, 1, 44100);
        b = await ac.decodeAudioData(await blob.arrayBuffer());
      }
      bufs.set(sid, b); return b;
    })().catch((e) => { console.warn('sound failed to load', sid, e); return null; }).finally(() => loading.delete(sid));
    loading.set(sid, job);
    return job;
  }
  const preload = (sounds) => Promise.all([...new Set((sounds || []).map(s => s.sid))].map(buffer));

  /* ---- library ---- */
  async function importFiles(files) {
    const S = await getSettings(); S.sounds = S.sounds || [];
    let n = 0; const ids = [];
    for (const f of [...files]) {
      if (!/^audio\//.test(f.type) && !/\.(mp3|wav|m4a|aac|ogg|aif|aiff|caf)$/i.test(f.name)) continue;
      const sid = 'u' + uid();
      try {
        const ac = new OfflineAudioContext(2, 1, 44100);
        const b = await ac.decodeAudioData(await f.arrayBuffer());
        await Store.putFile('snd:' + sid, f);
        bufs.set(sid, b);
        S.sounds.push({ sid, name: f.name.replace(/\.[^.]+$/, '').slice(0, 40), dur: +b.duration.toFixed(2), added: Date.now() });
        n++; ids.push(sid);
      } catch (e) { toast(`Couldn't read ${f.name}`); }
    }
    if (n) { await saveSettings(); tab = 'mine'; renderList(); toast(`Added ${n} sound${n > 1 ? 's' : ''}`); }
    return ids;
  }
  async function toggleFav(sid) {
    const S = await getSettings(); const f = favs().slice();
    const i = f.indexOf(sid); if (i >= 0) f.splice(i, 1); else f.push(sid);
    S.soundFavs = f; await saveSettings(); renderList();
  }
  async function removeSound(sid) {
    const m = meta(sid); if (!m || sid.startsWith('st-')) return;
    if (!(await ask(`Remove “${m.name}” from your library? Videos that already use it keep playing it until you close them.`, 'Remove'))) return;
    const S = await getSettings(); S.sounds = S.sounds.filter(x => x.sid !== sid); S.soundFavs = favs().filter(x => x !== sid);
    await saveSettings(); renderList();
  }
  // preview a sound; press its button again (or Esc) to stop
  let auditionNode = null, actxA = null, playingSid = null;
  const PLAY = '<svg width="11" height="11" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M7 5v14l12-7z"/></svg>';
  const STOP = '<svg width="10" height="10" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><rect x="5" y="5" width="14" height="14" rx="2"/></svg>';
  function markPlaying() {
    $$('[data-play-sid]').forEach(b => {
      const on = b.dataset.playSid === playingSid;
      b.innerHTML = on ? STOP : PLAY; b.classList.toggle('on', on);
      b.setAttribute('aria-label', (on ? 'Stop ' : 'Preview ') + (b.dataset.name || 'sound'));
    });
  }
  function stopAudition() {
    try { auditionNode && auditionNode.stop(); } catch (e) {}
    auditionNode = null; playingSid = null; markPlaying();
  }
  async function audition(sid) {
    if (playingSid === sid) { stopAudition(); return; }
    stopAudition();
    const b = await buffer(sid); if (!b) return;
    if (!actxA) actxA = new (window.AudioContext || window.webkitAudioContext)();
    if (actxA.state === 'suspended') actxA.resume();
    const s = actxA.createBufferSource(); s.buffer = b; s.connect(actxA.destination);
    s.onended = () => { if (auditionNode === s) { auditionNode = null; playingSid = null; markPlaying(); } };
    s.start(); auditionNode = s; playingSid = sid; markPlaying();
  }
  window.addEventListener('keydown', (e) => { if (e.key === 'Escape' && playingSid) stopAudition(); });

  /* ---- placing on the timeline ---- */
  async function add(sid, atSrc) {
    if (!P) return;
    const m = meta(sid); if (!m) return;
    const b = await buffer(sid); if (!b) { toast("Couldn't load that sound"); return; }
    let at = atSrc != null ? atSrc : curSrc();
    const sg = segAt(at); if (sg && !sg.keep) { const nk = nextKeep(at); if (nk) at = nk.start; }
    const s = { id: uid(), sid, name: m.name, at: +at.toFixed(3), off: 0, dur: +b.duration.toFixed(3), vol: 0.8, duck: true, fin: 0, fout: 0.05 };
    mutate(() => { P.sounds = P.sounds || []; P.sounds.push(s); });
    sel = { type: 'snd', id: s.id };
    renderAll();
  }
  const selSnd = () => P && sel && sel.type === 'snd' && (P.sounds || []).find(x => x.id === sel.id);

  /* ---- panel ---- */
  function renderList() {
    const box = $('#sndList'); if (!box) return;
    box.innerHTML = '';
    $$('#sndTabs button').forEach(b => b.classList.toggle('on', b.dataset.tab === tab));
    const all = [...STARTER.map(x => ({ ...x, starter: true })), ...lib()];
    let list = tab === 'fav' ? favs().map(meta).filter(Boolean) : tab === 'mine' ? lib() : STARTER;
    if (query) list = all.filter(x => x.name.toLowerCase().includes(query));
    const keys = keyed();
    if (!list.length) {
      const d = document.createElement('div'); d.className = 'muted small';
      d.textContent = tab === 'mine' && !query ? 'No sounds of your own yet. Import MP3s or drop them here.' : tab === 'fav' && !query ? 'Star sounds to keep them here. Your first 9 favorites get keys 1–9.' : 'No sounds match.';
      box.append(d); return;
    }
    for (const m of list) {
      const row = document.createElement('div'); row.className = 'sndrow';
      const pl = document.createElement('button'); pl.className = 'sndplay'; pl.setAttribute('aria-label', 'Preview ' + m.name);
      pl.dataset.playSid = m.sid; pl.dataset.name = m.name;
      pl.innerHTML = playingSid === m.sid ? STOP : PLAY; pl.classList.toggle('on', playingSid === m.sid);
      pl.onclick = () => audition(m.sid);
      const tx = document.createElement('div'); tx.className = 'sndtx';
      const nm = document.createElement('span'); nm.className = 'sndname'; nm.textContent = m.name;
      const mt = document.createElement('span'); mt.className = 'muted small'; mt.textContent = `${m.sid.startsWith('st-') ? 'Starter' : 'Yours'} · ${(+m.dur).toFixed(1)}s`;
      tx.append(nm, mt);
      const ki = keys.indexOf(m.sid);
      const kb = document.createElement('span'); kb.className = 'sndkey'; kb.textContent = ki >= 0 ? String(ki + 1) : ''; kb.title = ki >= 0 ? `Press ${ki + 1} to drop it at the playhead` : '';
      const st = document.createElement('button'); st.className = 'sndstar' + (favs().includes(m.sid) ? ' on' : ''); st.setAttribute('aria-label', (favs().includes(m.sid) ? 'Unstar ' : 'Star ') + m.name);
      st.innerHTML = '<svg width="14" height="14" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M12 3l2.7 5.6 6.1.9-4.4 4.3 1 6.1L12 17l-5.4 2.9 1-6.1-4.4-4.3 6.1-.9z"/></svg>';
      st.onclick = () => toggleFav(m.sid);
      const ad = document.createElement('button'); ad.className = 'btn sm'; ad.textContent = 'Add'; ad.title = 'Add at the playhead';
      ad.onclick = () => add(m.sid);
      row.append(pl, tx, kb, st, ad);
      row.draggable = true; row.title = row.title || 'Drag onto the timeline, or click + to add at the playhead';
      row.addEventListener('dragstart', (e) => { e.dataTransfer.setData('text/bt-sound', m.sid); e.dataTransfer.effectAllowed = 'copy'; });
      if (!m.sid.startsWith('st-')) { row.oncontextmenu = (e) => { e.preventDefault(); removeSound(m.sid); }; row.title = 'Right-click to remove from your library'; }
      box.append(row);
    }
  }
  function renderInspector() {
    const box = $('#sndInspect'); if (!box) return;
    const s = selSnd();
    box.classList.toggle('hidden', !s);
    if (!s) return;
    $('#siName').textContent = s.name;
    $('#siPlay').dataset.playSid = s.sid; $('#siPlay').dataset.name = s.name; markPlaying();
    $('#siWhere').textContent = `at ${fmt(outTime(s.at), true)} · ${s.dur.toFixed(1)}s`;
    $('#siVol').value = Math.round(s.vol * 100); $('#siVolV').textContent = Math.round(s.vol * 100) + '%';
    $('#siDuck').checked = !!s.duck;
    $('#siFin').value = s.fin; $('#siFout').value = s.fout;
  }
  const sset = (k, v, hist) => { const s = selSnd(); if (!s) return; if (hist) pushHistory(); s[k] = v; renderInspector(); renderTimeline(); scheduleSave(); };
  function wire() {
    $('#sndImport').onchange = (e) => { const f = e.target.files; if (f && f.length) importFiles(f); e.target.value = ''; };
    $('#sndSearch').oninput = (e) => { query = e.target.value.trim().toLowerCase(); renderList(); };
    $$('#sndTabs button').forEach(b => b.onclick = () => { tab = b.dataset.tab; query = ''; $('#sndSearch').value = ''; renderList(); });
    const dz = $('#sndDrop');
    dz.addEventListener('dragover', (e) => { e.preventDefault(); e.stopPropagation(); dz.classList.add('over'); });
    dz.addEventListener('dragleave', () => dz.classList.remove('over'));
    dz.addEventListener('drop', (e) => { e.preventDefault(); e.stopPropagation(); dz.classList.remove('over'); importFiles(e.dataTransfer.files); });
    let volHist = false;
    $('#siVol').oninput = (e) => { sset('vol', +e.target.value / 100, !volHist); volHist = true; };
    $('#siVol').onchange = () => { volHist = false; };
    $('#siDuck').onchange = (e) => sset('duck', e.target.checked, true);
    $('#siFin').onchange = (e) => sset('fin', clamp(+e.target.value || 0, 0, 3), true);
    $('#siFout').onchange = (e) => sset('fout', clamp(+e.target.value || 0, 0, 3), true);
    $('#siPlay').onclick = () => { const s = selSnd(); if (s) audition(s.sid); };
    $('#siDel').onclick = () => { const s = selSnd(); if (!s) return; sel = null; mutate(() => { P.sounds = P.sounds.filter(x => x.id !== s.id); }); };
  }

  /* ---- timeline lane ---- */
  function lane(inner, width, X) {
    const l = document.createElement('div'); l.className = 'lane snd'; l.style.width = width + 'px';
    l.addEventListener('pointerdown', laneSeek);
    for (const s of P.sounds || []) {
      const sg = segAt(s.at), cut = !sg || !sg.keep;
      const el = document.createElement('div');
      el.className = 'sndi' + (sel && sel.type === 'snd' && sel.id === s.id ? ' sel' : '') + (cut ? ' cut' : '') + (inMsel('snd', s.id) ? ' msel' : '');
      el.dataset.kind = 'snd'; el.dataset.id = s.id;
      el.style.left = X(s.at) + 'px'; el.style.width = Math.max(10, s.dur * pps) + 'px';
      el.textContent = s.name; el.title = cut ? `${s.name}: sits on footage you cut, so it won't play. Drag it onto a clip.` : `${s.name} · drag to move, pull the right edge to shorten`;
      const hl = document.createElement('div'); hl.className = 'h l';
      const hr = document.createElement('div'); hr.className = 'h r';
      el.append(hl, hr);
      el.addEventListener('pointerdown', (e) => drag(e, s, e.target === hl ? 'l' : e.target === hr ? 'r' : 'm'));
      l.appendChild(el);
    }
    inner.appendChild(l);
  }
  function drag(e, s, mode) {
    e.preventDefault(); e.stopPropagation();
    if (!inMsel('snd', s.id)) msel = [];
    sel = { type: 'snd', id: s.id };
    pushHistory();
    const x0 = e.clientX, a0 = outTime(s.at), off0 = s.off, dur0 = s.dur, outDur = keptTotal();
    const grp = mode === 'm' ? groupOf(s) : null;
    const full = (bufs.get(s.sid) || { duration: s.off + s.dur }).duration;
    let moved = false;
    const move = (ev) => {
      const dt = (ev.clientX - x0) / pps;
      if (Math.abs(ev.clientX - x0) > 2) moved = true;
      if (mode === 'm') { let a = a0 + dt; a += snapOut([a, a + s.dur], s, ev.altKey); s.at = +srcTime(clamp(a, 0, Math.max(0, outDur - 0.05))).toFixed(3); if (grp) grp(outTime(s.at) - a0); }
      if (mode === 'r') { let b = a0 + dur0 + dt; b += snapOut([b], s, ev.altKey); s.dur = +clamp(b - a0, 0.05, full - s.off).toFixed(3); }
      if (mode === 'l') { let a = a0 + dt; a += snapOut([a], s, ev.altKey); const d = clamp(a - a0, -off0, dur0 - 0.05); s.off = +(off0 + d).toFixed(3); s.dur = +(dur0 - d).toFixed(3); s.at = +srcTime(clamp(a0 + d, 0, outDur)).toFixed(3); }
      renderTimeline();
    };
    const up = () => {
      window.removeEventListener('pointermove', move); window.removeEventListener('pointerup', up);
      showSnap(null);
      if (!moved) { undoStack.pop(); seek(s.at + 0.01); }
      renderAll(); scheduleSave();
    };
    window.addEventListener('pointermove', move); window.addEventListener('pointerup', up);
    renderInspector(); markSelected();
  }

  /* ---- preview playback (scheduled on the player's audio clock) ---- */
  let live = [];
  function startPreview(actx, bus, fromSrc, plain) {
    stopPreview(bus);
    if (!actx || !P || !(P.sounds || []).length) return;
    const now = actx.currentTime + 0.02;
    const o0 = plain ? fromSrc : outTime(fromSrc);
    for (const s of P.sounds) {
      const b = bufs.get(s.sid); if (!b) { buffer(s.sid); continue; }
      const sg = segAt(s.at); if (!plain && (!sg || !sg.keep)) continue;
      const so = plain ? s.at : outTime(s.at), end = so + s.dur;
      if (end <= o0 + 0.01) continue;
      const lateBy = Math.max(0, o0 - so), when = now + Math.max(0, so - o0), len = s.dur - lateBy;
      const src = actx.createBufferSource(); src.buffer = b;
      const g = actx.createGain();
      g.gain.setValueAtTime(s.fin > lateBy ? 0 : s.vol, when);
      if (s.fin > lateBy) g.gain.linearRampToValueAtTime(s.vol, when + (s.fin - lateBy));
      if (s.fout > 0) { g.gain.setValueAtTime(s.vol, Math.max(when, when + len - s.fout)); g.gain.linearRampToValueAtTime(0, when + len); }
      src.connect(g).connect(actx.destination);
      src.start(when, s.off + lateBy, len);
      live.push(src);
      if (s.duck && bus) {
        bus.gain.setTargetAtTime(DUCK, when, 0.03);
        bus.gain.setTargetAtTime(1, when + len, 0.06);
      }
    }
  }
  function stopPreview(bus) {
    for (const n of live) { try { n.stop(); } catch (e) {} }
    live = [];
    if (bus) { const t = bus.context.currentTime; bus.gain.cancelScheduledValues(t); bus.gain.setValueAtTime(1, t); }
  }

  /* ---- export: duck the voice and mix the sounds into the finished audio ---- */
  async function mixInto(outCh, sr) {
    const list = (P.sounds || []).filter(s => { const sg = segAt(s.at); return sg && sg.keep; });
    if (!list.length) return;
    const totalN = outCh[0].length, ch = outCh.length;
    const prepared = [];
    for (const s of list) {
      let b = await buffer(s.sid); if (!b) continue;
      if (b.sampleRate !== sr) b = await resampleBuffer(b, sr);
      prepared.push({ s, b, start: Math.round(outTime(s.at) * sr) });
    }
    // 1. ducking curve for your voice (smooth 40 ms edges)
    const duck = new Float32Array(totalN).fill(1), edge = Math.round(0.04 * sr);
    for (const { s, start } of prepared) {
      if (!s.duck) continue;
      const a = start, z = Math.min(totalN, start + Math.round(s.dur * sr));
      for (let i = Math.max(0, a - edge); i < Math.min(totalN, z + edge); i++) {
        const k = i < a ? (a - i) / edge : i >= z ? (i - z) / edge : 0;
        duck[i] = Math.min(duck[i], DUCK + (1 - DUCK) * Math.min(1, k));
      }
    }
    for (let c = 0; c < ch; c++) { const d = outCh[c]; for (let i = 0; i < totalN; i++) d[i] *= duck[i]; }
    // 2. the sounds themselves
    for (const { s, b, start } of prepared) {
      const off = Math.round(s.off * sr), len = Math.min(Math.round(s.dur * sr), b.length - off);
      const fin = Math.max(1, Math.round(s.fin * sr)), fout = Math.max(1, Math.round(s.fout * sr));
      for (let c = 0; c < ch; c++) {
        const src = b.getChannelData(Math.min(c, b.numberOfChannels - 1)), dst = outCh[c];
        for (let k = 0; k < len; k++) {
          const d = start + k; if (d < 0) continue; if (d >= totalN) break;
          const env = s.vol * Math.min(1, s.fin ? k / fin : 1, s.fout ? (len - k) / fout : 1);
          dst[d] += src[off + k] * env;
        }
      }
    }
    // keep it from clipping
    let peak = 0; for (let c = 0; c < ch; c++) { const d = outCh[c]; for (let i = 0; i < totalN; i++) { const v = Math.abs(d[i]); if (v > peak) peak = v; } }
    if (peak > 0.99) { const g = 0.99 / peak; for (let c = 0; c < ch; c++) { const d = outCh[c]; for (let i = 0; i < totalN; i++) d[i] *= g; } }
  }

  function key(e) {
    const n = +e.key; if (!(n >= 1 && n <= 9)) return false;
    const sid = keyed()[n - 1]; if (!sid) return false;
    e.preventDefault(); add(sid); return true;
  }
  return { renderList, renderInspector, wire, lane, preload, startPreview, stopPreview, mixInto, key, add, importFiles };
})();
const DUCK = 0.35;   // your voice drops to 35% under a sound with "Lower my voice" on
SFX.wire();
getSettings().then(() => SFX.renderList());
