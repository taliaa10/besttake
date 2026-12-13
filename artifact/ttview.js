/* =========================================================
   TIKTOK VIEW: a preview-only overlay of the phone's For You layout on the player
   (top tabs + search, side buttons, handle, caption, product link, bottom bar).
   Never exported. Lets you check nothing important hides under TikTok's buttons.
   ========================================================= */
const TTV = (() => {
  const KEY = 'bt-ttview';
  const ic = {
    live: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="7" width="18" height="13" rx="2"/><path d="M8 3l4 4 4-4"/></svg>',
    search: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round"><circle cx="11" cy="11" r="6.5"/><path d="M16 16l4.5 4.5"/></svg>',
    heart: '<svg viewBox="0 0 24 24" fill="currentColor"><path d="M12 21s-7.5-4.6-9.6-9.2C.9 8.4 3 4.5 6.8 4.5c2.2 0 3.6 1.2 5.2 3 1.6-1.8 3-3 5.2-3 3.8 0 5.9 3.9 4.4 7.3C19.5 16.4 12 21 12 21z"/></svg>',
    chat: '<svg viewBox="0 0 24 24" fill="currentColor"><path d="M12 3C6.5 3 2.5 6.6 2.5 11c0 2.4 1.2 4.5 3.1 6l-.8 3.6 4.1-2.1c1 .3 2 .4 3.1.4 5.5 0 9.5-3.6 9.5-8S17.5 3 12 3z"/><circle cx="8" cy="11" r="1.3" fill="#000" opacity=".55"/><circle cx="12" cy="11" r="1.3" fill="#000" opacity=".55"/><circle cx="16" cy="11" r="1.3" fill="#000" opacity=".55"/></svg>',
    save: '<svg viewBox="0 0 24 24" fill="currentColor"><path d="M6 2.5h12a1.5 1.5 0 0 1 1.5 1.5v17.5L12 17l-7.5 4.5V4A1.5 1.5 0 0 1 6 2.5z"/></svg>',
    share: '<svg viewBox="0 0 24 24" fill="currentColor"><path d="M13.5 4.5v4C6.5 9.5 3.5 14 3 20c2.2-3.3 5.4-4.8 10.5-4.8v4.3L21.5 12z"/></svg>',
    cart: '<svg viewBox="0 0 24 24" fill="currentColor"><path d="M3 4h2.4l2.2 10.2a1.5 1.5 0 0 0 1.5 1.2h8.3a1.5 1.5 0 0 0 1.4-1.1L20.5 8H6.3"/><circle cx="9.5" cy="19.5" r="1.5"/><circle cx="17" cy="19.5" r="1.5"/></svg>',
    note: '<svg viewBox="0 0 24 24" fill="currentColor"><path d="M9 18.5V6l11-2.5v12"/><circle cx="6.5" cy="18.5" r="2.5"/><circle cx="17.5" cy="15.5" r="2.5"/><path d="M9 6l11-2.5v3L9 9z"/></svg>',
    home: '<svg viewBox="0 0 24 24" fill="currentColor"><path d="M3 11 12 3.5 21 11v9a1 1 0 0 1-1 1h-5v-6h-6v6H4a1 1 0 0 1-1-1z"/></svg>',
    friends: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><circle cx="9" cy="8" r="3.5"/><path d="M2.5 20c.6-3.6 3.2-5.5 6.5-5.5s5.9 1.9 6.5 5.5"/><circle cx="17" cy="9" r="2.6"/><path d="M17 14.5c2.4 0 4 1.5 4.5 4"/></svg>',
    inbox: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linejoin="round"><path d="M4 5h16v11H9l-5 4z"/></svg>',
    me: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><circle cx="12" cy="8" r="4"/><path d="M4 21c.8-4.2 4-6.5 8-6.5s7.2 2.3 8 6.5"/></svg>',
  };
  const esc = (t) => String(t).replace(/[&<>"']/g, (m) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[m]));
  let on = false;
  try { on = localStorage.getItem(KEY) === '1'; } catch (e) {}

  function el() {
    let o = $('#ttView');
    if (!o) {
      o = document.createElement('div'); o.id = 'ttView'; o.className = 'ttv'; o.setAttribute('aria-hidden', 'true');
      $('#frame').appendChild(o);
    }
    return o;
  }
  function update() {
    const o = $('#ttView');
    if (!on || !P) { if (o) o.classList.add('hidden'); return; }
    const S = settingsCache || {};
    const handle = (S.handle || 'ms.lia_love').replace(/^@/, '');
    const prod = productOf(P, S.products || []);
    const r = P.review || {};
    const btn = (r.linkName || (prod && (prod.linkName || prod.name)) || '').slice(0, 30);
    const cap = fullCaption(P, prod) || 'Your caption shows here';
    const v = el(); v.classList.remove('hidden');
    v.innerHTML = `
      <div class="ttv-status"><b>8:00</b><span class="ttv-sig"><i></i><i></i><i></i><i></i></span><span class="ttv-bat"></span></div>
      <div class="ttv-top"><span class="ttv-live">${ic.live}<em>LIVE</em></span><div class="ttv-tabs"><span>Following</span><span class="on">For You</span></div><span class="ttv-search">${ic.search}</span></div>
      <div class="ttv-rail">
        <div class="ttv-av"><span>${esc(handle[0] || 'L').toUpperCase()}</span><b>+</b></div>
        <div class="ttv-act">${ic.heart}</div>
        <div class="ttv-act">${ic.chat}</div>
        <div class="ttv-act">${ic.save}</div>
        <div class="ttv-act">${ic.share}</div>
        <div class="ttv-disc"></div>
      </div>
      <div class="ttv-info">
        ${btn ? `<div class="ttv-prod"><span class="ttv-cart">${ic.cart}</span><span class="ttv-pn">${esc(btn)}</span></div>` : ''}
        <div class="ttv-user">${esc(handle)}</div>
        <div class="ttv-cap">${esc(cap)}</div>
        <div class="ttv-snd">${ic.note}<span>original sound - ${esc(handle)}</span></div>
      </div>`;
  }
  function set(v) {
    on = v; try { localStorage.setItem(KEY, v ? '1' : '0'); } catch (e) {}
    const b = $('#ttvBtn'); if (b) { b.classList.toggle('on', v); b.setAttribute('aria-pressed', v); }
    update();
  }
  // the toggle sits next to "Skip cuts" under the player
  const tr = document.querySelector('.transport');
  if (tr) {
    const b = document.createElement('button'); b.id = 'ttvBtn'; b.className = 'btn sm ttv-btn' + (on ? ' on' : '');
    b.type = 'button'; b.title = 'Preview how the post looks in the TikTok app (not exported)'; b.setAttribute('aria-pressed', on);
    b.innerHTML = '<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true"><rect x="6" y="2.5" width="12" height="19" rx="2.5"/><path d="M10.5 18.5h3"/></svg> TikTok view';
    b.onclick = () => set(!on);
    tr.appendChild(b);
  }
  // keep it in step with the caption, product and button name
  const _rp = renderPanel;
  renderPanel = function () { const r = _rp.apply(this, arguments); update(); return r; };
  // caption / product / button edits in Post details
  let tm = null;
  const later = () => { if (!on) return; clearTimeout(tm); tm = setTimeout(update, 120); };
  document.addEventListener('input', later); document.addEventListener('change', later);
  return { update, set };
})();
