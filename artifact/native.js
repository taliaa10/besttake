/* =========================================================
   NATIVE RENDERER (FFmpeg, in the BestTake Mac app)
   Why: the browser renderer decodes footage in the page's video player (8-bit, the browser's own HDR
   tone-mapping), redraws every frame on a canvas, and encodes with the Mac's fast hardware encoder.
   Each step costs detail and color. This renders once, straight from your original files:
     - FFmpeg decodes the originals itself (HEVC, 10-bit, HDR / Dolby Vision base layer, any frame rate)
     - HDR (HLG / PQ) is tone-mapped to SDR Rec.709 once; SDR keeps its colors, tagged Rec.709
     - resizing and zooms use Lanczos, straight from the original pixels to the final size
     - text, captions and images are drawn by BestTake at the final size (1080×1920 or 4K) as
       transparent pictures, then laid over the video, so they stay sharp
     - one encode: libx264, CRF 16–18, preset slow, High profile, AAC 320 kbps
   The cut pieces in between are stored losslessly (x264 -qp 0), so nothing is lost before the
   single final encode. Your edits stay instructions until you export: nothing is re-rendered
   while you edit, and the originals are never changed.
   ========================================================= */
const Native = (() => {
  const APP = 'Library/Application Support/BestTake';
  let tools = null;          // { ffmpeg, ffprobe, x264, zscale, aacAt, version }
  let desk = null;

  async function getDesk(ask) {
    if (desk) return desk;
    const d = await capability('desktop');
    if (!d || !d.fs || !d.childProcess) return null;
    const st = await d.permissions.state('full-access').catch(() => 'unavailable');
    if (st !== 'granted') { if (!ask) return null; const r = await desktopFull(); if (!r) return null; }
    desk = d; return d;
  }
  const home = async () => (await desk.os.homedir()).replace(/\/$/, '');
  const qsh = (s) => "'" + String(s).replace(/'/g, "'\\''") + "'";

  // run a program (no shell): resolves { code, out, err }
  function run(cmd, args, { onOut, onErr, cancel } = {}) {
    return new Promise((res, rej) => {
      let out = '', err = '', done = false;
      const cp = desk.childProcess.spawn(cmd, args);
      const t = cancel ? setInterval(() => { if (cancel()) { cp.kill('SIGKILL').catch(() => {}); } }, 300) : null;
      cp.stdout.on('data', (c) => { out += c; if (out.length > 4e6) out = out.slice(-2e6); if (onOut) onOut(c); });
      cp.stderr.on('data', (c) => { err += c; if (err.length > 2e5) err = err.slice(-1e5); if (onErr) onErr(c); });
      cp.on('error', (e) => { if (done) return; done = true; if (t) clearInterval(t); rej(e); });
      cp.on('close', (code) => { if (done) return; done = true; if (t) clearInterval(t); res({ code, out, err }); });
    });
  }
  const lastLine = (s) => String(s || '').trim().split('\n').filter(l => l.trim()).slice(-3).join(' · ').slice(0, 300);

  /* ---- find FFmpeg: BestTake's own copy first, then Homebrew ---- */
  async function detect(ask) {
    if (tools) return tools;
    if (!(await getDesk(ask))) return null;
    const h = await home();
    for (const dir of [`${h}/${APP}/bin`, '/opt/homebrew/bin', '/usr/local/bin']) {
      const ff = `${dir}/ffmpeg`, fp = `${dir}/ffprobe`;
      if (!(await desk.fs.exists(ff).catch(() => false)) || !(await desk.fs.exists(fp).catch(() => false))) continue;
      try {
        const v = await run(ff, ['-hide_banner', '-version']);
        if (v.code !== 0) continue;
        const enc = await run(ff, ['-hide_banner', '-encoders']);
        const fil = await run(ff, ['-hide_banner', '-filters']);
        const t = {
          ffmpeg: ff, ffprobe: fp, dir,
          version: (v.out.match(/ffmpeg version (\S+)/) || [])[1] || '?',
          x264: /\blibx264\b/.test(enc.out), aacAt: /\baac_at\b/.test(enc.out),
          zscale: /\bzscale\b/.test(fil.out), tonemap: /\btonemap\b/.test(fil.out),
        };
        if (!t.x264) continue;              // a build without x264 can't do the quality encode
        tools = t; return t;
      } catch (e) { /* try the next one */ }
    }
    return null;
  }

  /* ---- one-time install: a signed static FFmpeg build into ~/Library/Application Support/BestTake/bin ---- */
  async function install(say) {
    if (!(await getDesk(true))) throw new Error('BestTake needs file access (Mac app) to install FFmpeg.');
    const h = await home(), dir = `${h}/${APP}/bin`, tmp = `${h}/${APP}/dl-${Date.now()}`;
    const arch = (await desk.os.arch()) === 'arm64' ? 'arm64' : 'amd64';
    await desk.fs.mkdir(tmp, { recursive: true }); await desk.fs.mkdir(dir, { recursive: true });
    try {
      for (const name of ['ffmpeg', 'ffprobe']) {
        say && say(`Downloading ${name}…`);
        const url = `https://ffmpeg.martin-riedl.de/redirect/latest/macos/${arch}/release/${name}.zip`;
        const r = await desk.childProcess.exec(`/usr/bin/curl -fsSL --retry 2 -o ${qsh(tmp + '/' + name + '.zip')} ${qsh(url)} && /usr/bin/curl -fsSL -o ${qsh(tmp + '/' + name + '.sha256')} ${qsh(url + '.sha256')}`, { timeout: 600000 });
        if (r.code !== 0) throw new Error(`download failed (${lastLine(r.stderr)})`);
        // check the download against its published checksum
        const want = ((await desk.fs.readFile(`${tmp}/${name}.sha256`, 'utf8')).match(/[0-9a-f]{64}/i) || [])[0];
        const got = ((await desk.childProcess.exec(`/usr/bin/shasum -a 256 ${qsh(tmp + '/' + name + '.zip')}`)).stdout.match(/[0-9a-f]{64}/i) || [])[0];
        if (!want || !got || want.toLowerCase() !== got.toLowerCase()) throw new Error(`${name} download didn't match its checksum`);
        say && say(`Unpacking ${name}…`);
        const u = await desk.childProcess.exec(`/usr/bin/ditto -x -k ${qsh(tmp + '/' + name + '.zip')} ${qsh(dir)} && /bin/chmod +x ${qsh(dir + '/' + name)} && (/usr/bin/xattr -d com.apple.quarantine ${qsh(dir + '/' + name)} 2>/dev/null; true)`, { timeout: 120000 });
        if (u.code !== 0) throw new Error(`unpack failed (${lastLine(u.stderr)})`);
      }
    } finally { desk.fs.rm(tmp, { recursive: true, force: true }).catch(() => {}); }
    tools = null;
    const t = await detect(true);
    if (!t) throw new Error('FFmpeg installed but did not run. Try again, or install it with Homebrew (brew install ffmpeg).');
    return t;
  }

  /* ---- ffprobe ---- */
  async function probe(path) {
    const t = await detect(); if (!t) throw new Error('FFmpeg is not set up');
    const r = await run(t.ffprobe, ['-v', 'error', '-print_format', 'json', '-show_format', '-show_streams', path]);
    if (r.code !== 0) throw new Error(`ffprobe: ${lastLine(r.err)}`);
    return JSON.parse(r.out);
  }
  const vstream = (pr) => (pr.streams || []).find(s => s.codec_type === 'video' && !(s.disposition && s.disposition.attached_pic));
  const astream = (pr) => (pr.streams || []).find(s => s.codec_type === 'audio');
  const rate = (r) => { const [a, b] = String(r || '0/1').split('/').map(Number); return b ? a / b : a || 0; };
  function rotation(v) {
    let r = 0;
    for (const sd of v.side_data_list || []) if (sd.rotation != null) r = +sd.rotation;
    if (!r && v.tags && v.tags.rotate) r = +v.tags.rotate;
    return ((Math.round(r / 90) * 90) % 360 + 360) % 360;
  }
  function describe(pr) {
    const v = vstream(pr) || {}, a = astream(pr) || {};
    const rot = rotation(v), sw = rot % 180 ? v.height : v.width, sh = rot % 180 ? v.width : v.height;
    const hdr = /arib-std-b67|smpte2084/.test(v.color_transfer || '');
    const dv = (v.side_data_list || []).some(sd => /DOVI|Dolby/i.test(sd.side_data_type || '')) || /dvh1|dvhe/.test(v.codec_tag_string || '');
    return {
      w: sw, h: sh, codec: v.codec_name, profile: v.profile, pix: v.pix_fmt,
      bits: v.bits_per_raw_sample ? +v.bits_per_raw_sample : (/10le|p010|10be/.test(v.pix_fmt || '') ? 10 : 8),
      fps: rate(v.avg_frame_rate) || rate(v.r_frame_rate), rfps: rate(v.r_frame_rate),
      vfr: Math.abs(rate(v.avg_frame_rate) - rate(v.r_frame_rate)) > 0.05,
      vbit: +(v.bit_rate || 0), bit: +((pr.format || {}).bit_rate || 0), size: +((pr.format || {}).size || 0),
      dur: +((pr.format || {}).duration || v.duration || 0),
      prim: v.color_primaries || '', trc: v.color_transfer || '', mat: v.color_space || '', range: v.color_range || '',
      hdr, dv, rot,
      acodec: a.codec_name || '', abit: +(a.bit_rate || 0), arate: +(a.sample_rate || 0), ach: a.channels || 0,
    };
  }

  /* ---- HDR → SDR lookup tables (made from the same math Chrome uses; works on every FFmpeg build) ---- */
  const luts = {};
  async function lutPath(kind) {
    if (luts[kind]) return luts[kind];
    const h = await home(), dir = `${h}/Library/Caches/BestTake/luts`, path = `${dir}/${kind}-v4.cube`;
    if (!(await desk.fs.exists(path).catch(() => false))) {
      const txt = await (await fetch(`luts/${kind}.cube`)).text();
      if (!/LUT_3D_SIZE/.test(txt)) throw new Error('could not load the HDR color table');
      await desk.fs.mkdir(dir, { recursive: true });
      await desk.fs.writeFile(path, txt, 'utf8');
    }
    return (luts[kind] = path);
  }
  // the filter that turns one source's HDR picture into SDR Rec.709 RGB (empty for SDR footage)
  async function hdrPre(info) {
    if (!info.hdr) return '';
    const kind = info.trc === 'smpte2084' ? 'pq' : 'hlg';
    const p = await lutPath(kind);
    const m = /bt2020/.test(info.mat || 'bt2020') ? 'bt2020' : 'bt709';
    return `scale=in_color_matrix=${m}:in_range=${info.range === 'pc' ? 'pc' : 'tv'}:flags=accurate_rnd+full_chroma_int,format=gbrp16le,lut3d=file=${p}:interp=tetrahedral`;
  }

  /* ---- originals onto disk (once; kept in ~/Library/Caches/BestTake/src) ---- */
  async function sourcePath(key) {
    const blob = await Store.getFile(key);
    if (!blob) throw new Error('An original clip is missing from BestTake.');
    const h = await home(), dir = `${h}/Library/Caches/BestTake/src`;
    await desk.fs.mkdir(dir, { recursive: true });
    const ext = /quicktime|\.mov$/i.test((blob.type || '') + (blob.name || '')) ? 'mov' : 'mp4';
    const path = `${dir}/${String(key).replace(/[^\w.-]+/g, '_')}.${ext}`;
    const st = await desk.fs.stat(path).catch(() => null);
    if (st && st.size === blob.size) return path;
    const CH = 16 * 1024 * 1024;
    for (let o = 0; o < blob.size; o += CH) {
      const part = new Uint8Array(await blob.slice(o, o + CH).arrayBuffer());
      if (o === 0) await desk.fs.writeFile(path + '.part', part); else await desk.fs.appendFile(path + '.part', part);
    }
    if (blob.size === 0) await desk.fs.writeFile(path + '.part', new Uint8Array(0));
    await desk.fs.rename(path + '.part', path);
    return path;
  }

  /* ---- the plan: what every output frame shows (same timing as the browser renderer) ---- */
  function plan(FPSo) {
    const ranges = keptRanges();
    const total = ranges.reduce((a, [s, e, sp]) => a + (e - s) / sp, 0);
    const nFrames = Math.max(1, Math.round(total * FPSo));
    const src = Array.isArray(P.sources) && P.sources.length ? P.sources : null;
    const caps = P.captions && P.captions.enabled ? buildCaptions() : [];
    const effs = P.effects || [];
    const frames = [];                     // { t, ri, file, from, flip, ek, ok }
    let acc = 0, k = 0;
    for (let ri = 0; ri < ranges.length && k < nFrames; ri++) {
      const [s, e, sp] = ranges[ri];
      const kEnd = ri === ranges.length - 1 ? nFrames : Math.min(nFrames, Math.round((acc + (e - s) / sp) * FPSo));
      for (; k < kEnd; k++) {
        // never before this stretch's start: rounding the first frame can land a hair early, and that frame then
        // belongs to the clip before (past its last frame), which renders an empty piece and throws off every frame after it
        const t = Math.min(e - 0.001, Math.max(s, s + (k / FPSo - acc) * sp));
        let file = P.id, from = 0;
        if (src) { const x = src.find(x => t >= x.from - 1e-6 && t < x.to) || src[src.length - 1]; file = x.file; from = x.from; }
        const sg = segAt(t);
        const act = effs.filter(x => t >= x.start && t < x.end).map(x => effs.indexOf(x));
        const ov = [], anim = [];
        // moved clips: text goes where the timeline shows it, same as the editor's player (app.js ovOn)
        (P.overlays || []).forEach((o, i) => { if (typeof ovOn === 'function' ? ovOn(o, t) : (t >= o.start && t < o.end)) { ov.push(i); if (o.type === 'sticker') anim.push(i + ':' + stickerPhase(o, t, FPSo).key); } });
        const ci = caps.findIndex(cc => t >= cc.start && t < cc.end);
        frames.push({ t, ri, sp, file, from, flip: !!(sg && sg.flip), ek: act.join(','), ok: ov.join(',') + '|' + ci + (anim.length ? '|' + anim.join(',') : ''), act, ov, ci });
      }
      acc += (e - s) / sp;
    }
    // base-video pieces: one per stretch where clip, speed, flip and zoom effects stay the same
    const pieces = [];
    frames.forEach((f, i) => {
      const last = pieces[pieces.length - 1];
      if (last && last.ri === f.ri && last.file === f.file && last.flip === f.flip && last.ek === f.ek) { last.n++; return; }
      pieces.push({ k0: i, n: 1, ri: f.ri, sp: f.sp, file: f.file, from: f.from, flip: f.flip, ek: f.ek, act: f.act, t0: f.t });
    });
    // overlay runs: one picture per stretch where the same texts/images/caption show
    const ovRuns = [];
    frames.forEach((f, i) => {
      const last = ovRuns[ovRuns.length - 1];
      if (last && last.ok === f.ok) { last.n++; return; }
      ovRuns.push({ k0: i, n: 1, ok: f.ok, ov: f.ov, ci: f.ci, t: f.t });
    });
    return { ranges, total, nFrames, pieces, ovRuns, caps };
  }

  /* ---- zoom (punch / push / zoom effects) as an FFmpeg expression of piece time `t` ---- */
  const num = (x) => (Math.round(x * 1e6) / 1e6).toString();
  function zoomOf(piece, FPSo) {
    const effs = P.effects || [];
    if (P.framing || !piece.act.length) return { z: '1', anim: false, full: 1, ox: 0.5, oy: 0.5 };
    let full = 1, cx = 0.5, cy = 0.5, parts = [], anim = false;
    const tl = `(${num(piece.t0)}+t*${num(piece.sp)})`;    // timeline time of this frame
    for (const i of piece.act) {
      const e = effs[i];
      if (e.type === 'punch') parts.push(num(e.scale));
      else if (e.type === 'push') {
        const K = `clip((${tl}-${num(e.start)})/${num(Math.max(0.01, e.end - e.start))},0,1)`;
        parts.push(`(1+${num(e.scale - 1)}*${e.dir === 'out' ? `(1-${K})` : K})`); anim = true;
      } else if (e.type === 'zoom') {
        const K = `(1-pow(1-clip((${tl}-${num(e.at)})/${num(e.dur)},0,1),3))`;
        parts.push(`(1+${num(e.scale - 1)}*${e.dir === 'out' ? `(1-${K})` : K})`); anim = true;
      }
      full *= e.scale; cx = e.cx; cy = e.cy;
    }
    const o = originFor(full, cx, cy);
    return { z: parts.length ? parts.join('*') : '1', anim, full, ox: o.ox, oy: o.oy };
  }

  /* ---- the video filter for one piece ---- */
  function pieceFilter(piece, info, W, H, FPSo) {
    const f = [];
    const sp = piece.sp;
    if (Math.abs(sp - 1) > 1e-4) f.push(`setpts=(PTS-STARTPTS)/${num(sp)}`); else f.push('setpts=PTS-STARTPTS');
    f.push(`fps=${FPSo}:round=near`);
    // color. SDR footage: no color change at all, only matrix/range bookkeeping.
    // HDR (iPhone HLG incl. Dolby Vision 8.4, or PQ): one conversion to SDR Rec.709 through a lookup table built
    // from the same tone-mapping Chrome applied in the old renderer (checked against Chrome on your own clip).
    if (info.pre) f.push(info.pre);
    const matIn = info.mat && info.mat !== 'unknown' ? info.mat : 'bt709';
    const flags = 'lanczos+accurate_rnd+full_chroma_int+full_chroma_inp';
    const colorOpts = info.pre ? 'out_color_matrix=bt709' : `in_color_matrix=${/bt2020/.test(matIn) ? 'bt2020' : matIn === 'smpte170m' || matIn === 'bt470bg' ? 'bt601' : 'bt709'}:out_color_matrix=bt709`;
    const rangeOpts = info.pre ? 'out_range=tv' : `in_range=${info.range === 'pc' ? 'pc' : 'tv'}:out_range=tv`;
    const vw = info.w, vh = info.h;
    const zo = zoomOf(piece, FPSo);
    const even = (x) => Math.max(2, Math.round(x / 2) * 2);
    if (P.fit === 'fit') {
      const c = Math.min(W / vw, H / vh);
      f.push(`scale=${even(vw * c)}:${even(vh * c)}:flags=${flags}:${colorOpts}:${rangeOpts}`, `pad=${W}:${H}:(ow-iw)/2:(oh-ih)/2:black`);
      if (zo.z !== '1') {
        f.push(`scale=w='trunc(${W}*(${zo.z})/2)*2':h='trunc(${H}*(${zo.z})/2)*2':eval=frame:flags=${flags}`,
          `crop=${W}:${H}:x='clip((iw/${W}-1)*${num(zo.ox)}*${W},0,iw-${W})':y='clip((ih/${H}-1)*${num(zo.oy)}*${H},0,ih-${H})'`);
      }
    } else {
      // fill: one Lanczos resize from the original pixels to cover the frame (× zoom), then crop
      const c = Math.max(W / vw, H / vh);
      if (zo.z === '1') {
        const sw = even(vw * c), sh = even(vh * c);
        f.push(`scale=${sw}:${sh}:flags=${flags}:${colorOpts}:${rangeOpts}`, `crop=${W}:${H}:${Math.floor((sw - W) / 2)}:${Math.floor((sh - H) / 2)}`);
      } else {
        const Z = `(${zo.z})`;
        const sw = `max(${W},trunc(${num(vw * c)}*${Z}/2)*2)`, sh = `max(${H},trunc(${num(vh * c)}*${Z}/2)*2)`;
        f.push(`scale=w='${sw}':h='${sh}':${zo.anim ? 'eval=frame:' : ''}flags=${flags}:${colorOpts}:${rangeOpts}`,
          `crop=${W}:${H}:x='clip((${Z}-1)*${num(zo.ox)}*${W}+(iw-${Z}*${W})/2,0,iw-${W})':y='clip((${Z}-1)*${num(zo.oy)}*${H}+(ih-${Z}*${H})/2,0,ih-${H})'`);
      }
    }
    if (piece.flip) f.push('hflip');
    f.push('setsar=1', 'tpad=stop_mode=clone:stop_duration=2', 'format=yuv420p',
      // light detail boost on the picture only (text is added later, untouched) so it survives TikTok's re-encode
      'unsharp=lx=5:ly=5:la=0.5:cx=5:cy=5:ca=0', 'setparams=color_primaries=bt709:color_trc=bt709:colorspace=bt709:range=tv');
    return f.join(',');
  }

  /* ---- overlay pictures at the final size ---- */
  async function overlayLayer(pl, W, H, dir, FPSo) {
    const any = pl.ovRuns.some(r => r.ov.length || r.ci >= 0);
    if (!any) return null;
    const cv = document.createElement('canvas'); cv.width = W; cv.height = H;
    const c = cv.getContext('2d');
    c.imageSmoothingEnabled = true; c.imageSmoothingQuality = 'high';
    const done = new Map(); let n = 0;
    const lines = ['ffconcat version 1.0'];
    for (const r of pl.ovRuns) {
      let name = done.get(r.ok);
      if (!name) {
        c.clearRect(0, 0, W, H);
        for (const i of r.ov) { const o = P.overlays[i]; drawItem(c, o, W, H, o.type === 'sticker' ? o.start + stickerPhase(o, r.t, FPSo).a : r.t); }
        if (r.ci >= 0) drawItem(c, captionItem(pl.caps[r.ci]), W, H);
        const blob = await new Promise(res => cv.toBlob(res, 'image/png'));
        name = `ov${n++}.png`;
        await desk.fs.writeFile(`${dir}/${name}`, new Uint8Array(await blob.arrayBuffer()));
        done.set(r.ok, name);
      }
      lines.push(`file '${name}'`, `duration ${(r.n / FPSo).toFixed(6)}`);
    }
    lines.push(`file '${pl.ovRuns.length ? done.get(pl.ovRuns[pl.ovRuns.length - 1].ok) : 'ov0.png'}'`);
    await desk.fs.writeFile(`${dir}/overlays.ffconcat`, lines.join('\n') + '\n', 'utf8');
    return `${dir}/overlays.ffconcat`;
  }

  // 32-bit float stereo WAV, written in chunks
  async function writeWav(path, mix) {
    const n = mix.n, ch = 2, bytes = n * ch * 4;
    const hdr = new DataView(new ArrayBuffer(58));
    const s = (o, t) => { for (let i = 0; i < t.length; i++) hdr.setUint8(o + i, t.charCodeAt(i)); };
    s(0, 'RIFF'); hdr.setUint32(4, 50 + bytes, true); s(8, 'WAVE'); s(12, 'fmt ');
    hdr.setUint32(16, 18, true); hdr.setUint16(20, 3, true); hdr.setUint16(22, ch, true); hdr.setUint32(24, mix.sr, true);
    hdr.setUint32(28, mix.sr * ch * 4, true); hdr.setUint16(32, ch * 4, true); hdr.setUint16(34, 32, true); hdr.setUint16(36, 0, true);
    s(38, 'fact'); hdr.setUint32(42, 4, true); hdr.setUint32(46, n, true); s(50, 'data'); hdr.setUint32(54, bytes, true);
    await desk.fs.writeFile(path, new Uint8Array(hdr.buffer));
    const CH = 1 << 20;
    for (let i = 0; i < n; i += CH) {
      const m = Math.min(CH, n - i), buf = new Float32Array(m * 2);
      const L = mix.chans[0], R = mix.chans[1];
      for (let j = 0; j < m; j++) { buf[2 * j] = Math.max(-1, Math.min(1, L[i + j])); buf[2 * j + 1] = Math.max(-1, Math.min(1, R[i + j])); }
      await desk.fs.appendFile(path, new Uint8Array(buf.buffer));
    }
  }

  function settingsOf(S) {
    const r = (S && S.render) || {};
    return { res: r.res === '4k' ? '4k' : '1080', fps: r.fps === 30 || r.fps === '30' ? 30 : 'auto', crf: [16, 17, 18].includes(+r.crf) ? +r.crf : 16, preset: r.preset === 'medium' ? 'medium' : 'slow' };
  }


  /* ---- before anything goes to TikTok: check the finished file against the originals ---- */
  async function grabRGB(path, ss, vf, dir, name, frames = 1) {
    const out = `${dir}/${name}.rgb`;
    const r = await run(tools.ffmpeg, ['-hide_banner', '-nostdin', '-y', '-ss', Math.max(0, ss).toFixed(4), '-i', path, '-frames:v', String(frames), '-vf', vf, '-f', 'rawvideo', '-pix_fmt', 'rgb24', out]);
    if (r.code !== 0) return null;
    return desk.fs.readFile(out).catch(() => null);
  }
  async function colorCheck(outPath, pl, info, paths, W, H, FPSo, dir) {
    const fin = describe(await probe(outPath));
    const tagsOk = fin.prim === 'bt709' && fin.trc === 'bt709' && fin.mat === 'bt709' && (fin.range === 'tv' || !fin.range);
    const res = { tagsOk, tags: `${fin.prim}/${fin.trc}/${fin.mat}/${fin.range}`, samples: [] };
    if (P.fit === 'fit') return res;
    const seen = new Set();
    for (const pc of pl.pieces) {
      if (seen.has(pc.file) || pc.flip || pc.n < 4 || zoomOf(pc, FPSo).z !== '1') continue;
      seen.add(pc.file);
      const inf = info[pc.file], j = 2, k = pc.k0 + j;
      const srcT = Math.max(0, pc.t0 - pc.from) + (j / FPSo) * pc.sp;
      const c = Math.max(W / inf.w, H / inf.h), sw = Math.max(2, Math.round(inf.w * c / 2) * 2), sh = Math.max(2, Math.round(inf.h * c / 2) * 2);
      const m = /bt2020/.test(inf.mat) ? 'bt2020' : (inf.mat === 'smpte170m' || inf.mat === 'bt470bg') ? 'bt601' : 'bt709';
      const sfps = inf.fps || 30;
      const aAll = await grabRGB(paths[pc.file], srcT - 2 / sfps, `${inf.pre ? inf.pre + ',' : ''}scale=${sw}:${sh}${inf.pre ? '' : `:in_color_matrix=${m}:in_range=${inf.range === 'pc' ? 'pc' : 'tv'}`},crop=${W}:${H}:${Math.floor((sw - W) / 2)}:${Math.floor((sh - H) / 2)},scale=48:86:flags=area,format=rgb24`, dir, 'a' + seen.size, 5);
      const b = await grabRGB(outPath, (k - 0.25) / FPSo,   // just before frame k, so the seek lands ON frame k (not the one after)
        `scale=48:86:flags=area:in_color_matrix=bt709:in_range=tv,format=rgb24`, dir, 'b' + seen.size);
      const FR = 48 * 86 * 3;
      if (!aAll || !b || b.length !== FR || aAll.length < FR) continue;
      // leave out pixels under text, stickers and captions: only the footage itself is compared
      const mask = new Uint8Array(48 * 86), ovr = pl.ovRuns.find(r => k >= r.k0 && k < r.k0 + r.n);
      if (ovr && (ovr.ov.length || ovr.ci >= 0)) {
        const mc = document.createElement('canvas'); mc.width = 48; mc.height = 86; const g = mc.getContext('2d');
        for (const i of ovr.ov) { const o = P.overlays[i]; drawItem(g, o, 48, 86, o.type === 'sticker' ? o.start + stickerPhase(o, ovr.t, FPSo).a : ovr.t); }
        if (ovr.ci >= 0) drawItem(g, captionItem(pl.caps[ovr.ci]), 48, 86);
        const al = g.getImageData(0, 0, 48, 86).data;
        for (let y = 0; y < 86; y++) for (let x = 0; x < 48; x++) if (al[(y * 48 + x) * 4 + 3] > 0) for (let dy = -2; dy <= 2; dy++) for (let dx = -2; dx <= 2; dx++) { const yy = y + dy, xx = x + dx; if (yy >= 0 && yy < 86 && xx >= 0 && xx < 48) mask[yy * 48 + xx] = 1; }
      }
      // compare with each of the 5 original frames around that moment and keep the closest: a frame of timing
      // slack (sped-up clips, fast moves) must not look like a color change; a real color change shows in all of them
      let best = null;
      for (let f = 0; f + FR <= aAll.length; f += FR) {
        const a = aAll.subarray(f, f + FR);
        const d = []; const mean = [0, 0, 0]; let px = 0;
        for (let i = 0; i < FR; i++) { if (mask[Math.floor(i / 3)]) continue; d.push(Math.abs(a[i] - b[i])); mean[i % 3] += (b[i] - a[i]); if (i % 3 === 0) px++; }
        if (px < 200) continue;   // almost all covered: nothing to compare
        d.sort((x, y) => x - y);
        const med = d[Math.floor(d.length / 2)], shift = mean.map(v => v / px);
        const score = med + Math.max(...shift.map(Math.abs));
        if (!best || score < best.score) best = { med, shift, score };
      }
      if (!best) continue;
      const { med, shift } = best;
      const ok = med <= 8 && shift.every(v => Math.abs(v) <= 5);
      res.samples.push({ clip: pc.file, med, shift: shift.map(v => Math.round(v * 10) / 10), ok, at: +(k / FPSo).toFixed(2) });
      if (!ok) {   // keep what was compared, so it can be looked at
        try {
          const keep = `${await home()}/Library/Caches/BestTake/last-check`;
          await desk.fs.mkdir(keep, { recursive: true });
          await desk.fs.writeFile(`${keep}/original-5frames-48x86.rgb`, aAll);
          await desk.fs.writeFile(`${keep}/export-48x86.rgb`, b);
          await desk.fs.writeFile(`${keep}/mask-48x86.bin`, mask);
          const pcInfo = { file: pc.file, path: paths[pc.file], t0: pc.t0, from: pc.from, sp: pc.sp, n: pc.n, k0: pc.k0, ek: pc.ek, flip: pc.flip, k, FPSo, srcT, outT: (k - 0.25) / FPSo, info: inf, med, shift, effects: P.effects, segments: P.segments, sources: P.sources, overlays: (P.overlays || []).map(o => ({ type: o.type, start: o.start, end: o.end, x: o.x, y: o.y, kind: o.kind })) };
          await desk.fs.writeFile(`${keep}/details.json`, JSON.stringify(pcInfo, null, 1), 'utf8');
          const r1 = await run(tools.ffmpeg, ['-hide_banner', '-nostdin', '-y', '-ss', ((k - 0.25) / FPSo).toFixed(4), '-i', outPath, '-frames:v', '1', '-vf', 'scale=540:-2', '-update', '1', `${keep}/export-frame.png`]);
          const r2 = await run(tools.ffmpeg, ['-hide_banner', '-nostdin', '-y', '-ss', Math.max(0, srcT).toFixed(4), '-i', paths[pc.file], '-frames:v', '1', '-vf', `${inf.pre ? inf.pre + ',' : ''}scale=540:-2`, '-update', '1', `${keep}/original-frame.png`]);
          await desk.fs.writeFile(`${keep}/ffmpeg-log.txt`, `${r1.code} ${r1.err || ''}\n---\n${r2.code} ${r2.err || ''}`, 'utf8');
        } catch (e) { try { await desk.fs.writeFile(`${await home()}/Library/Caches/BestTake/last-check/error.txt`, String(e && e.stack || e), 'utf8'); } catch (_) {} }
      }
    }
    res.ok = tagsOk && res.samples.every(s => s.ok);
    return res;
  }

  /* ---- render the open project (P) to `outPath` ---- */
  async function render(outPath, progress, cancel) {
    const t = await detect(true);
    if (!t) throw new Error('FFmpeg is not set up');
    const S = await getSettings(), opt = settingsOf(S);
    const W = opt.res === '4k' ? 2160 : 1080, H = opt.res === '4k' ? 3840 : 1920;
    const h = await home();
    const dir = `${h}/Library/Caches/BestTake/render-${Date.now()}`;
    await desk.fs.mkdir(dir, { recursive: true });
    const chk = () => { if (cancel && cancel()) throw new Error('cancelled'); };
    try {
      progress(0.01, 'Reading your original footage…');
      // originals → disk, probe each
      const keys = [...new Set(((Array.isArray(P.sources) && P.sources.length) ? P.sources.map(x => x.file) : [P.id]))];
      const info = {}, paths = {};
      for (const k of keys) { chk(); paths[k] = await sourcePath(k); info[k] = describe(await probe(paths[k])); info[k].pre = await hdrPre(info[k]); }
      // frame rate: keep the footage's own (30, 60, 25, 24); mixed or odd rates go to 30
      let FPSo = 30;
      if (opt.fps === 'auto') {
        const rates = keys.map(k => info[k].fps).filter(x => x > 0);
        const near = (x, r) => Math.abs(x - r) < 0.6;
        if (rates.length && rates.every(r => r >= 49)) FPSo = 60;
        else if (rates.length && rates.every(r => near(r, 25))) FPSo = 25;
        else if (rates.length && rates.every(r => near(r, 24) || near(r, 23.976))) FPSo = 24;
      }
      const pl = plan(FPSo);
      chk();
      // sound (same mix as before), as lossless float WAV
      progress(0.03, 'Mixing the sound…');
      const mix = await mixAudio(pl.ranges);
      let wav = null;
      if (mix) { wav = `${dir}/audio.wav`; await writeWav(wav, mix); }
      chk();
      // text, captions, images at the final size
      progress(0.05, `Drawing text at ${W}×${H}…`);
      const ovList = await overlayLayer(pl, W, H, dir, FPSo);
      chk();
      // base video: each piece straight from its original, stored losslessly
      const totalWork = pl.nFrames * 2;
      let doneFrames = 0;
      const list = ['ffconcat version 1.0'];
      for (let i = 0; i < pl.pieces.length; i++) {
        chk();
        const pc = pl.pieces[i], inf = info[pc.file];
        const startSrc = Math.max(0, pc.t0 - pc.from);
        const name = `p${String(i).padStart(4, '0')}.mkv`;
        const args = ['-hide_banner', '-nostdin', '-y', '-ss', startSrc.toFixed(6), '-i', paths[pc.file], '-an', '-sn', '-dn',
          '-vf', pieceFilter(pc, inf, W, H, FPSo), '-frames:v', String(pc.n),
          '-c:v', 'libx264', '-qp', '0', '-preset', 'ultrafast', '-pix_fmt', 'yuv420p', '-x264-params', 'colorprim=bt709:transfer=bt709:colormatrix=bt709:range=tv',
          '-color_primaries', 'bt709', '-color_trc', 'bt709', '-colorspace', 'bt709', '-color_range', 'tv',
          '-r', String(FPSo), '-progress', 'pipe:1', '-nostats', `${dir}/${name}`];
        const base = doneFrames;
        const r = await run(t.ffmpeg, args, { cancel, onOut: (c) => { const m = c.match(/frame=(\d+)/g); if (m) { const fr = +m[m.length - 1].slice(6); progress(0.06 + 0.5 * (base + fr) / totalWork, `Rendering from your originals… ${Math.round(100 * (base + fr) / totalWork)}%`); } } });
        chk();
        if (r.code !== 0) throw new Error(`FFmpeg (piece ${i + 1}): ${lastLine(r.err)}`);
        doneFrames += pc.n;
        list.push(`file '${name}'`);
      }
      await desk.fs.writeFile(`${dir}/pieces.ffconcat`, list.join('\n') + '\n', 'utf8');
      // the one real encode
      const args = ['-hide_banner', '-nostdin', '-y', '-f', 'concat', '-safe', '0', '-i', `${dir}/pieces.ffconcat`];
      let ai = 1;
      if (ovList) { args.push('-f', 'concat', '-safe', '0', '-i', ovList); ai = 2; }
      if (wav) args.push('-i', wav);
      const flags = 'lanczos+accurate_rnd+full_chroma_int+full_chroma_inp';
      const fc = ovList
        ? `[0:v]setpts=N/(${FPSo}*TB),format=yuv444p[b];[1:v]fps=${FPSo}:round=near,format=rgba[o];[b][o]overlay=0:0:format=yuv444:eof_action=repeat:shortest=0[c];[c]scale=flags=${flags}:in_color_matrix=bt709:out_color_matrix=bt709:in_range=tv:out_range=tv,format=yuv420p,setsar=1,setparams=color_primaries=bt709:color_trc=bt709:colorspace=bt709:range=tv[v]`
        : `[0:v]setpts=N/(${FPSo}*TB),format=yuv420p,setsar=1,setparams=color_primaries=bt709:color_trc=bt709:colorspace=bt709:range=tv[v]`;
      args.push('-filter_complex', fc, '-map', '[v]');
      if (wav) args.push('-map', `${ai}:a`);
      args.push('-frames:v', String(pl.nFrames), '-r', String(FPSo), '-fps_mode', 'cfr',
        '-c:v', 'libx264', '-preset', opt.preset, '-crf', String(opt.crf), '-profile:v', 'high', '-level:v', W > 1080 ? '5.2' : (FPSo > 30 ? '4.2' : '4.1'),
        '-pix_fmt', 'yuv420p', '-g', String(FPSo * 2), '-bf', '3', '-x264-params', 'aq-mode=3:deblock=-1,-1:colorprim=bt709:transfer=bt709:colormatrix=bt709:range=tv',
        '-maxrate', W > 1080 ? '80M' : '40M', '-bufsize', W > 1080 ? '160M' : '80M',
        '-color_primaries', 'bt709', '-color_trc', 'bt709', '-colorspace', 'bt709', '-color_range', 'tv');
      if (wav) args.push('-c:a', t.aacAt ? 'aac_at' : 'aac', '-b:a', '320k', '-ar', '48000', '-ac', '2');
      args.push('-movflags', '+faststart', '-f', 'mp4', '-progress', 'pipe:1', '-nostats', outPath + '.part');
      const r = await run(t.ffmpeg, args, { cancel, onOut: (c) => { const m = c.match(/frame=(\d+)/g); if (m) { const fr = +m[m.length - 1].slice(6); progress(0.56 + 0.43 * fr / pl.nFrames, `Final encode (x264 CRF ${opt.crf}, ${opt.preset})… ${Math.round(100 * (pl.nFrames + fr) / totalWork)}%`); } } });
      chk();
      if (r.code !== 0) { desk.fs.rm(outPath + '.part', { force: true }).catch(() => {}); throw new Error(`FFmpeg: ${lastLine(r.err)}`); }
      // compare with the originals before it can go anywhere: right color tags, and no shift in color
      progress(0.995, 'Checking colors against your originals…');
      const check = await colorCheck(outPath + '.part', pl, info, paths, W, H, FPSo, dir);
      if (!check.ok) {
        desk.fs.rm(outPath + '.part', { force: true }).catch(() => {});
        const bad = check.samples.filter(s => !s.ok).map(s => `${s.clip} at ${s.at}s: shift ${s.shift.join("/")}`).join(', ');
        throw new Error(`Color check failed, so this video was not saved or sent (${!check.tagsOk ? 'color tags ' + check.tags : bad}; check v3). Tell Claude.`);
      }
      await desk.fs.rename(outPath + '.part', outPath);
      progress(1, 'Done');
      return { path: outPath, W, H, fps: FPSo, crf: opt.crf, check, sources: keys.map(k => ({ path: paths[k], info: info[k] })) };
    } finally {
      desk.fs.rm(dir, { recursive: true, force: true }).catch(() => {});
    }
  }

  async function ready() { const t = await detect(false); return !!t; }
  return { detect, install, probe, describe, render, ready, settingsOf, sourcePath, getDesk, get tools() { return tools; } };
})();

/* =========================================================
   VIDEO QUALITY INSPECTOR — original footage vs the finished file, read with ffprobe
   ========================================================= */
const Inspector = (() => {
  const mb = (b) => b ? (b / 1e6).toFixed(1) + ' MB' : '—';
  const mbps = (b) => b ? (b / 1e6).toFixed(1) + ' Mbps' : '—';
  const kbps = (b) => b ? Math.round(b / 1000) + ' kbps' : '—';
  const fpsTxt = (i) => i.fps ? `${(Math.round(i.fps * 100) / 100)}${i.vfr ? ' (variable)' : ''}` : '—';
  const color = (i) => [i.prim || '?', i.trc || '?', i.mat || '?', i.range || '?'].join(' / ');
  const ROWS = [
    ['Resolution', (i) => i.w ? `${i.w}×${i.h}${i.rot ? ' (rotated by the phone)' : ''}` : '—'],
    ['Codec', (i) => [i.codec, i.profile].filter(Boolean).join(' · ') || '—'],
    ['Pixel format', (i) => `${i.pix || '?'} · ${i.bits}-bit`],
    ['Frame rate', fpsTxt],
    ['Video bitrate', (i) => mbps(i.vbit || i.bit)],
    ['Overall bitrate', (i) => mbps(i.bit)],
    ['File size', (i) => mb(i.size)],
    ['Duration', (i) => i.dur ? i.dur.toFixed(2) + ' s' : '—'],
    ['Color (primaries / transfer / matrix / range)', color],
    ['HDR', (i) => i.hdr ? `Yes (${i.trc === 'smpte2084' ? 'PQ' : 'HLG'}${i.dv ? ', Dolby Vision' : ''})` : 'No (SDR)'],
    ['Audio', (i) => i.acodec ? `${i.acodec} · ${kbps(i.abit)} · ${i.arate ? i.arate / 1000 + ' kHz' : ''} · ${i.ach} ch` : '—'],
  ];
  function show(cols) {
    let m = $('#qiModal');
    if (!m) {
      m = document.createElement('div'); m.id = 'qiModal'; m.className = 'modal hidden'; m.setAttribute('role', 'dialog'); m.setAttribute('aria-modal', 'true');
      m.innerHTML = '<div class="modal-card qi-card"><h2>Video quality inspector</h2><div class="muted small" id="qiNote"></div><div class="qi-wrap"><table class="qi"></table></div><div class="ex-actions"><button class="btn" id="qiClose" type="button">Close</button></div></div>';
      document.body.append(m);
      m.querySelector('#qiClose').onclick = () => m.classList.add('hidden');
      m.addEventListener('click', (e) => { if (e.target === m) m.classList.add('hidden'); });
    }
    const tb = m.querySelector('table'); tb.textContent = '';
    const hr = document.createElement('tr'); hr.append(document.createElement('th'));
    for (const c of cols) { const th = document.createElement('th'); th.textContent = c.label; th.title = c.path || ''; hr.append(th); }
    tb.append(hr);
    for (const [name, fn] of ROWS) {
      const tr = document.createElement('tr'); const th = document.createElement('th'); th.textContent = name; tr.append(th);
      for (const c of cols) { const td = document.createElement('td'); td.textContent = c.info ? fn(c.info) : (c.err || '—'); tr.append(td); }
      tb.append(tr);
    }
    const fin = cols.find(c => c.final && c.info);
    m.querySelector('#qiNote').textContent = fin ? `This is the exact file that goes to TikTok Studio: the uploader hands it over as-is, with no re-encode or resize.` : '';
    m.classList.remove('hidden');
  }
  // originals: paths or project keys; final: path
  async function open({ originals = [], finalPath }) {
    if (!(await Native.detect(true))) { toast('The inspector needs FFmpeg. Set it up in Products & settings › Video quality.'); return; }
    const cols = [];
    for (const o of originals) {
      try { const path = o.path || await Native.sourcePath(o.key); cols.push({ label: o.label || 'Original', path, info: Native.describe(await Native.probe(path)) }); }
      catch (e) { cols.push({ label: o.label || 'Original', err: String(e.message || e).slice(0, 80) }); }
    }
    if (finalPath) {
      try { cols.push({ label: 'Final (sent to TikTok)', path: finalPath, final: true, info: Native.describe(await Native.probe(finalPath)) }); }
      catch (e) { cols.push({ label: 'Final', err: String(e.message || e).slice(0, 80) }); }
    }
    show(cols);
  }
  return { open };
})();

/* Products & settings › Video quality */
(() => {
  const m = $('#productsModal'); if (!m || !$('#vqState')) return;
  const sel = { engine: $('#vqEngine'), res: $('#vqRes'), fps: $('#vqFps'), crf: $('#vqCrf'), preset: $('#vqPreset') };
  async function paint() {
    const S = await getSettings(), r = S.render || {}, o = Native.settingsOf(S);
    sel.engine.value = r.engine === 'browser' ? 'browser' : 'native';
    sel.res.value = o.res; sel.fps.value = String(o.fps); sel.crf.value = String(o.crf); sel.preset.value = o.preset;
    const st = $('#vqState'), ib = $('#vqInstall');
    const d = await capability('desktop');
    if (!d || !d.fs) { st.textContent = 'FFmpeg rendering works in the BestTake Mac app. Here, exports use the browser renderer.'; ib.classList.add('hidden'); return; }
    const t = await Native.detect(false).catch(() => null);
    if (t) {
      st.textContent = `FFmpeg ${t.version} ready · x264 ✓ · HDR → SDR ✓ · AAC ${t.aacAt ? 'Apple' : 'FFmpeg'}`;
      ib.classList.add('hidden');
    } else {
      st.textContent = 'FFmpeg isn’t set up yet, so exports use the browser renderer. Set it up once (about 80 MB download).';
      ib.classList.remove('hidden');
    }
  }
  const save = async () => {
    const S = await getSettings();
    S.render = { engine: sel.engine.value, res: sel.res.value, fps: sel.fps.value === '30' ? 30 : 'auto', crf: +sel.crf.value, preset: sel.preset.value };
    await saveSettings();
  };
  Object.values(sel).forEach(s => s.addEventListener('change', save));
  $('#vqInstall').onclick = async () => {
    const b = $('#vqInstall'), st = $('#vqState');
    b.disabled = true;
    try { await Native.install((t) => { st.textContent = t; }); toast('FFmpeg is set up: exports now render from your originals'); }
    catch (e) { st.textContent = 'Setup failed: ' + (e.message || e); }
    finally { b.disabled = false; paint(); }
  };
  new MutationObserver(() => { if (!m.classList.contains('hidden')) paint(); }).observe(m, { attributes: true, attributeFilter: ['class'] });
})();
