/* =========================================================
   DESKTOP LAYOUT A (CapCut-style)
   top bar · left icon rail + one panel at a time · video · right panel for whatever you clicked
   Everything is the same controls as before, just moved: nothing is rebuilt, so every feature
   keeps working. On phone size the phone layout (mobile.js) takes over instead.
   ========================================================= */
const DeskUI = (() => {
  const ws = $('#workspace'), left = ws && ws.querySelector('.panel.left'), right = $('#txPanel'), ed = $('#editor');
  if (!ws || !left || !right) return null;
  const svg = (p, s = 19) => `<svg width="${s}" height="${s}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${p}</svg>`;
  const I = {
    bag: '<path d="M6 7h12l-1 13H7L6 7z"/><path d="M9 7a3 3 0 0 1 6 0"/>', text: '<path d="M4 7V5h16v2M12 5v14M9 19h6"/>',
    sound: '<path d="M9 18V6l11-2.5v12"/><circle cx="6.5" cy="18" r="2.5"/><circle cx="17.5" cy="15.5" r="2.5"/>',
    cap: '<rect x="3" y="5" width="18" height="14" rx="2"/><path d="M7 11h3M7 15h7M13 11h4"/>', bolt: '<path d="M13 2 4 14h7l-1 8 9-12h-7z"/>',
    frame: '<rect x="6" y="3" width="12" height="18" rx="2"/>', tx: '<path d="M4 6h16M4 12h10M4 18h13"/>',
    image: '<rect x="3" y="4" width="18" height="16" rx="2"/><circle cx="9" cy="10" r="2"/><path d="M21 17l-5-5-9 8"/>',
    undo: '<path d="M9 14L4 9l5-5"/><path d="M4 9h11a5 5 0 010 10h-3"/>', redo: '<path d="M15 14l5-5-5-5"/><path d="M20 9H9a5 5 0 000 10h3"/>',
    split: '<circle cx="6" cy="6" r="3"/><circle cx="6" cy="18" r="3"/><path d="M20 4L8.1 15.9M14.5 14.5L20 20M8.1 8.1L12 12"/>',
    cut: '<path d="M3 6h18M8 6V4h8v2M6 6l1 14h10l1-14"/>', flip: '<path d="M12 3v18"/><path d="M9 7 4 17h5z"/><path d="M15 7l5 10h-5z"/>',
    vol: '<path d="M11 5 6 9H3v6h3l5 4z"/><path d="M15.5 8.5a5 5 0 0 1 0 7"/>',
  };
  const sec = (sel) => { const el = $(sel); return el && (el.closest('section') || el); };
  ws.classList.add('layoutA');
  ws.classList.remove('txc');

  /* ---------- top bar ---------- */
  const top = document.createElement('div'); top.className = 'dtop';
  const projrow = left.querySelector('.projrow'), strip = left.querySelector('.aicut-strip');
  const tleft = document.createElement('div'); tleft.className = 'dtop-l';
  tleft.append($('#backBtn'), $('#projName'), $('#savedState'));
  const tright = document.createElement('div'); tright.className = 'dtop-r';
  tright.innerHTML = `<button class="tbtn2" type="button" data-a="undo" title="Undo (Cmd+Z)" aria-label="Undo">${svg(I.undo, 17)}</button><button class="tbtn2" type="button" data-a="redo" title="Redo (Shift+Cmd+Z)" aria-label="Redo">${svg(I.redo, 17)}</button>`;
  tright.querySelector('[data-a=undo]').onclick = () => $('#undoBtn').click();
  tright.querySelector('[data-a=redo]').onclick = () => $('#redoBtn').click();
  tright.append($('#approveExitBtn'), $('#approveBtn'), $('#exportBtn'));
  top.append(tleft, strip, mk2('span', 'spacer'), tright);
  ed.insertBefore(top, ws);
  if (projrow) projrow.classList.add('dhide');
  function mk2(t, c) { const e = document.createElement(t); e.className = c; return e; }

  /* ---------- left: icon rail + one panel at a time ---------- */
  // label the panel's sections so the rail can show one at a time
  const textSec = document.createElement('section'); textSec.dataset.sec = 'text';
  textSec.innerHTML = `<div class="eyebrow">TEXT &amp; IMAGES</div>
    <button class="btn full" type="button" data-a="addtext">${svg(I.text, 16)} Add text</button>
    <label class="btn full">${svg(I.image, 16)} Add image<input type="file" accept="image/*" hidden data-a="addimg"></label>
    <p class="muted small">Click a text or picture on the video or timeline to change its style, size and colors in the panel on the right.</p>`;
  textSec.querySelector('[data-a=addtext]').onclick = () => $('#addText').click();
  textSec.querySelector('[data-a=addimg]').onchange = (e) => { const real = $('#addImage'); if (!e.target.files.length) return; const dt = new DataTransfer(); for (const f of e.target.files) dt.items.add(f); real.files = dt.files; real.dispatchEvent(new Event('change', { bubbles: true })); e.target.value = ''; };
  const txSec = document.createElement('section'); txSec.dataset.sec = 'transcript';
  const txBody = right.querySelector('.txbody'); txBody.id = 'txBody'; txSec.append(txBody);
  const tag = (el, k) => { if (el) el.dataset.sec = k; };
  tag(sec('#edDetailsBox'), 'details'); tag(sec('#sndBox'), 'sounds'); tag(sec('#capDetails'), 'captions'); tag(sec('#quick'), 'quick');
  const frameSec = (() => { const b = left.querySelector('[data-fit]'); return b && b.closest('section'); })(); tag(frameSec, 'frame');
  const detailsSec = left.querySelector('[data-sec=details]');
  detailsSec.after(textSec);
  left.append(txSec);
  const cvSec = document.createElement('section'); cvSec.dataset.sec = 'copy'; cvSec.innerHTML = '<div id="cvBox" class="cvbox"></div>';
  textSec.after(cvSec);
  const TABS = [['details', 'Details', I.bag], ['text', 'Text', I.text], ['copy', 'Copy', '<rect x="8" y="8" width="12" height="12" rx="2"/><path d="M16 8V6a2 2 0 0 0-2-2H6a2 2 0 0 0-2 2v8a2 2 0 0 0 2 2h2"/>'], ['sounds', 'Sounds', I.sound], ['captions', 'Captions', I.cap], ['quick', 'Quick', I.bolt], ['frame', 'Frame', I.frame], ['transcript', 'Transcript', I.tx]];
  const rail = document.createElement('nav'); rail.className = 'drail'; rail.setAttribute('aria-label', 'Editor panels');
  for (const [k, label, ic] of TABS) {
    const b = document.createElement('button'); b.type = 'button'; b.dataset.tab = k; b.innerHTML = svg(ic) + `<span>${label}</span>` + (k === 'details' ? '<i class="ddot"></i>' : '');
    b.onclick = () => setTab(k); rail.append(b);
  }
  left.before(rail);
  let tab = 'details';
  try { tab = localStorage.getItem('bt-dtab') || 'details'; } catch (e) {}
  function setTab(k) {
    tab = TABS.some(t => t[0] === k) ? k : 'details';
    ws.dataset.tab = tab;
    left.querySelectorAll(':scope > [data-sec]').forEach(s => s.classList.toggle('dtabhide', s.dataset.sec !== tab));
    for (const b of rail.children) { const on = b.dataset.tab === tab; b.classList.toggle('on', on); b.setAttribute('aria-pressed', on); }
    const s = left.querySelector(`[data-sec=${tab}]`); const d = s && s.querySelector('details'); if (d) d.open = true;
    try { localStorage.setItem('bt-dtab', tab); } catch (e) {}
    if (tab === 'copy' && typeof CopyVault !== 'undefined' && P) CopyVault.render();
  }
  setTab(tab);

  /* ---------- right: settings for what you clicked ---------- */
  right.querySelectorAll('.txtoggle,.txopen').forEach(e => e.classList.add('dhide'));
  const insp = document.createElement('div'); insp.className = 'dinsp';
  insp.innerHTML = '<div class="dinsp-head"><b></b><span class="muted small"></span></div><div class="dinsp-body"></div>';
  right.append(insp);
  const ibody = insp.querySelector('.dinsp-body');
  const props = $('#propsSection'), speed = sec('#speedBox'), sndI = $('#sndInspect');
  const sndHome = { parent: sndI.parentNode, next: sndI.nextSibling };
  const clipActs = document.createElement('section'); clipActs.className = 'dclip';
  clipActs.innerHTML = `<div class="eyebrow">CLIP</div><div class="dclip-btns">
    <button class="btn sm" type="button" data-a="split">${svg(I.split, 15)} Split</button><button class="btn sm" type="button" data-a="cut">${svg(I.cut, 15)} Cut / restore</button>
    <button class="btn sm" type="button" data-a="flip">${svg(I.flip, 15)} Flip</button><button class="btn sm" type="button" data-a="mute">${svg(I.vol, 15)} <span>Mute clip</span></button></div>`;
  clipActs.querySelector('[data-a=split]').onclick = () => $('#splitBtn').click();
  clipActs.querySelector('[data-a=cut]').onclick = () => $('#toggleBtn').click();
  clipActs.querySelector('[data-a=flip]').onclick = () => $('#flipBtn').click();
  clipActs.querySelector('[data-a=mute]').onclick = () => { const c = targetClip(); if (!c) { toast('Click a clip first'); return; } pushHistory(); c.muted = !c.muted; afterChange(); Player.remix(); sync(); };
  const hint = document.createElement('p'); hint.className = 'muted small dhint';
  hint.textContent = 'Click a clip, text, picture or sound to edit it here. Speed and clip tools below work on the clip under the playhead.';
  ibody.append(props, sndI, clipActs, speed, hint);
  function sync() {
    if (!P || ws.closest('.hidden')) return;
    const multi = msel && msel.length > 1;
    const ov = sel && sel.type === 'ov' && P.overlays.find(o => o.id === sel.id);
    const snd = sel && sel.type === 'snd';
    let kind = 'clip';
    if (ov || (multi && selTexts().length)) kind = 'ov';
    else if (snd) kind = 'snd';
    const head = insp.querySelector('.dinsp-head b'), sub = insp.querySelector('.dinsp-head span');
    head.textContent = kind === 'ov' ? (multi ? `${selTexts().length} texts` : ov.type === 'text' ? 'Text' : ov.type === 'sticker' ? 'Sticker' : 'Picture') : kind === 'snd' ? 'Sound' : 'Clip';
    const c = targetClip();
    sub.textContent = kind === 'clip' ? (sel && sel.type === 'seg' ? 'selected clip' : c ? 'clip under the playhead' : '') : '';
    props.classList.toggle('dhide', kind !== 'ov');
    sndI.classList.toggle('dhide', kind !== 'snd');
    clipActs.classList.toggle('dhide', kind !== 'clip');
    speed.classList.toggle('dhide', kind !== 'clip');
    hint.classList.toggle('dhide', kind !== 'clip' || (sel && sel.type === 'seg'));
    const mb = clipActs.querySelector('[data-a=mute] span'); mb.textContent = c && c.muted ? 'Unmute clip' : 'Mute clip';
    const pr = productOf(P, (settingsCache || {}).products || []);
    rail.querySelector('.ddot').classList.toggle('ok', !!pr);
    rail.querySelector('[data-tab=details]').title = pr ? 'Post details' : 'Post details · needs a product';
  }
  const _rp = renderPanel; renderPanel = function () { const r = _rp.apply(this, arguments); sync(); return r; };
  const _oe = openEditor; openEditor = async function () { const r = await _oe.apply(this, arguments); setTab(tab); sync(); return r; };
  // clicking a clip/sound on the timeline doesn't always redraw the panels, so catch it here too
  const later = () => setTimeout(sync, 0);
  ws.addEventListener('pointerup', later); $('#tlWrap').addEventListener('pointerup', later); document.addEventListener('keyup', later);
  // the phone layout borrows these panels into its sheets; it finds them wherever they live
  return { setTab, sync };
})();
