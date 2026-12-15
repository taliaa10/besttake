/* BestTake AI cut engine (runs in the browser).
   best take: when a line is restarted, earlier attempts are cut and the last one kept
   dead air:  silences longer than a threshold are cut (with breathing room left)
   fillers:   um / uh (recognized or detected as short vocal sounds between words) are cut */
'use strict';
const Engine = (() => {
  const FILLERS = new Set(['um', 'umm', 'uhm', 'uh', 'uhh', 'er', 'erm', 'hmm', 'hm', 'mm', 'mmm', 'ah', 'ahh', 'eh']);
  const RESTART_CUES = ['start over', 'let me start', 'let me redo', 'redo that', 'one more time', 'try that again',
    'take two', 'hold on', 'wait wait', 'scratch that', 'cut that', 'do that again', 'from the top'];
  const DEFAULTS = { best_take: true, remove_silence: true, remove_fillers: true, aggressive_fillers: false, min_silence: 0.12, padding: 0.04, overlap_audio: true, v: 13 };
  const norm = (w) => String(w).toLowerCase().replace(/[^a-z0-9']/g, '');

  /* ---- clean up recognizer output using the audio envelope (100 values / s) ---- */
  function levels(env) {
    const s = [...env].sort((a, b) => a - b);
    const q = (p) => s[Math.min(s.length - 1, Math.floor(p * s.length))] || 0;
    const floor = q(0.1), loud = q(0.9);
    return { floor, loud, thr: floor + 0.12 * (loud - floor) };
  }
  function prepare(raw, env) {
    const words = raw.map(w => ({ w: String(w.w).toLowerCase(), start: w.start, end: w.end }));
    const { thr } = levels(env || []);
    const at = (t) => (env && env[Math.floor(t * 100)]) || 0;
    // tighten word ends where a pause follows
    for (let i = 0; i < words.length; i++) {
      const w = words[i];
      let e = w.start + 0.1;
      for (let t = w.start + 0.08; t <= w.end; t += 0.01) if (at(t) >= thr) e = t + 0.05;
      w.end = Math.max(w.start + 0.08, Math.min(w.end, e));
    }
    // vocal sounds between words that weren't recognized as words = um / uh
    const out = [];
    for (let i = 0; i < words.length; i++) {
      out.push(words[i]);
      const a = words[i], b = words[i + 1];
      if (!b || b.start - a.end < 0.3 || !env) continue;
      let runStart = null;
      for (let t = a.end + 0.05; t <= b.start - 0.04; t += 0.01) {
        const on = at(t) >= thr * 1.3;
        if (on && runStart === null) runStart = t;
        if ((!on || t + 0.01 > b.start - 0.04) && runStart !== null) {
          if (t - runStart >= 0.14) out.push({ w: 'um', start: +runStart.toFixed(3), end: +t.toFixed(3), auto: true });
          runStart = null;
        }
      }
    }
    // readable casing
    let prevEnd = -9;
    for (const w of out) {
      if (w.auto) continue;
      w.w = w.w.replace(/^i(?=$|')/, 'I');
      if (w.start - prevEnd > 0.7) w.w = w.w.charAt(0).toUpperCase() + w.w.slice(1);
      prevEnd = w.end;
    }
    return out.sort((x, y) => x.start - y.start);
  }

  function lcs(a, b) {
    const dp = Array.from({ length: a.length + 1 }, () => new Array(b.length + 1).fill(0));
    for (let i = 1; i <= a.length; i++) for (let j = 1; j <= b.length; j++)
      dp[i][j] = a[i - 1] === b[j - 1] ? dp[i - 1][j - 1] + 1 : Math.max(dp[i - 1][j], dp[i][j - 1]);
    return dp[a.length][b.length];
  }
  // a = earlier phrase, b = later: is a an attempt at the start of b?
  function isRetake(a, b) {
    if (!a.length || !b.length) return false;
    if (a.length === 1) return b.length > 1 && a[0] === b[0];
    if (lcs(a, b.slice(0, a.length + 2)) / a.length < (a.length <= 4 ? 0.75 : 0.6)) return false;
    return b.slice(0, 3).includes(a[0]) || (a.length > 1 && b.slice(0, 3).includes(a[1]));
  }
  // two phrases are attempts at the same line
  function similar(a, b) {
    if (isRetake(a, b) || isRetake(b, a)) return true;
    return Math.min(a.length, b.length) >= 2 && lcs(a, b) / Math.max(a.length, b.length) >= 0.55;
  }
  const isCue = (toks) => toks.length <= 7 && RESTART_CUES.some(c => toks.join(' ').includes(c));

  function phrasesOf(words) {
    const phrases = []; let cur = [], prev = null;
    words.forEach((w, i) => {
      if (w.auto || FILLERS.has(norm(w.w)) || !norm(w.w)) return;
      if (cur.length && prev !== null && w.start - words[prev].end > 0.45) { phrases.push(cur); cur = []; }
      cur.push(i); prev = i;
    });
    if (cur.length) phrases.push(cur);
    // split where the speaker restarts the line without pausing ("and last but... and last but...")
    const split = [], restarted = new Set();
    for (const p of phrases) {
      const t = p.map(i => norm(words[i].w));
      let s0 = 0;
      for (let k = s0 + 2; k < p.length - 1; k++) {
        const a = t.slice(s0, s0 + 3), b = t.slice(k, k + 3);
        if (b.length >= 2 && ((a[0] === b[0] && lcs(a, b) >= 2) || (a[1] === b[1] && a[2] && a[2] === b[2]))) { split.push(p.slice(s0, k)); s0 = k; k = s0 + 1; restarted.add(p[s0]); }
      }
      split.push(p.slice(s0));
    }
    phrases.length = 0; phrases.push(...split);
    return phrases.map(idx => ({ idx, restart: restarted.has(idx[0]), toks: idx.map(i => norm(words[i].w)), start: words[idx[0]].start, end: words[idx[idx.length - 1]].end }));
  }

  /* Find back-to-back takes of the same line. A take can span 1-3 phrases
     (when a line has a pause in it). Returns [{takes:[{phrases:[pi..], start, end, text}], sig}] */
  function takeGroups(words) {
    const ph = phrasesOf(words);
    const cue = ph.map(p => isCue(p.toks));
    const real = ph.map((p, i) => i).filter(i => !cue[i]);
    const groups = [];
    let r = 0;
    while (r < real.length) {
      let found = null;
      for (let k = r + 1; k < Math.min(r + 4, real.length); k++)
        if (similar(ph[real[r]].toks, ph[real[k]].toks) || (k === r + 1 && ph[real[k]].restart)) { found = k; break; }
      if (found === null) { r++; continue; }
      const L = found - r;
      const takes = [real.slice(r, found)];
      let next = found;
      while (next < real.length) {
        const block = real.slice(next, next + L);
        const pairs = block.map((pi, x) => similar(ph[takes[0][x] ?? takes[0][0]].toks, ph[pi].toks));
        const restartOk = L === 1 && ph[block[0]].restart && block[0] === real[real.indexOf(takes[takes.length - 1][0]) + 1];
        if (!restartOk && !similar(ph[takes[takes.length - 1][0]].toks, ph[block[0]].toks) && !similar(ph[takes[0][0]].toks, ph[block[0]].toks)) break;
        if (L > 1 && pairs.filter(Boolean).length < Math.ceil(L / 2)) break;
        takes.push(block); next += block.length;
      }
      if (takes.length >= 2) {
        const t = takes.map(b => {
          const ws = b.flatMap(pi => ph[pi].idx);
          return { phrases: b, start: ph[b[0]].start, end: ph[b[b.length - 1]].end, text: ws.map(i => words[i].w).join(' '), toks: b.flatMap(pi => ph[pi].toks) };
        });
        groups.push({ takes: t, sig: t.map(x => x.text).join(' | ') });
        r = next;
      } else r++;
    }
    return { groups, phrases: ph, cue };
  }

  /* Score each take on what we can measure: finished the line, clean delivery, pacing. */
  function scoreTakes(groups, words) {
    const rates = [];
    for (const g of groups) for (const t of g.takes) rates.push(t.toks.length / Math.max(0.3, t.end - t.start));
    const medRate = rates.sort((a, b) => a - b)[Math.floor(rates.length / 2)] || 2.5;
    for (const g of groups) {
      const clean = (tk) => tk.filter((x, i) => x !== tk[i - 1]);
    const ref = g.takes.map(t => clean(t.toks)).sort((a, b) => b.length - a.length)[0];
      g.takes.forEach((t, ti) => {
        const inside = words.filter(w => (w.start + w.end) / 2 >= t.start - 0.05 && (w.start + w.end) / 2 <= t.end + 0.05);
        const fillers = inside.filter(w => w.auto || FILLERS.has(norm(w.w))).length;
        let stutters = 0, gaps = 0;
        const sp = inside.filter(w => !w.auto && !FILLERS.has(norm(w.w)));
        for (let i = 1; i < sp.length; i++) {
          if (norm(sp[i].w) === norm(sp[i - 1].w)) stutters++;
          if (sp[i].start - sp[i - 1].end > 0.8) gaps++;
        }
        const complete = lcs(clean(t.toks), ref) / ref.length;
        const rate = t.toks.length / Math.max(0.3, t.end - t.start);
        const paceOff = Math.min(1, Math.abs(rate - medRate) / medRate);
        let score = 100 * complete - 8 * fillers - 6 * stutters - 5 * gaps - 15 * paceOff + (ti === g.takes.length - 1 ? 4 : 0);
        Object.assign(t, { fillers, stutters, gaps, complete: +complete.toFixed(2), pace: +rate.toFixed(2), score: Math.round(score), dur: +(t.end - t.start).toFixed(2) });
      });
      g.localBest = g.takes.reduce((b, t, i, a) => (t.score > a[b].score ? i : b), 0);
    }
    return groups;
  }

  /* picks: [{sig, best (index or -1 = keep all), reason, by}] from Claude / earlier runs */
  function analyze(words, picks) {
    const { groups, phrases, cue } = takeGroups(words);
    scoreTakes(groups, words);
    groups.forEach((g, gi) => {
      const p = (picks || []).find(x => x.sig === g.sig) || (picks || [])[gi];
      if (p && p.sig === g.sig && (p.best === -1 || (p.best >= 0 && p.best < g.takes.length))) { g.best = p.best; g.reason = p.reason || ''; g.by = p.by || 'claude'; }
      else { g.best = g.localBest; g.reason = describe(g.takes[g.localBest], g.takes); g.by = 'auto'; }
    });
    return { groups, phrases, cue };
  }
  function describe(t, all) {
    const bits = [];
    if (t.complete === 1) bits.push('finished the line');
    if (!t.fillers && all.some(x => x.fillers)) bits.push('no ums');
    if (!t.stutters && all.some(x => x.stutters)) bits.push('no stumbles');
    if (!bits.length) bits.push('cleanest delivery');
    return bits.join(', ');
  }

  // ai = {sig, cuts:[[from, to, why]]} — word ranges Claude chose to cut
  const sigOf = (words) => `${words.length}:${words.length ? words[0].start + ':' + words[words.length - 1].end : ''}`;
  function aiValid(ai, words) { return !!(ai && ai.sig === sigOf(words) && Array.isArray(ai.cuts)); }
  // move a cut's edges (up to 3 words) to the nearest spot where speech naturally breaks
  function snapRange(words, a, b) {
    const gapBefore = (i) => i <= 0 ? 9 : words[i].start - words[i - 1].end;
    const gapAfter = (i) => i >= words.length - 1 ? 9 : words[i + 1].start - words[i].end;
    const best = (from, to, score) => { let bi = null, bs = 0.25; for (let i = from; i <= to; i++) { if (i < 0 || i >= words.length) continue; const sc = score(i); if (sc > bs) { bs = sc; bi = i; } } return bi; };
    if (gapBefore(a) < 0.12) { const i = best(a - 2, a + 2, gapBefore); if (i !== null && i <= b) a = i; }
    if (gapAfter(b) < 0.12) { const i = best(b - 2, b + 2, gapAfter); if (i !== null && i >= a) b = i; }
    return [a, b];
  }
  function tag(words, s, picks, ai) {
    const fill = new Set(FILLERS); if (s.aggressive_fillers) fill.add('like');
    const tags = words.map(w => (s.remove_fillers && (w.auto || fill.has(norm(w.w)))) ? 'filler' : null);
    let info = { groups: [] };
    if (s.best_take && aiValid(ai, words)) {
      for (const [a0, b0] of ai.cuts) {
        const [a, b] = ai.exact ? [a0, b0] : snapRange(words, a0, b0);
        for (let i = a; i <= b && i < words.length; i++) tags[i] = 'retake';
      }
      const ph = phrasesOf(words);
      ph.forEach(p => { if (isCue(p.toks)) p.idx.forEach(i => tags[i] = 'retake'); });
    } else if (s.best_take) {
      info = analyze(words, picks);
      info.phrases.forEach((p, pi) => { if (info.cue[pi]) p.idx.forEach(i => tags[i] = 'retake'); });
      for (const g of info.groups) {
        if (g.best === -1) continue;
        g.takes.forEach((t, ti) => {
          if (ti === g.best) return;
          words.forEach((w, i) => { const m = (w.start + w.end) / 2; if (m >= t.start - 0.01 && m <= t.end + 0.01) tags[i] = 'retake'; });
        });
      }
    }
    tag.lastInfo = info;
    return tags;
  }

  /* Tighten with the audio itself: inside everything we keep, find stretches where the
     volume drops to room level and cut them, leaving only a few frames of air (TikTok pacing).
     wave = peak levels, 50 per second (0..1). */
  /* Tighten so every clip starts and stops on your words.
     Anything between words that isn't speech (moving around, product noise, breaths)
     is cut; the audio level is only used to catch the very start and end of each word. */
  function tighten(segs, wave, duration, s, words, voice) {
    const spoken = (words || []).filter(w => !w.auto);
    if (!s.remove_silence || !spoken.length || !wave || wave.length < 10) return segs;
    const R = 50, n = wave.length;
    const sm = new Array(n);
    for (let i = 0; i < n; i++) { let a = 0, c = 0; for (let k = i - 1; k <= i + 1; k++) if (k >= 0 && k < n) { a += wave[k]; c++; } sm[i] = a / c; }
    const sorted = [...sm].sort((a, b) => a - b);
    const q = (p) => sorted[Math.min(sorted.length - 1, Math.floor(p * sorted.length))];
    const floor = q(0.1), loud = q(0.92);
    if (loud - floor < 0.04) return segs;
    const thr = floor + 0.1 * (loud - floor);
    // 1. islands of sound
    const islands = []; let st = null;
    for (let i = 0; i <= n; i++) {
      const on = i < n && sm[i] >= thr;
      if (on && st === null) st = i;
      if (!on && st !== null) { islands.push([st / R, i / R]); st = null; }
    }
    const joined = [];
    for (const [a, b] of islands) {
      if (joined.length && a - joined[joined.length - 1][1] < 0.12) joined[joined.length - 1][1] = b;
      else joined.push([a, b]);
    }
    // words the speech engine placed in silence belong to the nearest sound (timestamps drift a bit)
    const midOf = new Map();
    for (const w of spoken) {
      let m = (w.start + w.end) / 2;
      if (!joined.some(([a, b]) => m >= a && m <= b)) {
        let best = null, bd = 0.4;
        for (const [a, b] of joined) { const d = m < a ? a - m : m - b; if (d < bd) { bd = d; best = [a, b]; } }
        if (best) m = Math.min(best[1], Math.max(best[0], m));
      }
      midOf.set(w, m);
    }
    // 2. keep only sound that belongs to your words; trim noise attached before/after them
    const LEAD = 0.07, TAIL = 0.1, PAD = 0.03, NEAR = 0.3;
    // where the voice really comes in near a word's start: the sharpest jump in loudness.
    // Rustling or a box being moved before the word ramps up slowly; a voice jumps.
    const V = voice || [], hasV = V.length > 10;
    const voiceStart = (t0, t1) => {           // first run of voice (60ms+) in the window
      for (let i = Math.max(0, Math.round(t0 * R)); i <= Math.round(t1 * R) && i + 1 < V.length; i++) if (V[i] && V[i + 1]) return i / R;
      return null;
    };
    const voiceEnd = (t) => {                  // where the voice that carries the last word stops
      let i = Math.min(V.length - 1, Math.round(t * R)), lim = Math.round((t - 0.6) * R);
      while (i > lim && i > 0 && !V[i]) i--;
      if (!V[i]) return null;
      const top = Math.min(V.length - 1, Math.round((t + 0.4) * R));
      while (i < top && (V[i + 1] || V[i + 2])) i++;
      return (i + 1) / R;
    };
    const onset = (t) => {
      let bi = -1, br = 0.25 * (loud - floor);
      for (let i = Math.max(1, Math.round((t - 0.1) * R)); i <= Math.min(n - 2, Math.round((t + 0.12) * R)); i++) {
        const rise = Math.max(sm[i + 1], sm[i]) - sm[i - 1];
        if (rise > br) { br = rise; bi = i; }
      }
      return bi < 0 ? t : Math.min(t + 0.05, Math.max(t - 0.1, bi / R));
    };
    const out = [];
    for (const g of segs) {
      if (!g.keep) { out.push(g); continue; }
      const ws = spoken.filter(w => { const m = (w.start + w.end) / 2; return m >= g.start && m < g.end; });
      const spans = [];
      for (const [ia, ib] of joined) {
        const a0 = Math.max(ia, g.start), b0 = Math.min(ib, g.end);
        if (b0 - a0 < 0.04) continue;
        const hit = ws.filter(w => w.end + NEAR > a0 && w.start - NEAR < b0);
        if (!hit.length) continue;                       // sound with no words in it: movement, product noise
        const first = Math.min(...hit.map(w => w.start)), last = Math.max(...hit.map(w => w.end));
        let a = Math.max(a0, onset(first) - LEAD) - PAD, b = Math.min(b0, last + TAIL) + PAD;
        if (hasV) {
          // start where the voice starts, end where it ends (a little room for s, t, k sounds)
          const vs = voiceStart(first - 0.15, Math.min(first + 0.6, last)), ve = voiceEnd(last);
          // with overlapping audio the picture cuts tight on the voice; the soft start and the
          // ring-out of each word still play, layered over the neighbouring clip
          const ov = s.overlap_audio !== false;
          if (vs !== null) a = Math.max(a, Math.max(a0, vs - (ov ? 0.04 : 0.09)) - PAD);
          if (ve !== null) b = Math.min(b0 + PAD, Math.max(b, Math.min(b0, ve + (ov ? 0.05 : 0.1)) + PAD), Math.max(ve + (ov ? 0.08 : 0.18), last - 0.15) + PAD);
        }
        spans.push([Math.max(g.start, a), Math.min(g.end, b)]);
      }
      const keep = [];
      // drop slivers: a tiny bit of sound with no word in it isn't worth a clip
      const good = spans.filter(([a, b]) => b - a >= 0.25 || ws.some(w => { const m = midOf.get(w); return m >= a && m <= b; }));
      spans.length = 0; spans.push(...good);
      for (const [a, b] of spans.sort((x, y) => x[0] - y[0])) {
        const prev = ws.filter(w => w.end <= a + 0.05).sort((x, y) => y.end - x.end)[0];
        if (keep.length && (a - keep[keep.length - 1][1] < 0.1 || naturalPause(a - keep[keep.length - 1][1], prev))) keep[keep.length - 1][1] = Math.max(keep[keep.length - 1][1], b);
        else keep.push([a, b]);
      }
      if (!keep.length) { out.push({ ...g, keep: false, reason: 'silence' }); continue; }
      let t = g.start;
      for (let [a, b] of keep) {
        if (a < t) a = t;
        if (b - a < 0.12) continue;
        if (a - t > 0.02) out.push({ ...g, start: t, end: a, keep: false, reason: 'silence' });
        else a = t;
        out.push({ ...g, start: a, end: b, keep: true, reason: g.reason });
        t = b;
      }
      if (g.end - t > 0.001) out.push({ ...g, start: t, end: g.end, keep: false, reason: 'silence' });
    }
    // merge neighbours that are both cut
    const merged = [];
    for (const g of out) {
      const last = merged[merged.length - 1];
      if (last && !last.keep && !g.keep) { last.end = g.end; if (last.reason === 'silence') last.reason = g.reason; }
      else merged.push({ ...g, start: +g.start.toFixed(3), end: +g.end.toFixed(3) });
    }
    return merged;
  }

  // A short breath between words is part of how you talk, not dead air: cutting 0.1 s out of
  // "dirt, oil, sebum" makes a list sound choppy. Pauses under 0.25 s always stay, and after a
  // comma (a list, a clause) pauses up to 0.6 s stay.
  function naturalPause(gap, w) {
    if (gap < 0.25) return true;
    const t = w && String(w.w || '').trim();
    return !!t && gap < 0.6 && /[,;:]$/.test(t);
  }
  function build(words, duration, settings, picks, ai, wave, voice) {
    const s = { ...DEFAULTS, ...(settings || {}) };
    words = [...words].sort((a, b) => a.start - b.start);
    if (!(duration > 0)) return [];
    if (!words.length) return number(tighten([seg(0, duration, true, 'keep')], wave, duration, s), words);
    const tags = tag(words, s, picks, ai);
    const pad = +s.padding, minSil = +s.min_silence;
    const iv = []; let lastKept = null;
    words.forEach((w, i) => {
      if (tags[i]) return;
      const prevEnd = i > 0 ? words[i - 1].end : 0, nextStart = i + 1 < words.length ? words[i + 1].start : duration;
      const st = Math.max(0, w.start - Math.min(pad, Math.max(0, (w.start - prevEnd) / 2)));
      const en = Math.min(duration, w.end + Math.min(pad, Math.max(0, (nextStart - w.end) / 2)));
      const contiguous = lastKept === i - 1;
      const gap = lastKept !== null ? w.start - words[lastKept].end : null;
      if (iv.length && contiguous && (!s.remove_silence || gap <= minSil || naturalPause(gap, words[lastKept]))) iv[iv.length - 1][1] = Math.max(iv[iv.length - 1][1], en);
      else iv.push([st, en]);
      lastKept = i;
    });
    if (!s.remove_silence && iv.length) { iv[0][0] = 0; iv[iv.length - 1][1] = duration; }
    const segs = []; let t = 0;
    for (let [a, b] of iv) {
      if (a - t > 0.04) segs.push(seg(t, a, false, reason(words, tags, t, a)));
      else if (segs.length) segs[segs.length - 1].end = a;
      else a = 0;
      segs.push(seg(a, b, true, 'keep'));
      t = b;
    }
    if (duration - t > 0.04) segs.push(seg(t, duration, false, reason(words, tags, t, duration)));
    else if (segs.length) segs[segs.length - 1].end = duration;
    if (!segs.length) segs.push(seg(0, duration, false, 'retake'));
    return number(tighten(segs, wave, duration, s, words, voice), words);
  }
  function reason(words, tags, a, b) {
    const inside = words.map((w, i) => ((w.start + w.end) / 2 >= a && (w.start + w.end) / 2 < b) ? tags[i] : null);
    return inside.includes('retake') ? 'retake' : inside.includes('filler') ? 'filler' : 'silence';
  }
  const seg = (a, b, keep, r) => ({ start: +a.toFixed(3), end: +b.toFixed(3), keep, reason: r, text: '' });
  function number(segs, words) { segs.forEach((s, i) => s.id = i); fillText(segs, words); return segs; }
  function fillText(segs, words) {
    for (const s of segs) s.text = words.filter(w => { const m = (w.start + w.end) / 2; return m >= s.start && m < s.end; })
      .map(w => w.auto ? '[um]' : w.w).join(' ');
    return segs;
  }
  // the speech split into attempts (at pauses and at restarts) for Claude to choose from
  function chunksOf(words) {
    // a pause inside a sentence isn't a new attempt: a piece that starts lowercase (the speech
    // engine only capitalises after a real stop) rejoins the piece before it
    const ph = [];
    for (const p of phrasesOf(words)) {
      const prev = ph[ph.length - 1], w0 = words[p.idx[0]].w;
      const again = prev && prev.heads.some(h => h[0] === p.toks[0] && (p.toks.length < 2 || h[1] === p.toks[1]));   // saying the line again
      if (prev && !p.restart && !again && /^[a-z]/.test(w0) && p.start - prev.end < 0.9) { prev.idx.push(...p.idx); prev.toks.push(...p.toks); prev.end = p.end; prev.heads.push(p.toks.slice(0, 2)); }
      else ph.push({ idx: [...p.idx], toks: [...p.toks], start: p.start, end: p.end, heads: [p.toks.slice(0, 2)] });
    }
    // ...and a line said again without a stop ("...smooth the cool this is basically...") is a new attempt
    const fin = [];
    for (const p of ph) {
      let s0 = 0;
      for (let k = 2; k + 1 < p.toks.length; k++) {
        if (k - s0 >= 2 && p.toks[k] === p.toks[s0] && p.toks[k + 1] === p.toks[s0 + 1] && (p.toks[s0 + 2] === undefined || p.toks[k + 2] === undefined || p.toks[k + 2] === p.toks[s0 + 2])) {
          fin.push({ idx: p.idx.slice(s0, k), toks: p.toks.slice(s0, k) }); s0 = k;
        }
      }
      fin.push({ idx: p.idx.slice(s0), toks: p.toks.slice(s0) });
    }
    for (const p of fin) { p.start = words[p.idx[0]].start; p.end = words[p.idx[p.idx.length - 1]].end; }
    return fin.map((p, i) => ({ id: i, idx: p.idx, toks: p.toks, start: p.start, end: p.end, text: p.idx.map(k => words[k].w).join(' ') }));
  }
  return { DEFAULTS, FILLERS, prepare, build, analyze, fillText, norm, sigOf, chunksOf, lcs };
})();
