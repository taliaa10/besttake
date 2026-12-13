/* =========================================================
   PHONE EDITOR (CapCut-style): top bar, video, one control row, a short timeline and one
   scrollable row of tools along the bottom. Each tool's settings slide up in a sheet.
   The same panels as on the Mac are moved into the sheet while it's open, so every button
   and setting is the real one. On a computer none of this shows.
   ========================================================= */
const Mobile = (() => {
  const ed = $('#editor'); if (!ed) return null;
  const mq = window.matchMedia('(max-width:760px)');
  const svg = (p, s = 20) => `<svg width="${s}" height="${s}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${p}</svg>`;
  const I = {
    back: '<path d="M15 5l-7 7 7 7"/>', undo: '<path d="M9 14L4 9l5-5"/><path d="M4 9h11a5 5 0 010 10h-3"/>', redo: '<path d="M15 14l5-5-5-5"/><path d="M20 9H9a5 5 0 000 10h3"/>',
    play: '<path d="M7 4l13 8-13 8z" fill="currentColor"/>', pause: '<path d="M7 4h3v16H7zM14 4h3v16h-3z" fill="currentColor"/>',
    phone: '<rect x="6" y="2.5" width="12" height="19" rx="2.5"/><path d="M10.5 18.5h3"/>',
    split: '<circle cx="6" cy="6" r="3"/><circle cx="6" cy="18" r="3"/><path d="M20 4L8.1 15.9M14.5 14.5L20 20M8.1 8.1L12 12"/>',
    cut: '<path d="M3 6h18M8 6V4h8v2M6 6l1 14h10l1-14"/>', flip: '<path d="M12 3v18"/><path d="M9 7 4 17h5z"/><path d="M15 7l5 10h-5z"/>',
    text: '<path d="M4 7V5h16v2M12 5v14M9 19h6"/>', style: '<path d="M4 20h4L19 9l-4-4L4 16z"/><path d="M13.5 6.5l4 4"/>',
    image: '<rect x="3" y="4" width="18" height="16" rx="2"/><circle cx="9" cy="10" r="2"/><path d="M21 17l-5-5-9 8"/>',
    sound: '<path d="M9 18V6l11-2.5v12"/><circle cx="6.5" cy="18" r="2.5"/><circle cx="17.5" cy="15.5" r="2.5"/>',
    speed: '<circle cx="12" cy="13" r="8"/><path d="M12 13l4-3"/><path d="M12 3v2"/>',
    cap: '<rect x="3" y="5" width="18" height="14" rx="2"/><path d="M7 11h3M7 15h7M13 11h4"/>',
    mute: '<path d="M11 5 6 9H3v6h3l5 4z"/><path d="m22 9-6 6M16 9l6 6"/>', vol: '<path d="M11 5 6 9H3v6h3l5 4z"/><path d="M15.5 8.5a5 5 0 0 1 0 7"/>',
    bolt: '<path d="M13 2 4 14h7l-1 8 9-12h-7z"/>', frame: '<rect x="6" y="3" width="12" height="18" rx="2"/>',
    tx: '<path d="M4 6h16M4 12h10M4 18h13"/>', recut: '<path d="M21 12a9 9 0 11-3-6.7L21 8"/><path d="M21 3v5h-5"/>',
    bag: '<path d="M6 7h12l-1 13H7L6 7z"/><path d="M9 7a3 3 0 0 1 6 0"/>',
  };

  /* ---------- top bar ---------- */
  const bar = document.createElement('div'); bar.className = 'mobbar';
  bar.innerHTML = `<button class="btn icon" type="button" aria-label="Back to projects">${svg(I.back, 18)}</button><span class="mobname"></span><button class="btn sm" type="button" data-a="export">Export</button><button class="btn sm primary" type="button" data-a="approve">Approve</button>`;
  ed.prepend(bar);
  bar.children[0].onclick = () => $('#backBtn').click();
  bar.querySelector('[data-a=export]').onclick = () => $('#exportBtn').click();
  bar.querySelector('[data-a=approve]').onclick = () => $('#approveBtn').click();

  /* ---------- control row: play · time · undo/redo · TikTok view · Post details ---------- */
  const ctl = document.createElement('div'); ctl.className = 'mobctl';
  ctl.innerHTML = `<span class="mtime">0:00 / 0:00</span><span class="spacer"></span>
    <button class="mic mplay" type="button" aria-label="Play">${svg(I.play, 22)}</button><span class="spacer"></span>
    <button class="mic" type="button" data-a="undo" aria-label="Undo">${svg(I.undo, 19)}</button>
    <button class="mic" type="button" data-a="redo" aria-label="Redo">${svg(I.redo, 19)}</button>
    <button class="mic" type="button" data-a="ttv" aria-label="TikTok view">${svg(I.phone, 19)}</button>
    <button class="mdetails" type="button" aria-label="Post details"><i></i>Details</button>`;
  $('#tlWrap').before(ctl);
  const playB = ctl.querySelector('.mplay');
  playB.onclick = () => $('#playBtn').click();
  ctl.querySelector('[data-a=undo]').onclick = () => $('#undoBtn').click();
  ctl.querySelector('[data-a=redo]').onclick = () => $('#redoBtn').click();
  ctl.querySelector('[data-a=ttv]').onclick = () => { const b = $('#ttvBtn'); if (b) b.click(); sync(); };
  ctl.querySelector('.mdetails').onclick = () => open('details');
  const tl = $('#timeLabel');
  const syncTime = () => { ctl.querySelector('.mtime').textContent = tl.textContent.replace(/\.\d/g, ''); };
  new MutationObserver(syncTime).observe(tl, { childList: true, characterData: true, subtree: true });
  const pi = $('#playIcon');
  const syncPlay = () => { const playing = Player.isPlaying && Player.isPlaying(); playB.innerHTML = svg(playing ? I.pause : I.play, 22); playB.setAttribute('aria-label', playing ? 'Pause' : 'Play'); };
  if (pi) new MutationObserver(syncPlay).observe(pi, { attributes: true, childList: true, subtree: true });

  /* ---------- sheets ---------- */
  const wrap = document.createElement('div'); wrap.className = 'msheet-wrap'; wrap.setAttribute('aria-hidden', 'true');
  wrap.innerHTML = '<div class="msheet-dim"></div><div class="msheet" role="dialog" aria-modal="true" aria-labelledby="msheetTitle"><div class="msheet-grab"></div><div class="msheet-head"><b id="msheetTitle"></b><button type="button">Done</button></div><div class="msheet-body"></div></div>';
  document.body.appendChild(wrap);
  const body = wrap.querySelector('.msheet-body');
  const sec = (sel) => { const el = $(sel); return el && (el.closest('section') || el); };
  const SHEETS = {
    details: { title: 'Post details', el: () => sec('#edDetailsBox') },
    style: { title: 'Text', el: () => $('#propsSection') },
    sounds: { title: 'Sounds', el: () => sec('#sndBox') },
    speed: { title: 'Speed', el: () => sec('#speedBox') },
    captions: { title: 'Captions', el: () => sec('#capDetails') },
    quick: { title: 'Quick actions', el: () => sec('#quick') },
    frame: { title: 'Frame', el: () => { const b = document.querySelector('.panel.left [data-fit]'); return b && b.closest('section'); } },
    transcript: { title: 'Transcript', el: () => $('#txBody') || $('#txPanel .txbody') },
  };
  let cur = null;   // { el, parent, next, details, wasOpen }
  function open(key) {
    const def = SHEETS[key]; const el = def && def.el(); if (!el) return;
    close(true);
    const d = el.querySelector('details');
    cur = { key, el, parent: el.parentNode, next: el.nextSibling, details: d, wasOpen: d && d.open };
    if (d) d.open = true;
    body.appendChild(el);
    wrap.querySelector('#msheetTitle').textContent = def.title;
    wrap.classList.add('open'); wrap.setAttribute('aria-hidden', 'false');
    sync();
  }
  function close(instant) {
    if (!cur) return;
    const c = cur; cur = null;
    if (c.details) c.details.open = c.wasOpen;
    c.parent.insertBefore(c.el, c.next);
    wrap.classList.remove('open'); wrap.setAttribute('aria-hidden', 'true');
    sync();
  }
  wrap.querySelector('.msheet-dim').onclick = () => close();
  wrap.querySelector('.msheet-head button').onclick = () => close();
  wrap.addEventListener('keydown', (e) => { if (e.key === 'Escape') close(); });
  // swipe the sheet down to close it
  let y0 = null;
  wrap.querySelector('.msheet-grab').addEventListener('pointerdown', (e) => { y0 = e.clientY; });
  window.addEventListener('pointerup', (e) => { if (y0 != null && e.clientY - y0 > 50) close(); y0 = null; });

  /* ---------- bottom tool row ---------- */
  const tools = document.createElement('div'); tools.className = 'mobtools'; tools.setAttribute('role', 'toolbar'); tools.setAttribute('aria-label', 'Editing tools');
  const T = [
    ['split', 'Split', I.split, () => $('#splitBtn').click()],
    ['cut', 'Cut', I.cut, () => $('#toggleBtn').click()],
    ['flip', 'Flip', I.flip, () => $('#flipBtn').click()],
    ['mute', 'Mute', I.vol, () => { const m = $('.mutebtn'); if (m) m.click(); }],
    ['speed', 'Speed', I.speed, () => open('speed')],
    null,
    ['text', 'Add text', I.text, () => { $('#addText').click(); setTimeout(() => open('style'), 60); }],
    ['style', 'Edit text', I.style, () => open('style')],
    ['image', 'Image', I.image, () => $('#addImage').click()],
    ['sounds', 'Sounds', I.sound, () => open('sounds')],
    ['captions', 'Captions', I.cap, () => open('captions')],
    null,
    ['quick', 'Quick', I.bolt, () => open('quick')],
    ['frame', 'Frame', I.frame, () => open('frame')],
    ['transcript', 'Transcript', I.tx, () => open('transcript')],
    ['recut', 'Re-cut', I.recut, () => $('#recutBtn').click()],
    ['details', 'Details', I.bag, () => open('details')],
  ];
  for (const t of T) {
    if (!t) { const s = document.createElement('span'); s.className = 'msep'; tools.append(s); continue; }
    const b = document.createElement('button'); b.type = 'button'; b.dataset.t = t[0];
    b.innerHTML = svg(t[2], 22) + `<span>${t[1]}</span>`;
    b.onclick = t[3]; tools.append(b);
  }
  $('#tlWrap').after(tools);

  /* ---------- keep everything in step ---------- */
  function sync() {
    if (!P) return;
    bar.querySelector('.mobname').textContent = P.name || '';
    const ov = sel && sel.type === 'ov';
    const st = tools.querySelector('[data-t=style]'); st.disabled = !(ov || (msel && msel.length > 1));
    const mu = tools.querySelector('[data-t=mute]'); mu.classList.toggle('on', !!P.videoMuted); mu.innerHTML = svg(P.videoMuted ? I.mute : I.vol, 22) + `<span>${P.videoMuted ? 'Muted' : 'Mute'}</span>`;
    const tb = $('#ttvBtn'); ctl.querySelector('[data-a=ttv]').classList.toggle('on', !!(tb && tb.classList.contains('on')));
    const S = settingsCache || {}; const pr = productOf(P, S.products || []);
    ctl.querySelector('.mdetails i').classList.toggle('ok', !!pr);
    for (const b of tools.querySelectorAll('button[data-t]')) b.classList.toggle('on', !!cur && cur.key === b.dataset.t);
    syncTime(); syncPlay();
  }
  const _rp = renderPanel; renderPanel = function () { const r = _rp.apply(this, arguments); sync(); return r; };
  const _oe = openEditor; openEditor = async function () { close(true); if (mq.matches) msel = []; const r = await _oe.apply(this, arguments); sync(); return r; };
  window.addEventListener('hashchange', () => close(true));
  // going from phone width to computer width puts every panel back where it belongs
  mq.addEventListener && mq.addEventListener('change', () => { if (!mq.matches) close(true); else if (msel.length) { msel = []; paintMsel(); } if (P) { fitZoom(); renderTimeline(); draw(); } });
  return { open, close, sync, isPhone: () => mq.matches };
})();
