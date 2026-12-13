/* =========================================================
   TRAKR COPY VAULT: your saved post text, captions, button text and CTAs from Trakr.
   Trakr only answers while you're signed in to ChatGPT, so you refresh it by opening its
   feed in your browser and pasting (or saving) it here. Everything is kept in BestTake.
   ========================================================= */
const Trakr = (() => {
  const URL_FEED = 'https://tracker.lia2010.chatgpt.site/api/copy-vault';
  const norm = (t) => String(t || '').toLowerCase().replace(/[^a-z0-9]/g, '');
  const esc = (t) => String(t).replace(/[&<>"']/g, (m) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[m]));
  const data = () => (settingsCache && settingsCache.trakr) || null;
  const blocks = (t) => String(t || '').split(/\n\s*\n/).map(x => x.trim()).filter(Boolean);
  const brandsOf = (i) => (i.brandNames && i.brandNames.length ? i.brandNames : (i.brandName && i.brandName !== 'General' ? [i.brandName] : []));
  function items(kind, brand) {
    const d = data(); if (!d) return [];
    const b = norm(brand);
    return d.items.filter(i => i.kind === kind && (!b || !brandsOf(i).length || brandsOf(i).some(n => norm(n) === b || norm(n).includes(b) || b.includes(norm(n)))))
      .sort((x, y) => (y.favorite || 0) - (x.favorite || 0) || String(y.updatedAt).localeCompare(String(x.updatedAt)));
  }
  async function save(json) {
    let j = json;
    if (typeof j === 'string') { const s = j.trim(); j = JSON.parse(s.slice(s.indexOf('{'), s.lastIndexOf('}') + 1)); }
    if (!j || !Array.isArray(j.items)) throw new Error('That doesn’t look like your Trakr copy. Make sure the page shows text starting with {"items":');
    const s = await getSettings();
    s.trakr = { fetchedAt: Date.now(), items: j.items.map(i => ({ id: i.id, kind: i.kind, copyText: i.copyText || '', favorite: i.favorite ? 1 : 0, brandName: i.brandName || '', brandNames: i.brandNames || [], updatedAt: i.updatedAt || '' })) };
    await saveSettings();
    return s.trakr.items.length;
  }
  async function openFeed() {
    try {
      const desk = await capability('desktop');
      if (desk && desk.childProcess) { const r = await desk.childProcess.exec(`/usr/bin/open ${JSON.stringify(URL_FEED)}`, { timeout: 15000 }); if (r.code === 0) return; }
    } catch (e) {}
    window.open(URL_FEED, '_blank', 'noopener');
  }
  function ago(t) { const m = Math.round((Date.now() - t) / 60000); return m < 1 ? 'just now' : m < 60 ? m + ' min ago' : m < 1440 ? Math.round(m / 60) + ' h ago' : Math.round(m / 1440) + ' days ago'; }

  /* ---------- refresh dialog ---------- */
  function refreshUI(after) {
    let m = $('#trakrModal');
    if (!m) {
      m = document.createElement('div'); m.id = 'trakrModal'; m.className = 'modal';
      m.innerHTML = `<div class="modal-card trk-card" role="dialog" aria-modal="true" aria-labelledby="trkTitle">
        <h2 id="trkTitle">Refresh from Trakr</h2>
        <p class="muted small" id="trkWhen"></p>
        <ol class="trk-steps">
          <li><button class="btn sm" id="trkOpen">Open Trakr's copy feed</button> <span class="muted small">opens in your browser, where you're signed in to ChatGPT</span></li>
          <li>On that page press <kbd>⌘A</kbd> then <kbd>⌘C</kbd></li>
          <li>Paste it here <span class="muted small">(or save the page with ⌘S and <label class="linkish">choose the file<input type="file" id="trkFile" accept=".json,.txt,application/json" hidden></label>)</span></li>
        </ol>
        <textarea id="trkPaste" rows="5" placeholder='Paste here: {"items":[…'></textarea>
        <div class="row-btns"><span class="spacer"></span><button class="btn" id="trkCancel">Close</button><button class="btn primary" id="trkSave">Save copy</button></div>
      </div>`;
      document.body.appendChild(m);
      $('#trkOpen').onclick = openFeed;
      $('#trkCancel').onclick = () => m.classList.add('hidden');
      m.addEventListener('keydown', (e) => { if (e.key === 'Escape') m.classList.add('hidden'); });
      const done = async (txt) => {
        try { const n = await save(txt); m.classList.add('hidden'); toast(`Saved ${n} pieces of copy from Trakr`); if (m._after) m._after(); }
        catch (e) { toast(e instanceof SyntaxError ? 'Couldn’t read that. Copy the whole page (⌘A, then ⌘C) and paste again.' : (e.message || String(e)), 6000); }
      };
      $('#trkSave').onclick = () => done($('#trkPaste').value);
      $('#trkPaste').addEventListener('paste', () => setTimeout(() => { if ($('#trkPaste').value.trim().startsWith('{')) done($('#trkPaste').value); }, 50));
      $('#trkFile').onchange = async (e) => { const f = e.target.files[0]; e.target.value = ''; if (f) done(await f.text()); };
    }
    m._after = after;
    const d = data();
    $('#trkWhen').textContent = d ? `Last refreshed ${ago(d.fetchedAt)} · ${d.items.length} pieces of copy` : 'Not connected yet. Do this once now, and again whenever you add copy in Trakr.';
    $('#trkPaste').value = '';
    m.classList.remove('hidden');
    setTimeout(() => $('#trkPaste').focus(), 30);
  }

  /* ---------- picker popover ---------- */
  let pop = null;
  function close() { if (pop) { pop.remove(); pop = null; document.removeEventListener('pointerdown', outside, true); } }
  function outside(e) { if (pop && !pop.contains(e.target)) close(); }
  function picker(anchor, { kind, brand, title, onPick }) {
    close();
    if (!data()) { refreshUI(() => picker(anchor, { kind, brand, title, onPick })); return; }
    pop = document.createElement('div'); pop.className = 'trk-pop'; pop.setAttribute('role', 'dialog'); pop.setAttribute('aria-label', title);
    pop.innerHTML = `<div class="trk-head"><b>${esc(title)}</b><span class="spacer"></span><button class="linkish trk-ref" type="button">Refresh</button></div>
      <input type="search" class="trk-q" placeholder="Search your copy" aria-label="Search your copy">
      ${brand ? `<label class="trk-all"><input type="checkbox"> Show all brands</label>` : ''}
      <div class="trk-list" role="listbox"></div>`;
    document.body.appendChild(pop);
    const r = anchor.getBoundingClientRect(), W = 340;
    pop.style.left = Math.max(8, Math.min(window.innerWidth - W - 8, r.left)) + 'px';
    const below = window.innerHeight - r.bottom;
    if (below > 320) pop.style.top = (r.bottom + 6) + 'px'; else pop.style.bottom = (window.innerHeight - r.top + 6) + 'px';
    const q = pop.querySelector('.trk-q'), all = pop.querySelector('.trk-all input'), list = pop.querySelector('.trk-list');
    const paint = () => {
      const term = q.value.trim().toLowerCase();
      const rows = items(kind, all && all.checked ? '' : brand).filter(i => !term || i.copyText.toLowerCase().includes(term));
      list.innerHTML = rows.length ? '' : `<div class="muted small trk-none">${data().items.length ? 'Nothing here for this brand. Try Show all brands.' : 'No copy saved yet.'}</div>`;
      for (const i of rows) {
        const b = document.createElement('button'); b.type = 'button'; b.className = 'trk-item'; b.setAttribute('role', 'option');
        const n = blocks(i.copyText).length;
        b.innerHTML = `<span class="trk-star">${i.favorite ? '★' : ''}</span><span class="trk-txt"></span><span class="trk-meta">${esc(brandsOf(i).join(', ') || 'General')}${n > 1 ? ` · ${n} blocks` : ''}</span>`;
        b.querySelector('.trk-txt').textContent = i.copyText;
        b.onclick = () => { close(); onPick(i, blocks(i.copyText)); };
        list.appendChild(b);
      }
    };
    q.oninput = paint; if (all) all.onchange = paint;
    pop.querySelector('.trk-ref').onclick = () => { close(); refreshUI(() => picker(anchor, { kind, brand, title, onPick })); };
    pop.addEventListener('keydown', (e) => { if (e.key === 'Escape') { close(); anchor.focus(); } });
    paint(); q.focus();
    setTimeout(() => document.addEventListener('pointerdown', outside, true), 0);
  }
  return { items, picker, refreshUI, blocks, data };
})();
