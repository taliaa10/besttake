/* =========================================================
   TEXT POSTS: a clip library sorted into sections (Before / Reveal / B-roll …) and a builder
   that picks clips per slot, stitches them into one video and opens it in the editor with
   your text on top. From there it's the same Approve → Export all → TikTok drafts.
   ========================================================= */
/* searchable product picker, same look and behavior as the one in the editor's review panel.
   It sits on top of a normal <select>, which stays the source of truth (value + change event). */
function productPick(sel, emptyLabel) {
  const mk = (tag, cls, text) => { const e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; };
  const S = () => settingsCache || SETTINGS_DEFAULT;
  const prods = () => S().products || [];
  sel.classList.add('prsel-hidden'); sel.tabIndex = -1;
  const pbtn = mk('button', 'prpick'); pbtn.type = 'button';
  const pop = mk('div', 'prpop hidden');
  const pq = mk('input', 'prpop-q'); pq.placeholder = 'Search, or paste a TikTok Shop link…'; pq.type = 'search';
  const plist = mk('div', 'prpop-list');
  pop.append(pq, plist);
  const wrap = mk('div', 'prpick-wrap'); sel.parentNode.insertBefore(wrap, sel); wrap.append(pbtn, pop, sel);
  const label = () => {
    const pr = prods().find(x => x.key === sel.value);
    pbtn.textContent = '';
    if (pr) pbtn.append(mk('span', 'prpick-n', pr.name), mk('span', 'prpick-b', pr.brand));
    else pbtn.append(mk('span', 'prpick-n muted', prods().length ? emptyLabel : 'No products yet'));
    pbtn.append(mk('span', 'prpick-c', '▾'));
  };
  const choose = (v) => {
    sel.value = v; closePop(); label(); sel.dispatchEvent(new Event('change'));
    if (!v) return;
    const s = S(); const u = s.productUse = s.productUse || {}; const e = u[v] = u[v] || { n: 0, last: 0 }; e.n++; e.last = Date.now();
    saveSettings();
  };
  let fromVids = null;
  const vidUse = () => { if (fromVids) return fromVids; fromVids = {}; try { for (const v of projects.values()) { const k = v.review && v.review.productKey; if (!k || v.demo) continue; const e = fromVids[k] = fromVids[k] || { n: 0, last: 0 }; e.n++; e.last = Math.max(e.last, v.created || 0); } } catch (er) {} return fromVids; };
  const useScore = (pr) => { const a = (S().productUse || {})[pr.key], b = vidUse()[pr.key]; if (!a && !b) return 0; const n = (a ? a.n : 0) + (b ? b.n : 0), last = Math.max(a ? a.last : 0, b ? b.last : 0); const days = (Date.now() - last) / 864e5; return n * Math.pow(0.5, days / 14) + (days < 1 ? 3 : days < 3 ? 1 : 0); };
  let hi = 0, shown = [];
  const item = (pr, i, q) => {
    const it = mk('button', 'prpop-it' + (i === hi ? ' hi' : '') + (pr.key === sel.value ? ' on' : '')); it.type = 'button';
    const sc = pr.showcase || {};
    const body = mk('div', 'prpop-body');
    body.append(mk('div', 'prpop-n', pr.name));
    const sub = [pr.shop || (q.length ? pr.brand : null), sc.price != null ? '$' + Number(sc.price).toFixed(2) : null, sc.bps != null ? Math.round(sc.bps / 100) + '% comm' : null, pr.showcase ? (sc.gone ? 'not in showcase' : sc.inStock === false ? 'out of stock' : null) : null, pr.id ? '…' + String(pr.id).slice(-4) : 'no ID'].filter(Boolean).join(' · ');
    if (sub) body.append(mk('div', 'prpop-s', sub));
    it.append(body);
    if (pr.id) { const ln = document.createElement('a'); ln.className = 'prpop-open'; ln.href = 'https://www.tiktok.com/shop/pdp/' + String(pr.id).replace(/\D/g, ''); ln.target = '_blank'; ln.rel = 'noopener'; ln.textContent = '↗'; ln.title = 'Open on TikTok Shop'; ln.onclick = (e) => e.stopPropagation(); ln.onmousedown = (e) => e.preventDefault(); it.append(ln); }
    if (sc.title) it.title = sc.title;
    it.onmousedown = (e) => e.preventDefault();
    it.onclick = () => choose(pr.key);
    return it;
  };
  const drawList = () => {
    if (typeof Showcase !== 'undefined' && Showcase.isLink && Showcase.isLink(pq.value)) { drawLink(); return; }
    const q = pq.value.trim().toLowerCase().split(/\s+/).filter(Boolean);
    const all = prods().slice().sort((a, b) => (a.key === sel.value ? -1 : b.key === sel.value ? 1 : 0) || ((a.showcase && a.showcase.gone) ? 1 : 0) - ((b.showcase && b.showcase.gone) ? 1 : 0) || (a.brand || '').localeCompare(b.brand || '') || a.name.localeCompare(b.name));
    shown = all.filter(pr => { const hay = `${pr.name} ${pr.brand} ${(pr.showcase && pr.showcase.title) || ''} ${pr.tags || ''}`.toLowerCase(); return q.every(w => hay.includes(w) || (w.length >= 4 && /^\d+$/.test(w) && String(pr.id || '').includes(w))); }).slice(0, 80);
    plist.innerHTML = ''; hi = Math.min(hi, Math.max(0, shown.length - 1));
    let top = 0;
    if (q.length) shown.sort((a, b) => useScore(b) - useScore(a));
    else {
      const t = prods().filter(pr => useScore(pr) > 0.05 && !(pr.showcase && pr.showcase.gone)).sort((a, b) => useScore(b) - useScore(a)).slice(0, 6);
      const cur = prods().find(x => x.key === sel.value);
      const rest = all.filter(pr => !t.includes(pr) && pr.key !== sel.value);
      shown = [...(cur && !t.includes(cur) ? [cur] : []), ...t, ...rest].slice(0, 120);
      top = (cur && !t.includes(cur) ? 1 : 0) + t.length;
    }
    // "any product" choice first, so you can clear it
    const any = mk('button', 'prpop-it' + (!sel.value ? ' on' : '')); any.type = 'button';
    const ab = mk('div', 'prpop-body'); ab.append(mk('div', 'prpop-n', emptyLabel)); any.append(ab);
    any.onmousedown = (e) => e.preventDefault(); any.onclick = () => choose('');
    if (!q.length) plist.append(any);
    let lastB = null;
    shown.forEach((pr, i) => {
      if (!q.length) {
        if (i === 0 && top) { plist.append(mk('div', 'prpop-h', 'Recent & most used')); lastB = '\u0000'; }
        else if (i >= top && pr.brand !== lastB) { plist.append(mk('div', 'prpop-h', pr.brand)); lastB = pr.brand; }
      }
      plist.append(item(pr, i, q));
    });
    if (!shown.length) plist.append(mk('div', 'prpop-e muted small', 'No match'));
    if (typeof openProducts === 'function') { const add = mk('button', 'prpop-it prpop-add', '+ Add a new product…'); add.type = 'button'; add.onclick = () => { closePop(); openProducts(false, true); }; plist.append(add); }
    if (typeof Showcase !== 'undefined' && Showcase.sync) { const syn = mk('button', 'prpop-it prpop-add', S().showcaseSyncedAt ? '↻ Sync TikTok showcase' : '↻ Pull in my TikTok showcase'); syn.type = 'button'; syn.onclick = () => { closePop(); Showcase.sync(); }; plist.append(syn); }
  };
  const drawLink = () => {
    shown = []; plist.innerHTML = '';
    const raw = pq.value.trim();
    const quick = (raw.match(/\/(\d{15,22})(?:[\/?#]|$)/) || raw.match(/^(\d{15,22})$/) || [])[1];
    const hit = quick && prods().find(p => String(p.id) === quick);
    const it = mk('button', 'prpop-it hi'); it.type = 'button';
    const body = mk('div', 'prpop-body');
    body.append(mk('div', 'prpop-n', hit ? hit.name : 'Use the product in this link'), mk('div', 'prpop-s', hit ? `${hit.brand} · already in your products · …${String(hit.id).slice(-4)}` : quick ? `Product …${quick.slice(-4)} · adds it to your products` : 'Finds the product number in the link'));
    it.append(body);
    const go = async () => {
      if (hit) { choose(hit.key); return; }
      it.disabled = true; body.firstChild.textContent = 'Reading the link…';
      try {
        const { pr, added } = await Showcase.addFromLink(raw);
        if (![...sel.options].some(o => o.value === pr.key)) { const o = document.createElement('option'); o.value = pr.key; o.textContent = pr.name; sel.append(o); }
        choose(pr.key); toast(added ? `Added ${pr.name} (${pr.brand}). Fix its name or brand in Products & settings if needed.` : `Picked ${pr.name}`, 5000);
      } catch (e) { it.disabled = false; body.firstChild.textContent = 'Use the product in this link'; body.lastChild.textContent = e.message || String(e); body.lastChild.style.whiteSpace = 'normal'; }
    };
    it.onmousedown = (e) => e.preventDefault(); it.onclick = go;
    shown.push({ key: null, _go: go });
    plist.append(it);
  };
  const onDoc = (e) => { if (!pop.contains(e.target) && !pbtn.contains(e.target)) closePop(); };
  function closePop() { pop.classList.add('hidden'); document.removeEventListener('pointerdown', onDoc, true); }
  const openPop = () => { fromVids = null; pq.value = ''; hi = 0; pop.classList.remove('hidden'); drawList(); document.addEventListener('pointerdown', onDoc, true); setTimeout(() => pq.focus({ preventScroll: true }), 0); };
  pbtn.onclick = () => pop.classList.contains('hidden') ? openPop() : closePop();
  pq.oninput = () => { hi = 0; drawList(); };
  pq.onkeydown = (e) => {
    e.stopPropagation();
    if (e.key === 'ArrowDown') { e.preventDefault(); hi = Math.min(shown.length - 1, hi + 1); drawList(); const h = plist.querySelector('.hi'); if (h) h.scrollIntoView({ block: 'nearest' }); }
    else if (e.key === 'ArrowUp') { e.preventDefault(); hi = Math.max(0, hi - 1); drawList(); const h = plist.querySelector('.hi'); if (h) h.scrollIntoView({ block: 'nearest' }); }
    else if (e.key === 'Enter') { e.preventDefault(); if (shown[hi]) shown[hi]._go ? shown[hi]._go() : choose(shown[hi].key); }
    else if (e.key === 'Escape') { e.preventDefault(); closePop(); pbtn.focus(); }
  };
  label();
  return { refresh: label, button: pbtn };
}

const TP = (() => {
  const DEF_SECTIONS = [
    { id: 'before', name: 'Before (hooks)', color: '#FFC27A', hint: 'Bloated, before skin, before body' },
    { id: 'reveal', name: 'Reveal', color: '#FF6F96', hint: 'Face, body, outfit after' },
    { id: 'broll', name: 'Product B-roll', color: '#7FE0B5', hint: 'Product shots to end on' },
  ];
  /* ---------- FRAMEWORKS: your proven post formulas. "classic" is the original Before → Reveal → B-roll.
     Each slot names the section it pulls from (My sections) and the shot type (Shot types view).
     Text lines can use fill-ins: {celeb} {event} {weeks} {holiday} ---------- */
  const FILLS = {
    celeb: { label: 'Celeb', opts: ['Cardi B', 'the Kardashians', 'Hailey Bieber'] },
    event: { label: 'Trip', opts: ['trip', 'cruise', 'vacation', 'girls trip', 'birthday trip', 'wedding'] },
    weeks: { label: 'When', opts: ['3 weeks', '6 weeks', '2 weeks', 'a month'] },
    holiday: { label: 'Holiday', opts: ['Christmas', 'the holidays', "New Year's", 'Thanksgiving', 'the weekend', 'my birthday'] },
  };
  const FRAMEWORKS = [
    { id: 'classic', name: 'Before → Reveal → B-roll (original)', color: '#8A8A99', slots: [
      { name: 'Before', section: 'before', shot: 'doorway', hint: 'POV: me before…', lines: [] },
      { name: 'Reveal', section: 'reveal', shot: 'kitchen_drink', hint: 'and now 👀', lines: [] },
      { name: 'B-roll', section: 'broll', shot: 'broll', hint: 'what I use', lines: [] },
    ], captions: [] },
    { id: 'not_lying', name: '"{celeb} was NOT lying"', color: '#F97316', note: 'Biggest viral hit · converts best', slots: [
      { name: 'Hook', section: 'before', shot: 'doorway', hint: 'doorway, hand over mouth', lines: ['{celeb} was NOT lying 😳', 'unfortunately {celeb} was NOT lying', "Y'all, {celeb} was NOT lying", 'turns out {celeb} was NOT lying 😳', 'so {celeb} was NOT lying?'] },
      { name: 'Reveal', section: 'reveal', shot: 'kitchen_drink', hint: 'kitchen, making it', lines: ['started lymphatic drainage cause I refused to go into 2027 the same 😮‍💨', 'started lymphatic drainage cs even at 35 imma just keep getting finer 😮‍💨'] },
      { name: 'B-roll', section: 'broll', shot: 'broll', hint: 'dropper into the glass', lines: ['one dropper a day stay consistent ;)', "it's cheap rn but I think the sale is about to end 😩"] },
    ], captions: ['no but why is it so low rn? 😭', "how are y'all getting it for so low rn? 😭", "this is insane 🥹 dk how it's so low??"] },
    { id: 'thank_you', name: '"Thank you {celeb}"', color: '#E8458B', note: 'Most consistent views · one clip', slots: [
      { name: 'Main clip', section: 'reveal', shot: 'kitchen_dance', hint: 'kitchen, dancing / making it', lines: ['everyone tell {celeb} thank you rn (u will be on the toilet)', 'Thank you {celeb} (yes u will be on the toilet 😅)', 'everyone tell {celeb} thank you rn', 'Thank you {celeb}'] },
      { name: 'End', section: 'broll', shot: 'broll', hint: 'holding the Mix up', lines: ['the bundle is literally pennies rn 😭'] },
    ], captions: ["ngl I didn't think it would work fr 😭", 'thank u girl for pmo 🥹', "seriously how are y'all getting it for so low rn? 🥹", 'ngl she ate with that one lil thing 🥲'] },
    { id: 'pov', name: '"pov: u listened to {celeb}\'s advice"', color: '#8B5CF6', note: 'Strong and consistent', slots: [
      { name: 'Hook', section: 'before', shot: 'mirror', hint: 'hands on hips, stomach showing', lines: ["pov: u listened to {celeb}'s advice 🤔"] },
      { name: 'Reveal', section: 'reveal', shot: 'kitchen_drink', hint: 'kitchen, holding the drops', lines: ['and drained your lymphatic system 😮‍💨'] },
      { name: 'B-roll', section: 'broll', shot: 'broll', hint: 'dropper B-roll + arrow', lines: ["it's cheap rn but I think the sale is about to end 😩"] },
    ], captions: ['thank u girl for pmo 🥹', "hold on cs i didn't think it would work fr 😭", 'no but why is it so low rn? 😭'] },
    { id: 'hype', name: '"Thanks to {celeb}… HYPE"', color: '#0EA5E9', note: 'One big hit, mixed since', slots: [
      { name: 'Hook', section: 'before', shot: 'doorway', hint: 'doorway, regretful look', lines: ['Thanks to {celeb} you fell for the lymphatic drainage HYPE 😩'] },
      { name: 'Reveal', section: 'reveal', shot: 'kitchen_drink', hint: 'drinking / stirring', lines: ['and got the bundle everyone is using to get tea af for 2027 😮‍💨'] },
      { name: 'B-roll', section: 'broll', shot: 'broll', hint: 'product B-roll', lines: ['one dropper a day stay consistent ;)', 'the bundle is literally pennies rn 😭'] },
    ], captions: ["why y'all ain't say nun bout this? 🤔"] },
    { id: 'stock', name: 'Back in stock + deadline', color: '#F59E0B', note: 'Your July 8.6M video is this one', slots: [
      { name: 'Hook', section: 'reveal', shot: 'kitchen_drink', hint: 'kitchen, sipping', lines: ['When the {event} is in {weeks} and ur magic potion is back in stock so u know what u gotta do', 'When the {event} is in {weeks} and your little hack is back in stock', 'When 2027 is around the corner and ur magic potion is finally back in stock so u know what u gotta do 😏'] },
      { name: 'B-roll', section: 'broll', shot: 'broll', hint: 'drink B-roll + arrow', lines: ["the sale is going crazy rn but I think it's ending soon 😩"] },
    ], captions: ["hold on cs i didn't think it would work fr 😭", 'not playing in 2027 😌'] },
    { id: 'regret', name: 'Fake regret', color: '#F43F5E', slots: [
      { name: 'Hook', section: 'reveal', shot: 'kitchen_drink', hint: 'drinking', lines: ['when u actually fell for the Leefar cutting mix HYPE and start to REGRET it… 😩'] },
      { name: 'Reveal', section: 'reveal', shot: 'kitchen_dance', hint: 'bottles on your head', lines: ["cs u didn't get the bundle that everyone's using to get TEA 😮‍💨"] },
    ], captions: ["why y'all ain't say nun bout this? 😭"] },
    { id: 'car', name: 'Car glow-up selfie', color: '#10B981', slots: [
      { name: 'Hook', section: 'before', shot: 'car', hint: 'car selfie', lines: ['you look so different now', 'Started lymphatic drainage to get rid of my 2 biggest insecurities', 'rare aesthetic: you decided to take lymphatic drainage dead serious'] },
      { name: 'Reveal', section: 'reveal', shot: 'kitchen_drink', hint: 'drops toward the camera', lines: ['and de-puffed my bloated face'] },
    ], captions: ["I seriously could cry. Y'all don't understand. 🥹😭🙏🏾", "y'all are lucky it's so low rn 😭"] },
    { id: 'holiday', name: 'Holiday overeating', color: '#84CC16', slots: [
      { name: 'Hook', section: 'before', shot: 'doorway', hint: 'doorway, pained funny face', lines: ['Did wayyy too much for {holiday} 🥴'] },
      { name: 'Reveal', section: 'reveal', shot: 'kitchen_drink', hint: 'dropper into your mouth', lines: ['one dropper daily just stay consistent 🙏'] },
    ], captions: ["how are y'all getting it for so low rn? 😭"] },
    { id: 'oneoff', name: 'One-liners', color: '#14B8A6', slots: [
      { name: 'Main clip', section: 'reveal', shot: 'kitchen_dance', hint: 'kitchen, holding it up', lines: ['ur not fat, ur inflamed (thx {celeb})', 'Can someone explain how tf one stick and one dropper unlocked a cheat code? 🤔', "I'm obsessed…"] },
      { name: 'B-roll', section: 'broll', shot: 'broll', hint: 'dropper B-roll + arrow', lines: [] },
    ], captions: ['no but why is it so low rn? 😭', 'literally insane 😭'] },
    { id: 'runway', name: 'Runway / supermodel', color: '#64748B', note: 'Made $0 so far · not in the daily 10', slots: [
      { name: 'Hook', section: 'before', shot: 'runway', hint: 'runway footage', lines: ['how the girlies are gonna be moving once they get on this', 'how to never bloat like a supermodel'] },
      { name: 'B-roll', section: 'broll', shot: 'broll', hint: 'stick + dropper', lines: ['one dropper daily stay consistent 😮‍💨'] },
    ], captions: ['The girlies at VS got it figured it out.'] },
  ];
  /* go-to sounds: BestTake can't download TikTok sounds, so each post just carries a note of which one to add in TikTok */
  const SOUNDS_DEFAULT = [
    { id: 'bry', name: 'Dance For You x Kiss it Better · bry', video: 'https://www.tiktok.com/@ms.lia_love/video/7703028289190792462', note: 'your 5.2M "NOT lying" + 1M "Thank you"' },
    { id: 'djdyl', name: 'Sound by DJ DYL', video: 'https://www.tiktok.com/@ms.lia_love/video/7664055813664705822', note: 'your 8.6M July "back in stock"' },
    { id: 'botanist', name: 'Sound by Botanist213', video: 'https://www.tiktok.com/@ms.lia_love/video/7704449551771372831', note: 'your 525K "HYPE"' },
    { id: 'pwr', name: 'Sound by pwr.hungry', video: 'https://www.tiktok.com/@ms.lia_love/video/7706273716308610335', note: 'your 327K "pov"' },
    { id: 'prince', name: 'Sound by princemixes', video: 'https://www.tiktok.com/@ms.lia_love/video/7715602221957729567', note: 'your Thanksgiving post' },
    { id: 'ive', name: 'Sound by Ive ⋆˚࿔', video: 'https://www.tiktok.com/@ms.lia_love/video/7713262270859545886', note: 'your cruise post' },
    { id: 'dee', name: 'Sound by dee', video: 'https://www.tiktok.com/@ms.lia_love/video/7701435819378199839', note: 'your car glow-up' },
    { id: 'loverboy', name: 'Loverboy · Mariah Carey', video: 'https://www.tiktok.com/@ms.lia_love/video/7711032621949537567', note: '"ur not fat, ur inflamed"' },
    { id: 'sasha', name: 'tell me what you want · Sasha Keable', video: 'https://www.tiktok.com/@ms.lia_love/video/7701516019327700255', note: 'runway post' },
  ];
  const FW_SOUND = { not_lying: 'bry', thank_you: 'bry', hype: 'botanist', pov: 'pwr', stock: 'djdyl', holiday: 'prince', car: 'dee', oneoff: 'loverboy', runway: 'sasha' };
  const DAILY_DEFAULT = { not_lying: 2, thank_you: 1, pov: 1, hype: 1, stock: 1, regret: 1, car: 1, holiday: 1, oneoff: 1, runway: 0 };
  // Shot types: a second, optional way to sort the same clips. They're tags (clip.shot), so your sections never change.
  const SHOTS = [
    { id: 'doorway', name: 'Doorway shock', color: '#F97316', hint: 'Hand over mouth, regretful look' },
    { id: 'mirror', name: 'Hands-on-hips / mirror', color: '#8B5CF6', hint: 'Stomach showing, matching set' },
    { id: 'kitchen_dance', name: 'Kitchen dance', color: '#E8458B', hint: 'Swaying, holding it up' },
    { id: 'kitchen_drink', name: 'Kitchen drinking / making it', color: '#FF6F96', hint: 'Sipping, stirring, drops' },
    { id: 'broll', name: 'Product B-roll', color: '#7FE0B5', hint: 'Dropper, sticks, honey-bear cup' },
    { id: 'car', name: 'Car selfie', color: '#10B981', hint: 'Talking to camera in the car' },
    { id: 'runway', name: 'Runway / other footage', color: '#64748B', hint: 'Footage that isn’t you' },
  ];
  const F = () => FRAMEWORKS.find(f => f.id === fwId) || FRAMEWORKS[0];
  let fwId = 'classic', libMode = 'sections';
  let picks = [], texts = [], fills = {}, caption = '', soundId = '';
  const soundLib = () => (settingsCache && settingsCache.tpSounds) || SOUNDS_DEFAULT;
  const soundById = (id) => soundLib().find(s => s.id === id) || null;
  const soundNote = (id) => { const s = soundById(id); return s ? { name: s.name, url: s.url || '', video: s.video || '' } : null; };
  const usedKeys = (fw) => Object.keys(FILLS).filter(k => fw.slots.some(sl => sl.lines.some(l => l.includes('{' + k + '}'))) || (fw.name || '').includes('{' + k + '}'));
  const fillIn = (t, vals) => String(t).replace(/\{(\w+)\}/g, (m, k) => vals[k] != null ? vals[k] : m);
  const rand = (a) => a[Math.floor(Math.random() * a.length)];
  // clips she keeps adding get picked more often (learned from approved posts)
  const wpick = (pool) => { const LR = window.btTPLearned && window.btTPLearned(); if (!LR) return rand(pool); const w = pool.map(c => LR.weight(c.id)); let r = Math.random() * w.reduce((a, b) => a + b, 0); for (let i = 0; i < pool.length; i++) { r -= w[i]; if (r <= 0) return pool[i]; } return pool[pool.length - 1]; };
  const fwLabel = (fw) => fw.name.replace('{celeb}', '[celeb]');
  function resetPost() {
    const fw = F();
    picks = fw.slots.map(() => []);
    fills = {}; for (const k of usedKeys(fw)) fills[k] = (FILLS[k].opts[0]);
    texts = fw.slots.map(sl => sl.lines.length ? fillIn(sl.lines[0], fills) : '');
    caption = fw.captions[0] || '';
    soundId = FW_SOUND[fw.id] && soundById(FW_SOUND[fw.id]) ? FW_SOUND[fw.id] : '';
  }
  resetPost();
  let armed = -1;   // a step whose + was tapped: the next clip clicked goes there, from any section
  const slotSec = (sl) => libMode === 'shot' ? sl.shot : sl.section;
  const secOf = (c) => libMode === 'shot' ? (c.shot || 'unsorted') : c.section;
  const slotTakes = (sl, c) => slotSec(sl) === secOf(c) || sl.section === c.section || (c.shot && sl.shot === c.shot);
  // text style: remembered between sessions (default Outline); Make today's posts uses it too
  let tstyle = null;
  const curStyle = () => tstyle || S().tpStyle || 'outline';
  let filter = '', query = '';
  const thumbs = new Map();
  const S = () => settingsCache || SETTINGS_DEFAULT;
  const sections = () => (S().tpSections && S().tpSections.length ? S().tpSections : DEF_SECTIONS);
  // Unsorted: dump everything here first, sort it later
  const UNSORTED = { id: 'unsorted', name: 'Unsorted', color: '#8A8A99', hint: 'Drop all your clips here, sort them later' };
  const UNTAGGED = { id: 'unsorted', name: 'No shot type yet', color: '#8A8A99', hint: 'Drag each clip into a shot type below. Your sections stay as they are.' };
  const allSecs = () => libMode === 'shot' ? [UNTAGGED, ...SHOTS] : [UNSORTED, ...sections()];
  const setSec = (c, secId) => { if (libMode === 'shot') c.shot = secId === 'unsorted' ? '' : secId; else c.section = secId; };
  async function moveClip(id, secId) {
    const s = await getSettings(); const c = (s.tpClips || []).find(x => x.id === id); if (!c || secOf(c) === secId) return;
    setSec(c, secId); picks = picks.map(a => a.filter(x => x !== id));
    await saveSettings(); render();
  }
  const clips = () => S().tpClips || [];
  const clipById = (id) => clips().find(c => c.id === id);
  const prodName = (key) => { const p = (S().products || []).find(x => x.key === key); return p ? p.name : ''; };
  const esc = (t) => String(t).replace(/[&<>"']/g, (m) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[m]));

  async function thumbOf(id) {
    if (thumbs.has(id)) return thumbs.get(id);
    const t = await Store.getFile('tpthumb:' + id);
    thumbs.set(id, t || null); return t || null;
  }
  async function paintThumb(el, id) { const t = await thumbOf(id); if (t && el.isConnected !== false) el.style.backgroundImage = `url("${t}")`; }

  /* ---------- library ---------- */
  async function upload(files, sectionId) {
    const s = await getSettings(); s.tpClips = s.tpClips || [];
    if (!s.tpSections || !s.tpSections.length) s.tpSections = DEF_SECTIONS.map(x => ({ ...x }));
    let n = 0;
    for (const f of files) {
      if (!/^video\//.test(f.type) && !/\.(mov|mp4|m4v)$/i.test(f.name)) continue;
      const url = URL.createObjectURL(f);
      try {
        const meta = await loadVideoMeta(url);
        const id = 'c' + uid();
        await Store.putFile('tp:' + id, f);
        if (meta.thumb) { await Store.putFile('tpthumb:' + id, meta.thumb); thumbs.set(id, meta.thumb); }
        const nc = { id, name: f.name.replace(/\.[^.]+$/, '').slice(0, 40), section: libMode === 'shot' ? 'unsorted' : sectionId, shot: libMode === 'shot' && sectionId !== 'unsorted' ? sectionId : '', product: filter || '', dur: +meta.duration.toFixed(2), added: Date.now() };
        s.tpClips.push(nc);
        n++;
      } catch (e) { toast(`Couldn't read ${f.name}`); }
      URL.revokeObjectURL(url);
    }
    if (n) { await saveSettings(); render(); toast(`Added ${n} clip${n > 1 ? 's' : ''}`); }
  }
  /* a clip made in the editor (Save to my clips): your edits baked in, no text */
  async function addRendered(blob, o) {
    const s = await getSettings(); s.tpClips = s.tpClips || [];
    if (!s.tpSections || !s.tpSections.length) s.tpSections = DEF_SECTIONS.map(x => ({ ...x }));
    const id = 'c' + uid();
    const f = new File([blob], (o.name || 'Edited clip') + '.mp4', { type: 'video/mp4' });
    const url = URL.createObjectURL(f);
    let meta = { duration: 0, thumb: null };
    try { meta = await loadVideoMeta(url); } catch (e) {}
    URL.revokeObjectURL(url);
    await Store.putFile('tp:' + id, f);
    if (meta.thumb) { await Store.putFile('tpthumb:' + id, meta.thumb); thumbs.set(id, meta.thumb); }
    s.tpClips.push({ id, name: (o.name || 'Edited clip').slice(0, 40), section: o.section || 'unsorted', shot: '', product: o.product || '', dur: +(meta.duration || 0).toFixed(2), added: Date.now(), edited: true, ...(o.from ? { fromPost: o.from } : {}) });
    await saveSettings();
    try { render(); } catch (e) {}
    return id;
  }
  window.tpAddRendered = addRendered;
  /* ---------- bulk select: pick many clips, then move / tag / delete them together ---------- */
  let selMode = false, chosen = new Set(), lastPick = null;
  function setSelMode(v) { selMode = v; if (!v) chosen.clear(); render(); }
  /* drag-select: press on an empty spot in the library and drag a box over clips */
  let marq = null, justMarqueed = false;
  function marqueeStart(e) {
    if (e.button !== 0 || e.target.closest('.tpclip, button, select, input, textarea, label, a, [contenteditable=true]')) return;
    const base = (e.shiftKey || e.metaKey || e.ctrlKey || selMode) ? new Set(chosen) : new Set();
    marq = { x: e.clientX, y: e.clientY, base, box: null, moved: false };
    document.addEventListener('pointermove', marqueeMove);
    document.addEventListener('pointerup', marqueeEnd, { once: true });
  }
  function marqueeMove(e) {
    if (!marq) return;
    if (!marq.moved && Math.hypot(e.clientX - marq.x, e.clientY - marq.y) < 6) return;
    if (!marq.moved) {
      marq.moved = true; e.preventDefault();
      marq.box = document.createElement('div'); marq.box.className = 'tpmarq'; document.body.appendChild(marq.box);
      document.body.classList.add('tpnoselect');
      if (!selMode) { selMode = true; $('#tpView').classList.add('selmode'); }
    }
    const l = Math.min(marq.x, e.clientX), t = Math.min(marq.y, e.clientY), r = Math.max(marq.x, e.clientX), b = Math.max(marq.y, e.clientY);
    Object.assign(marq.box.style, { left: l + 'px', top: t + 'px', width: (r - l) + 'px', height: (b - t) + 'px' });
    chosen = new Set(marq.base);
    for (const el of $$('.tpclip')) {
      const q = el.getBoundingClientRect(), rr = el.parentElement.getBoundingClientRect();
      if (el.parentElement.classList.contains('clamp') && q.top >= rr.bottom - 4) continue;   // tucked away under "Show all"
      if (q.right > l && q.left < r && q.bottom > t && q.top < b) chosen.add(el.dataset.id);
    }
    paintChosen();
  }
  function marqueeEnd() {
    document.removeEventListener('pointermove', marqueeMove);
    if (marq && marq.moved) { marq.box.remove(); document.body.classList.remove('tpnoselect'); justMarqueed = true; setTimeout(() => { justMarqueed = false; }, 0); }
    marq = null;
  }
  function toggleChosen(id, range) {
    if (range && lastPick) {   // Shift-click: everything between the last clip and this one
      const ids = $$('.tpclip').map(el => el.dataset.id), a = ids.indexOf(lastPick), b = ids.indexOf(id);
      if (a >= 0 && b >= 0) { for (const x of ids.slice(Math.min(a, b), Math.max(a, b) + 1)) chosen.add(x); lastPick = id; paintChosen(); return; }
    }
    if (chosen.has(id)) chosen.delete(id); else chosen.add(id);
    lastPick = id; paintChosen();
  }
  function paintChosen() {
    $$('.tpclip').forEach(el => { const on = chosen.has(el.dataset.id); el.classList.toggle('chosen', on); el.setAttribute('aria-pressed', on); });
    const bar = $('#tpBulk'); if (!bar) return;
    bar.classList.toggle('show', selMode); bar.inert = !selMode; bar.setAttribute('aria-hidden', String(!selMode));
    $('#tpBulkN').textContent = chosen.size ? `${chosen.size} selected` : 'Select clips';
    $('#tpBulkHint').textContent = chosen.size ? 'Drag any of them into a section to move them all' : 'Click, Shift-click, or drag a box over clips';
    $$('#tpBulk .needsel').forEach(b => b.disabled = !chosen.size);
    const allFav = chosen.size && [...chosen].every(id => (clipById(id) || {}).fav);
    const sb = $('#tpBulkStar'); if (sb) { sb.textContent = allFav ? '☆ Unstar' : '★ Star'; sb.classList.toggle('on', !!allFav); }
    const mv = $('#tpBulkMove'); mv.innerHTML = '<option value="">Move to…</option>' + allSecs().map(x => `<option value="${esc(x.id)}">${esc(x.name)}</option>`).join('');
    const pr = $('#tpBulkProd'); pr.innerHTML = '<option value="">Set product…</option><option value="__none">No product</option>' + (S().products || []).map(p => `<option value="${esc(p.key)}">${esc(p.name)}</option>`).join('');
  }
  async function bulkMove(secId) {
    const s = await getSettings(); let n = 0;
    for (const c of s.tpClips || []) if (chosen.has(c.id) && secOf(c) !== secId) { setSec(c, secId); n++; }
    picks = picks.map(a => a.filter(x => !chosen.has(x)));
    await saveSettings(); toast(`Moved ${n} clip${n === 1 ? '' : 's'} to ${(allSecs().find(x => x.id === secId) || {}).name}`);
    chosen.clear(); render();
  }
  async function bulkProduct(key) {
    const s = await getSettings();
    for (const c of s.tpClips || []) if (chosen.has(c.id)) c.product = key === '__none' ? '' : key;
    await saveSettings(); toast(`Updated ${chosen.size} clip${chosen.size === 1 ? '' : 's'}`); render();
  }
  async function bulkStar() {
    if (!chosen.size) return;
    const s = await getSettings(), sel = (s.tpClips || []).filter(c => chosen.has(c.id));
    const on = !sel.every(c => c.fav);
    for (const c of sel) c.fav = on;
    await saveSettings(); toast(`${on ? 'Starred' : 'Unstarred'} ${sel.length} clip${sel.length === 1 ? '' : 's'}`); render();
  }
  async function bulkDelete() {
    const n = chosen.size; if (!n) return;
    if (!(await ask(`Remove ${n} clip${n === 1 ? '' : 's'} from your clip library?`, 'Remove'))) return;
    const s = await getSettings(); s.tpClips = (s.tpClips || []).filter(c => !chosen.has(c.id));
    picks = picks.map(a => a.filter(x => !chosen.has(x)));
    chosen.clear(); await saveSettings(); render();
  }
  async function removeClip(id) {
    const c = clipById(id); if (!c) return;
    if (!(await ask(`Remove “${c.name}” from your clip library?`, 'Remove'))) return;
    const s = await getSettings(); s.tpClips = s.tpClips.filter(x => x.id !== id);
    picks = picks.map(a => a.filter(x => x !== id));
    await saveSettings(); render();
  }
  async function addSection() {
    const s = await getSettings();
    if (!s.tpSections || !s.tpSections.length) s.tpSections = DEF_SECTIONS.map(x => ({ ...x }));
    const cols = ['#B5A4FF', '#85B7EB', '#F0997B', '#97C459', '#ED93B1'];
    s.tpSections.push({ id: 's' + uid(), name: 'New section', color: cols[s.tpSections.length % cols.length], hint: '' });
    await saveSettings(); render();
  }
  async function renameSection(id, name) {
    const s = await getSettings();
    if (!s.tpSections || !s.tpSections.length) s.tpSections = DEF_SECTIONS.map(x => ({ ...x }));
    const sec = s.tpSections.find(x => x.id === id); if (!sec) return;
    sec.name = name.trim().slice(0, 40) || sec.name; await saveSettings(); render();
  }
  async function deleteSection(id) {
    if (FRAMEWORKS.some(fw => fw.slots.some(sl => sl.section === id))) { toast('This section is used by your frameworks, so it stays'); return; }
    if (clips().some(c => c.section === id)) { toast('Move or remove its clips first'); return; }
    const s = await getSettings(); s.tpSections = sections().filter(x => x.id !== id); await saveSettings(); render();
  }
  async function setClipProduct(id, key) { const s = await getSettings(); const c = s.tpClips.find(x => x.id === id); if (c) { c.product = key; await saveSettings(); } }

  /* ---------- builder ---------- */
  function slotFor(c, id) {
    const sl = F().slots;
    let k = sl.findIndex((s, i) => slotTakes(s, c) && !picks[i].length);
    if (k < 0) k = sl.findIndex((s, i) => slotTakes(s, c) && !picks[i].includes(id));
    return k;
  }
  function addPick(id) {
    const c = clipById(id); if (!c) return;
    if (armed >= 0 && armed < F().slots.length) {
      const k = armed; armed = -1;
      if (picks[k].includes(id)) { toast('Already in that step'); renderBuilder(); return; }
      picks[k].push(id); renderBuilder(); markPicked(); return;
    }
    const k = slotFor(c, id);
    if (k < 0) { toast(secOf(c) === 'unsorted' && c.section === 'unsorted' ? 'Sort this clip into a section first (drag it, or use Move to)' : F().slots.some(sl => slotTakes(sl, c)) ? 'Already picked. Click it in the builder to take it out.' : 'Tap + on the step you want, then click this clip to add it there'); return; }
    picks[k].push(id); renderBuilder(); markPicked();
  }
  function poolFor(sl, prod, avoid) {
    const ok = (c) => !prod || !c.product || c.product === prod;
    let pool = libMode === 'shot' ? clips().filter(c => c.shot === sl.shot && ok(c)) : [];
    if (!pool.length) pool = clips().filter(c => c.section === sl.section && ok(c));   // shot type empty → fall back to your sections
    // starred clips win when a section has any, even after they've all been used once in today's batch (then they repeat)
    if (S().tpStarFirst !== false) { const fav = pool.filter(c => c.fav); if (fav.length) pool = fav; }
    const LR = window.btTPLearned && window.btTPLearned();
    if (LR && LR.avoid.size) { const k = pool.filter(c => c.fav || !LR.avoid.has(c.id)); if (k.length) pool = k; }   // clips she keeps taking out (a star overrides)
    if (avoid && avoid.size) { const fresh = pool.filter(c => !avoid.has(c.id)); if (fresh.length) pool = fresh; }   // spread clips across the batch
    return pool;
  }
  async function toggleStar(id) {
    const s = await getSettings(); const c = (s.tpClips || []).find(x => x.id === id); if (!c) return;
    c.fav = !c.fav; await saveSettings(); render();
  }
  function shuffleSlot(k, quiet) {
    const sl = F().slots[k], prod = $('#tpProduct').value;
    let pool = poolFor(sl, prod);
    if (!pool.length) { if (!quiet) toast(`No clips for ${sl.name} yet`); return; }
    // keep however many clips you already had there (1 if none), just swap which ones
    const n = Math.min(pool.length, Math.max(1, picks[k].length));
    const fresh = pool.filter(c => !picks[k].includes(c.id)).sort(() => Math.random() - 0.5);
    const rest = pool.filter(c => picks[k].includes(c.id)).sort(() => Math.random() - 0.5);
    picks[k] = fresh.concat(rest).slice(0, n).map(c => c.id);
  }
  const sectionName = (id) => (allSecs().find(x => x.id === id) || sections().find(x => x.id === id) || { name: id }).name;
  function nextText(k) {
    const sl = F().slots[k]; if (!sl.lines.length) { toast('No saved lines for this one. Use Pick copy or type your own.'); return; }
    const opts = sl.lines.map(l => fillIn(l, fills));
    const i = opts.indexOf(texts[k]);
    texts[k] = opts[(i + 1) % opts.length];
  }
  function setFill(key, val) {
    const old = fills[key]; fills[key] = val;
    if (old && val && old !== val) texts = texts.map(t => t.split(old).join(val));
  }
  function paintSound() {
    const sel = $('#tpSound'); if (!sel) return;
    sel.innerHTML = '<option value="">No sound note</option>' + soundLib().map(s => `<option value="${esc(s.id)}">${esc(s.name)}</option>`).join('') + '<option value="__add">＋ Add a sound…</option>';
    sel.value = soundById(soundId) ? soundId : '';
    const s = soundById(soundId), open = $('#tpSndOpen');
    const link = s && (s.url || s.video);
    open.classList.toggle('hidden', !link); if (link) { open.href = link; open.title = s.url ? 'Open the sound on TikTok' : `Open ${s.note || 'the video'} that used it`; }
    $('#tpSndHint').textContent = s ? (s.note ? `Won on ${s.note}. ` : '') + 'Add it in TikTok when you post (Favorites).' : 'Pick the TikTok sound you’ll add when you post.';
  }
  async function addSound(name, url) {
    const s = await getSettings();
    s.tpSounds = (s.tpSounds && s.tpSounds.length ? s.tpSounds : SOUNDS_DEFAULT.map(x => ({ ...x })));
    const id = 's' + uid(); s.tpSounds.push({ id, name: name.slice(0, 80), url: /^https:\/\//.test(url) ? url : '' });
    await saveSettings(); soundId = id; paintSound();
  }
  async function setFramework(id) {
    fwId = id; resetPost();
    const s = await getSettings(); s.tpFramework = id; await saveSettings();
    renderBuilder(); markPicked();
  }
  async function setLibMode(m) {
    libMode = m; picks = picks.map(() => []);
    const s = await getSettings(); s.tpLibMode = m; await saveSettings();
    render();
  }

  /* ---------- rendering ---------- */
  function render() {
    paintDailyBtn();
    if (!$('#tpView')) return;
    const box = $('#tpSections'); box.innerHTML = '';
    const sel = $('#tpFilter'), cur = filter;
    sel.innerHTML = '<option value="">All products</option>' + (S().products || []).map(p => `<option value="${esc(p.key)}">${esc(p.name)}</option>`).join('');
    sel.value = cur;
    for (const sec of allSecs()) {
      const list = clips().filter(c => secOf(c) === sec.id && (!filter || c.product === filter || !c.product) && (!query || c.name.toLowerCase().includes(query)))
        .map((c, i) => [c, i]).sort((a, b) => (b[0].fav ? 1 : 0) - (a[0].fav ? 1 : 0) || a[1] - b[1]).map(x => x[0]);   // starred first, otherwise your order
      const nFav = list.filter(c => c.fav).length;
      const wrap = document.createElement('section'); wrap.className = 'tpsec';
      wrap.innerHTML = `<div class="tpsec-head"><span class="tpdot" style="background:${esc(sec.color)}"></span><h2 class="tpsec-name" title="Double-click to rename">${esc(sec.name)}</h2><span class="muted small">${esc(sec.hint || '')}</span><span class="spacer"></span><button class="linkish tpmore hidden" type="button"></button><span class="muted small">${nFav ? `<span class="tpfavn">★ ${nFav}</span> · ` : ''}${list.length} clip${list.length === 1 ? '' : 's'}</span><label class="btn sm${sec.id === 'unsorted' ? ' primary' : ''}">Upload<input type="file" accept="video/*,.mov,.mp4,.m4v" multiple hidden></label>${sec.id === 'unsorted' || libMode === 'shot' || FRAMEWORKS.some(fw => fw.slots.some(sl => sl.section === sec.id)) ? '' : '<button class="btn sm danger tpdelsec">Delete</button>'}</div><div class="tpclips wrap"></div>`;
      if (sec.id === 'unsorted') wrap.classList.add('tpunsorted');
      wrap.querySelector('input').onchange = (e) => { const f = [...(e.target.files || [])]; e.target.value = ''; if (f.length) upload(f, sec.id); };
      const del = wrap.querySelector('.tpdelsec'); if (del) del.onclick = () => deleteSection(sec.id);
      const nm = wrap.querySelector('.tpsec-name');
      if (sec.id !== 'unsorted' && libMode !== 'shot') nm.ondblclick = () => { nm.contentEditable = 'true'; nm.focus(); document.execCommand && document.execCommand('selectAll', false, null); };
      nm.onblur = () => { if (nm.contentEditable === 'true') { nm.contentEditable = 'false'; renameSection(sec.id, nm.textContent); } };
      nm.onkeydown = (e) => { if (e.key === 'Enter') { e.preventDefault(); nm.blur(); } };
      wrap.addEventListener('dragover', (e) => { e.preventDefault(); wrap.classList.add('over'); });
      wrap.addEventListener('dragleave', () => wrap.classList.remove('over'));
      wrap.addEventListener('drop', (e) => {
        e.preventDefault(); e.stopPropagation(); wrap.classList.remove('over');
        const cid = e.dataTransfer.getData('text/bt-clip');
        if (cid && chosen.has(cid) && chosen.size > 1) bulkMove(sec.id);   // dragging one selected clip moves them all
        else if (cid) moveClip(cid, sec.id); else upload([...e.dataTransfer.files], sec.id);
      });
      const row = wrap.querySelector('.tpclips');
      for (const c of list) {
        const t = document.createElement('div'); t.className = 'tpclip'; t.dataset.id = c.id; t.title = `${c.name} · click to add`;
        t.innerHTML = `<div class="tpthumb"><span class="tpdur">${fmt(c.dur)}</span><button class="tpstar${c.fav ? ' on' : ''}" aria-pressed="${c.fav ? 'true' : 'false'}" aria-label="${c.fav ? 'Unstar' : 'Star'} ${esc(c.name)}" title="${c.fav ? 'Starred: used first' : 'Star it: used first in this section'}">★</button><button class="tpx" aria-label="Remove clip">×</button><button class="tpplay" aria-label="Preview ${esc(c.name)}" title="Open the big preview (or point at a clip and press Space)"><svg width="12" height="12" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M7 4l13 8-13 8z"/></svg></button></div><span class="tpname"></span><select class="tpprod" aria-label="Product for this clip"><option value="">No product</option>${(S().products || []).map(p => `<option value="${esc(p.key)}">${esc(p.name)}</option>`).join('')}</select><select class="tpprod tpmove" aria-label="Move this clip to a section"><option value="">${libMode === 'shot' ? 'Shot type…' : 'Move to…'}</option>${allSecs().filter(x => x.id !== secOf(c)).map(x => `<option value="${esc(x.id)}">${esc(x.name)}</option>`).join('')}</select>`;
        t.draggable = true;
        t.addEventListener('dragstart', (e) => { e.dataTransfer.setData('text/bt-clip', c.id); e.dataTransfer.effectAllowed = 'move'; t.classList.add('dragging'); });
        t.addEventListener('dragend', () => t.classList.remove('dragging'));
        const mv = t.querySelector('.tpmove'); mv.onclick = (e) => e.stopPropagation(); mv.onchange = (e) => { e.stopPropagation(); if (mv.value) moveClip(c.id, mv.value); };
        t.querySelector('.tpname').textContent = c.name;
        const ps = t.querySelector('.tpprod'); ps.value = c.product || '';
        ps.onclick = (e) => e.stopPropagation(); ps.onchange = (e) => { e.stopPropagation(); setClipProduct(c.id, ps.value); };
        t.querySelector('.tpx').onclick = (e) => { e.stopPropagation(); removeClip(c.id); };
        t.querySelector('.tpstar').onclick = (e) => { e.stopPropagation(); toggleStar(c.id); };
        if (c.fav) t.classList.add('fav');
        t.onclick = (e) => {
          if (justMarqueed) return;
          if (selMode) toggleChosen(c.id, e.shiftKey);
          else if (e.metaKey || e.ctrlKey || e.shiftKey) { selMode = true; $('#tpView').classList.add('selmode'); toggleChosen(c.id, e.shiftKey); }   // ⌘/Ctrl-click or Shift-click starts selecting
          else addPick(c.id);
        };
        paintThumb(t.querySelector('.tpthumb'), c.id);
        const th = t.querySelector('.tpthumb');
        th.addEventListener('mouseenter', () => { hoverId = c.id; hoverPlay(th, c.id); });
        th.addEventListener('mouseleave', () => { if (hoverId === c.id) hoverId = null; hoverStop(th); });
        t.querySelector('.tpplay').onclick = (e) => { e.stopPropagation(); openPreview(c.id); };
        row.append(t);
      }
      if (!list.length) { const e = document.createElement('div'); e.className = 'tpempty'; e.textContent = sec.id === 'unsorted' ? (libMode === 'shot' ? 'Every clip has a shot type' : 'Drop all your clips here, then drag each one into a section below') : (libMode === 'shot' ? 'Drag clips here to tag them with this shot type' : 'Drop clips here, or drag them in from Unsorted'); row.append(e); }
      box.append(wrap);
      clampRows(wrap, sec.id, list.length);
    }
    const lm = $('#tpLibMode'); if (lm) lm.value = libMode;
    $('#tpNewSec').classList.toggle('hidden', libMode === 'shot');
    $('#tpShotNote').classList.toggle('hidden', libMode !== 'shot');
    renderBuilder(); markPicked();
  }
  /* each section shows 2 rows of clips; "Show all" opens the rest */
  const expanded = new Set();
  function clampRows(wrap, id, n) {
    requestAnimationFrame(() => {
      const row = wrap.querySelector('.tpclips'), more = wrap.querySelector('.tpmore'), first = row.querySelector('.tpclip');
      if (!first || !more) return;
      const lim = first.offsetHeight * 2 + 12;
      const tooTall = row.scrollHeight > lim + 6;
      const perRow = Math.max(1, Math.floor((row.clientWidth + 10) / (first.offsetWidth + 10)));
      const open = expanded.has(id);
      row.style.setProperty('--clamp', lim + 'px');
      row.classList.toggle('clamp', tooTall && !open);
      more.classList.toggle('hidden', !tooTall);
      more.textContent = open ? 'Show less' : `Show all ${n}`;
      more.title = open ? '' : `${Math.max(0, n - perRow * 2)} more`;
      more.onclick = () => { if (expanded.has(id)) expanded.delete(id); else expanded.add(id); clampRows(wrap, id, n); };
    });
  }
  function markPicked() { const all = picks.flat(); $$('.tpclip').forEach(el => el.classList.toggle('picked', all.includes(el.dataset.id))); $('#tpView').classList.toggle('selmode', selMode); paintChosen(); }
  function renderBuilder() {
    const box = $('#tpSlots'); if (!box) return; box.innerHTML = '';
    const ps = $('#tpProduct'), cur = ps.value;
    ps.innerHTML = '<option value="">Pick the product…</option>' + (S().products || []).map(p => `<option value="${esc(p.key)}">${esc(p.name)}</option>`).join('');
    ps.value = cur;
    if (!ps._pick) ps._pick = productPick(ps, 'Pick the product…'); else ps._pick.refresh();
    const fw = F();
    const fs = $('#tpFw');
    if (fs) { fs.innerHTML = FRAMEWORKS.map(f => `<option value="${esc(f.id)}">${esc(fwLabel(f))}</option>`).join(''); fs.value = fw.id; }
    const note = $('#tpFwNote'); if (note) { note.textContent = fw.note || (fw.id === 'classic' ? 'Your original format' : ''); note.style.borderColor = fw.color; }
    const fb = $('#tpFills'); fb.innerHTML = '';
    for (const key of usedKeys(fw)) {
      const def = FILLS[key], lab = document.createElement('label'); lab.className = 'tpfill';
      lab.innerHTML = `<span>${esc(def.label)}</span><input list="tpfl-${key}" aria-label="${esc(def.label)}"><datalist id="tpfl-${key}">${def.opts.map(o => `<option value="${esc(o)}">`).join('')}</datalist>`;
      const inp = lab.querySelector('input'); inp.value = fills[key] || '';
      inp.onchange = () => { setFill(key, inp.value.trim()); renderBuilder(); };
      fb.append(lab);
    }
    let total = 0;
    fw.slots.forEach((sl, k) => {
      const sec = (libMode === 'shot' ? SHOTS.find(x => x.id === sl.shot) : sections().find(x => x.id === sl.section)) || { color: fw.color || '#888' };
      const d = document.createElement('div'); d.className = 'tpslot';
      d.innerHTML = `<div class="tpslot-head"><span class="tpnum" style="background:${esc(sec.color)}">${k + 1}</span><b>${esc(sl.name)}</b><span class="muted small tpfrom" title="Clips come from here">${esc(sectionName(slotSec(sl)))}</span><span class="spacer"></span></div><div class="tpslot-btns">${sl.lines.length > 1 ? '<button class="btn sm tpnext" title="Next saved line for this framework">New text</button>' : ''}<button class="btn sm tpcopy" title="Pick post text from your Trakr Copy Vault">Pick copy</button><button class="btn sm tpshuf">Shuffle</button></div><div class="tppicks"></div><textarea class="tptxt" rows="2" placeholder="Text on screen (${esc(sl.hint)})" aria-label="Text on screen for ${esc(sl.name)}"></textarea>`;
      const nx = d.querySelector('.tpnext'); if (nx) nx.onclick = () => { nextText(k); renderBuilder(); };
      const ti = d.querySelector('.tptxt'); ti.value = texts[k]; ti.oninput = () => { texts[k] = ti.value; };
      d.querySelector('.tpcopy').onclick = (e) => {
        const pr = (S().products || []).find(x => x.key === $('#tpProduct').value);
        Trakr.picker(e.currentTarget, { kind: 'post_text', brand: pr && pr.brand, title: 'Post text from Trakr', onPick: (it, bl) => {
          if (bl.length <= 1) { texts[k] = it.copyText.trim(); }
          else {
            // copy blocks fill the sections in order; anything extra goes in the last one
            const n = F().slots.length;
            for (let j = 0; j < n; j++) texts[j] = j < n - 1 ? (bl[j] || '') : bl.slice(j).join('\n\n');
            toast(`Filled ${Math.min(bl.length, n)} sections from ${bl.length} copy blocks`);
          }
          renderBuilder();
        } });
      };
      d.querySelector('.tpshuf').onclick = () => { shuffleSlot(k); renderBuilder(); markPicked(); };
      const row = d.querySelector('.tppicks');
      for (const id of picks[k]) {
        const c = clipById(id); if (!c) continue; total += c.dur;
        const t = document.createElement('button'); t.className = 'tppick'; t.title = `${c.name} · click to take out`; t.setAttribute('aria-label', `Take out ${c.name}`);
        t.innerHTML = `<span class="tpdur">${fmt(c.dur)}</span>`;
        t.onclick = () => { picks[k] = picks[k].filter(x => x !== id); renderBuilder(); markPicked(); };
        paintThumb(t, id); row.append(t);
      }
      const add = document.createElement('button'); add.className = 'tpadd' + (armed === k ? ' on' : ''); add.textContent = '+';
      add.title = armed === k ? 'Now click any clip, from any section, to add it here (tap again to cancel)' : `Click clips in ${sectionName(slotSec(sl))} to add them, or tap here to add a clip from any section`;
      add.setAttribute('aria-label', `Add a clip from any section to ${sl.name}`);
      add.onclick = () => { armed = armed === k ? -1 : k; renderBuilder(); if (armed === k) toast(`Click any clip to add it to ${sl.name}`); };
      row.append(add);
      box.append(d);
    });
    $('#tpTotal').textContent = `${fmt(total)} total`;
    const cap = $('#tpCaption'); if (cap && document.activeElement !== cap) cap.value = caption;
    $('#tpCapNext').classList.toggle('hidden', (fw.captions || []).length < 2);
    paintSound();
    presetChips($('#tpStyles'), curStyle(), async (p) => { tstyle = p.style; const st = await getSettings(); st.tpStyle = p.style; await saveSettings(); renderBuilder(); });
  }

  /* ---------- stitch the picked clips into one 1080×1920 video ---------- */
  async function stitch(list, progress) {
    const vcfg = await pickVideoCodec();
    const SR = 48000, CH = 2;
    let acfg = { codec: 'mp4a.40.2', sampleRate: SR, numberOfChannels: CH, bitrate: 192000 };
    if (!(await AudioEncoder.isConfigSupported(acfg).catch(() => ({}))).supported) acfg = { codec: 'opus', sampleRate: SR, numberOfChannels: CH, bitrate: 160000 };
    const muxer = new Mp4Muxer.Muxer({ target: new Mp4Muxer.ArrayBufferTarget(), video: { codec: 'avc', width: OUT_W, height: OUT_H, frameRate: FPS }, audio: { codec: acfg.codec === 'opus' ? 'opus' : 'aac', numberOfChannels: CH, sampleRate: SR }, fastStart: 'in-memory', firstTimestampBehavior: 'offset' });
    let encErr = null;
    // durations snapped to whole frames so sound and picture stay together
    const lens = list.map(c => Math.max(1, Math.round(c.dur * FPS)));
    const totalFrames = lens.reduce((a, b) => a + b, 0), totalN = Math.round(totalFrames / FPS * SR);
    // ---- sound: each clip decoded, laid end to end
    const out = [new Float32Array(totalN), new Float32Array(totalN)];
    let at = 0;
    for (let i = 0; i < list.length; i++) {
      progress(i / list.length * 0.15, `Reading sound ${i + 1} of ${list.length}…`);
      const n = Math.round(lens[i] / FPS * SR);
      try {
        let b = await decodeAudio(list[i].file);
        if (b.sampleRate !== SR) b = await resampleBuffer(b, SR);
        for (let c = 0; c < CH; c++) {
          const src = b.getChannelData(Math.min(c, b.numberOfChannels - 1)), m = Math.min(n, src.length), fade = Math.min(400, m >> 2);
          for (let k = 0; k < m; k++) out[c][at + k] = src[k] * Math.min(1, (k + 1) / fade, (m - k) / fade);
        }
      } catch (e) { /* a clip with no sound stays silent */ }
      at += n;
    }
    const ae = new AudioEncoder({ output: (ch, m) => muxer.addAudioChunk(ch, m), error: (e) => encErr = e });
    ae.configure(acfg);
    for (let i = 0; i < totalN; i += 4096) {
      const n = Math.min(4096, totalN - i), data = new Float32Array(n * CH);
      for (let c = 0; c < CH; c++) data.set(out[c].subarray(i, i + n), c * n);
      const ad = new AudioData({ format: 'f32-planar', sampleRate: SR, numberOfFrames: n, numberOfChannels: CH, timestamp: Math.round(i / SR * 1e6), data });
      ae.encode(ad); ad.close();
    }
    await ae.flush(); ae.close();
    // ---- picture
    const ve = new VideoEncoder({ output: (ch, m) => muxer.addVideoChunk(ch, m), error: (e) => encErr = e });
    ve.configure(vcfg);
    const cv = document.createElement('canvas'); cv.width = OUT_W; cv.height = OUT_H; const c2 = cv.getContext('2d');
    let base = 0;
    for (let i = 0; i < list.length; i++) {
      const url = URL.createObjectURL(list[i].file);
      const xv = document.createElement('video'); xv.muted = true; xv.playsInline = true; xv.preload = 'auto'; xv.src = url;
      xv.style.cssText = 'position:fixed;left:0;top:0;width:64px;height:114px;opacity:0.01;pointer-events:none;z-index:-1';
      document.body.appendChild(xv);
      try {
        await new Promise((res, rej) => { xv.onloadeddata = res; xv.onerror = () => rej(new Error(`Couldn't read ${list[i].name}`)); });
        const n = lens[i], end = Math.min(xv.duration, n / FPS);
        await grabFrames(xv, [[0, end, 1]], FPS, n, async (k) => {
          if (encErr) throw encErr;
          if (exportCancel) throw new Error('cancelled');
          drawFrame(c2, xv, 'fill');
          const f = new VideoFrame(cv, { timestamp: Math.round((base + k) * 1e6 / FPS), duration: Math.round(1e6 / FPS) });
          ve.encode(f, { keyFrame: (base + k) % (FPS * 2) === 0 }); f.close();
          if (k % 6 === 0) progress(0.15 + 0.8 * (base + k) / totalFrames, `Stitching clip ${i + 1} of ${list.length}…`);
        }, () => ve.encodeQueueSize);
      } finally { xv.pause(); xv.remove(); URL.revokeObjectURL(url); }
      base += lens[i];
    }
    await ve.flush(); ve.close();
    if (encErr) throw encErr;
    muxer.finalize();
    const audio = new AudioBuffer({ numberOfChannels: CH, length: Math.max(1, totalN), sampleRate: SR });
    for (let c = 0; c < CH; c++) audio.copyToChannel(out[c], c);
    return { blob: new Blob([muxer.target.buffer], { type: 'video/mp4' }), lens: lens.map(n => n / FPS), audio };
  }

  /* builds one text post from a framework + picks + texts and saves it as a project. Returns its id. */
  async function makeOne(post, progress) {
    const { fw, picks: pk, texts: tx, style, productKey, caption: capText, sound, linkName } = post;
    const ids = pk.flat(), list = [];
    for (const id of ids) {
      const c = clipById(id), file = await Store.getFile('tp:' + id);
      if (!c || !file) throw new Error('A picked clip is missing. Take it out and pick another.');
      list.push({ ...c, file });
    }
    const slotOfId = (id) => pk.findIndex(a => a.includes(id));
    const { blob, lens, audio } = await stitch(list, progress);
    let acc = 0;
    const segments = list.map((c, i) => { const s = { id: i, start: +acc.toFixed(3), end: +(acc + lens[i]).toFixed(3), keep: true, reason: 'keep', text: `${fw.slots[slotOfId(ids[i])].name} · ${c.name}` }; acc += lens[i]; return s; });
    const total = +acc.toFixed(3);
    let waveform = [];
    try { waveform = peaks(await to16k(audio), 50); } catch (e) {}
    const pr = TEXT_PRESETS.find(x => x.style === style) || TEXT_PRESETS[2];
    const overlays = [];
    fw.slots.forEach((sl, k) => {
      const n = pk[k].length; if (!n) return;
      const first = ids.indexOf(pk[k][0]), dur = pk[k].reduce((a, id) => a + lens[ids.indexOf(id)], 0);
      const start = segments[first].start, txt = (tx[k] || '').trim();
      if (txt) overlays.push({ id: uid(), type: 'text', v2style: true, text: txt, x: 0.5, y: 0.3, size: 64, color: pr.color, bg: pr.bg || '#FFFFFF', style: pr.style, start, end: +(start + dur).toFixed(3) });
    });
    // what she taught it on earlier approved posts (text spot/size, stickers, edge trims, speed)
    const LR = window.btTPLearned && window.btTPLearned(), learned = [];
    const t0 = { x: 0.5, y: 0.3, size: 64 };
    if (LR && LR.n >= 3 && LR.text) {
      t0.x = +Math.min(0.9, Math.max(0.1, 0.5 + LR.text.dx)).toFixed(3); t0.y = +Math.min(0.9, Math.max(0.08, 0.3 + LR.text.dy)).toFixed(3); t0.size = Math.round(64 * LR.text.sr);
      for (const o of overlays) { o.x = t0.x; o.y = t0.y; o.size = t0.size; }
      learned.push('text spot');
    }
    const stIds = [];
    if (LR && LR.n >= 3) for (const r of LR.stickers) {
      const i = list.findIndex(c => c.section === r.sec); if (i < 0) continue;
      const sg = segments[i], at = +Math.min(sg.end - 0.3, sg.start + r.dt).toFixed(3);
      const o = { id: uid(), type: 'sticker', kind: r.kind, color: r.color, x: +r.x.toFixed(3), y: +r.y.toFixed(3), w: +r.w.toFixed(3), rot: Math.round(r.rot), start: at, end: +Math.min(total, at + r.len).toFixed(3) };
      overlays.push(o); stIds.push(o.id); learned.push(r.kind + ' sticker');
    }
    const fwTextIds = overlays.filter(o => o.type === 'text').map(o => o.id);   // the framework's own texts (what she edits from)
    // text she keeps adding to this framework (a CTA, her own line) goes on for her
    for (const r of ((LR && LR.addRules && LR.addRules[fw.id]) || [])) {
      const i = Math.max(0, list.length - 1 - (r.fromEnd || 0)), sg = segments[i];
      const st = +Math.min(sg.end - 0.3, sg.start + (r.dt || 0)).toFixed(3);
      overlays.push({ id: uid(), type: 'text', v2style: true, text: r.text, x: r.x ?? 0.5, y: r.y ?? 0.7, size: r.size || 64, style: r.style || pr.style, color: r.color || pr.color, bg: r.bg || pr.bg || '#FFFFFF', start: st, end: +(r.toEnd ? total : Math.min(total, st + (r.len || 3))).toFixed(3), ...(r.trakrId ? { trakrId: r.trakrId, trakrKind: r.kind } : {}) });
      learned.push('your text');
    }
    let segs = segments;
    if (LR && LR.n >= 3 && (LR.head || LR.tail || LR.speed)) {
      segs = []; let nid = 0;
      for (const s of segments) {
        const len = s.end - s.start, h = Math.min(LR.head, len * 0.25), tl = Math.min(LR.tail, len * 0.25);
        if (h >= 0.03) segs.push({ id: nid++, start: s.start, end: +(s.start + h).toFixed(3), keep: false, reason: 'trim', text: s.text });
        segs.push({ ...s, id: nid++, start: +(s.start + (h >= 0.03 ? h : 0)).toFixed(3), end: +(s.end - (tl >= 0.03 ? tl : 0)).toFixed(3), ...(LR.speed ? { speed: LR.speed } : {}) });
        if (tl >= 0.03) segs.push({ id: nid++, start: +(s.end - tl).toFixed(3), end: s.end, keep: false, reason: 'trim', text: s.text });
      }
      if (LR.head || LR.tail) learned.push('edge trims');
      if (LR.speed) learned.push(LR.speed + 'x speed');
    }
    const first = tx.map(t => (t || '').trim()).filter(Boolean)[0] || '';
    const id = 'p' + uid();
    const file = new File([blob], 'text post.mp4', { type: 'video/mp4' });
    const meta = await loadVideoMeta(URL.createObjectURL(file)).catch(() => ({ thumb: null }));
    const p = {
      // the original clips behind each piece: export draws from these, so the picture is compressed once, not twice
      sources: list.map((c, i) => ({ file: 'tp:' + c.id, from: segments[i].start, to: segments[i].end })),
      id, kind: 'textpost', name: first ? first.slice(0, 40) : 'Text post', created: Date.now(), status: 'ready', progress: 1,
      duration: total, width: OUT_W, height: OUT_H, thumb: meta.thumb, segments: segs, words: [], waveform, voice: [], sync: [], fixed: true, ai: null, picks: [],
      overlays, sounds: [], effects: [], captions: { ...DEFAULT_CAPTIONS, v2: true }, settings: { ...Engine.DEFAULTS, best_take: false }, fit: 'fill',
      tpBase: { clips: ids.slice(), text: t0, stickers: stIds, texts: fwTextIds }, learnedApplied: learned, ...(LR && LR.speed && LR.n >= 3 ? { defaultSpeed: LR.speed } : {}),
      review: { productKey: productKey || null, framework: fw.id, soundNote: sound || null, ...(linkName ? { linkName: linkName.slice(0, 30), linkPicked: true } : {}), ...(capText && capText.trim() ? { caption: capText.trim(), captionSource: 'you' } : {}) },
    };
    await Store.putFile(id, file);
    projects.set(id, p); await Store.putProject(p);
    return id;
  }
  /* ---------- add a clip from any section into a post that's already made (editor's "Add clip") ----------
     The post is rebuilt from its original clips with the new one slotted in after the clip at time T;
     everything after it (text, effects, cuts, sounds) moves over by the new clip's length. */
  /* clips you deleted on the timeline (every bit of them cut) are dropped from the post before it's rebuilt,
     so they don't get stitched in again and the clip count is right. Returns the time map old → new. */
  function dropDeadSources(p) {
    const alive = (s) => p.segments.some(g => g.keep && g.end > s.from + 0.02 && g.start < s.to - 0.02);
    const maps = [];
    for (let i = p.sources.length - 1; i >= 0; i--) {
      const s = p.sources[i]; if (alive(s) || p.sources.length <= 1) continue;
      const A = s.from, B = s.to, D = B - A, r3 = (x) => +x.toFixed(3);
      const m = (x) => x <= A ? x : x >= B ? r3(x - D) : A;
      const inside = (o) => o.start >= A - 1e-3 && o.end <= B + 1e-3;
      p.segments = p.segments.filter(g => !inside(g)).map(g => ({ ...g, start: m(g.start), end: m(g.end) })).filter(g => g.end - g.start > 0.005);
      p.overlays = (p.overlays || []).filter(o => !inside(o)).map(o => ({ ...o, start: m(o.start), end: m(o.end) })).filter(o => o.end - o.start >= 0.05);
      p.effects = (p.effects || []).filter(e => !inside(e)).map(e => ({ ...e, start: m(e.start), end: m(e.end), ...(e.at != null ? { at: m(e.at) } : {}) })).filter(e => e.end - e.start >= 0.05);
      for (const so of p.sounds || []) if (so.at != null) so.at = m(so.at);
      p.words = (p.words || []).filter(w => w.end <= A + 1e-3 || w.start >= B - 1e-3).map(w => ({ ...w, start: m(w.start), end: m(w.end) }));
      p.sources.splice(i, 1);
      for (const q of p.sources) if (q.from >= B - 1e-3) { q.from = r3(q.from - D); q.to = r3(q.to - D); }
      p.duration = r3((p.duration || B) - D);
      maps.push(m);
    }
    return (x) => maps.reduce((v, f) => f(v), x);
  }
  async function insertClip(pid, clipId, T, progress) {
    const p = projects.get(pid);
    if (!p || !Array.isArray(p.sources) || !p.sources.length) throw new Error('Adding clips works on text posts.');
    T = dropDeadSources(p)(T);
    const nc = clipById(clipId); if (!nc) throw new Error('That clip is no longer in your library.');
    const newFile = await Store.getFile('tp:' + clipId); if (!newFile) throw new Error('That clip’s video is missing. Add it to the library again.');
    const list = [];
    for (const s of p.sources) {
      const id = s.file.replace(/^tp:/, ''), file = await Store.getFile(s.file);
      if (!file) throw new Error('One of this post’s clips is no longer in your library, so the post can’t be rebuilt.');
      list.push({ ...(clipById(id) || { id, name: 'clip' }), dur: s.to - s.from, file });
    }
    let i = p.sources.findIndex(s => T >= s.from - 1e-6 && T < s.to - 1e-6);
    if (i < 0) i = p.sources.length - 1;
    const Tins = p.sources[i].to;
    list.splice(i + 1, 0, { ...nc, file: newFile });
    const { blob, lens, audio } = await stitch(list, progress);
    const L = lens[i + 1], eps = 1e-4;
    const mS = (x) => (x >= Tins - eps ? +(x + L).toFixed(3) : x);              // a start at/after the insert point moves
    const mE = (x) => (x > Tins + eps ? +(x + L).toFixed(3) : x);               // an end exactly at it stays
    const span = (o) => { const s0 = o.start, e0 = o.end; o.start = mS(s0); o.end = (s0 < Tins - eps && e0 > Tins + eps) ? +(e0 + L).toFixed(3) : mE(e0); };
    // cuts: split one that runs across the insert point, move the rest, add the new clip as a kept piece
    const segs = [];
    let nid = Math.max(0, ...p.segments.map(s => +s.id || 0)) + 1;
    for (const s of p.segments) {
      if (s.start < Tins - eps && s.end > Tins + eps) { segs.push({ ...s, end: Tins }); segs.push({ ...s, id: nid++, start: +(Tins + L).toFixed(3), end: +(s.end + L).toFixed(3) }); }
      else segs.push({ ...s, start: mS(s.start), end: mE(s.end) });
    }
    segs.push({ id: nid++, start: +Tins.toFixed(3), end: +(Tins + L).toFixed(3), keep: true, reason: 'keep', text: `${sectionName(nc.section)} · ${nc.name}` });
    segs.sort((a, b) => a.start - b.start);
    p.segments = segs;
    for (const o of p.overlays || []) span(o);
    for (const e of p.effects || []) { span(e); if (e.at != null) e.at = mS(e.at); }
    for (const s of p.sounds || []) if (s.at != null) s.at = mS(s.at);
    for (const w of p.words || []) { w.start = mS(w.start); w.end = mE(w.end); }
    let acc = 0;
    p.sources = list.map((c, k) => { const s = { file: 'tp:' + c.id, from: +acc.toFixed(3), to: +(acc + lens[k]).toFixed(3) }; acc += lens[k]; return s; });
    p.duration = +acc.toFixed(3);
    try { p.waveform = peaks(await to16k(audio), 50); } catch (e) {}
    await Store.putFile(pid, new File([blob], 'text post.mp4', { type: 'video/mp4' }));
    await Store.putProject(p);
    if (window.btRefreshCover) await window.btRefreshCover(p, true).catch(() => {});   // new first clip → new cover
    return { at: Tins, len: L };
  }
  /* ---------- duplicate one clip of a made post (editor's Duplicate, ⌘D) ----------
     The clip at time T is stitched in twice; the copy keeps the original's cuts, speed, flips and quick actions
     (no text: overlays stay with the original). Everything after it moves over by the copy's length. */
  async function duplicateClip(pid, T, progress) {
    const p = projects.get(pid);
    if (!p || !Array.isArray(p.sources) || !p.sources.length) throw new Error('Duplicating clips works on text posts.');
    T = dropDeadSources(p)(T);
    const list = [];
    for (const s of p.sources) {
      const id = s.file.replace(/^tp:/, ''), file = await Store.getFile(s.file);
      if (!file) throw new Error('One of this post’s clips is no longer in your library, so the post can’t be rebuilt.');
      list.push({ ...(clipById(id) || { id, name: 'clip' }), dur: s.to - s.from, file });
    }
    let i = p.sources.findIndex(s => T >= s.from - 1e-6 && T < s.to - 1e-6);
    if (i < 0) i = p.sources.length - 1;
    const A = p.sources[i].from, Tins = p.sources[i].to;
    list.splice(i + 1, 0, { ...list[i] });
    const { blob, lens, audio } = await stitch(list, progress);
    const L = lens[i + 1], eps = 1e-4, r3 = (x) => +x.toFixed(3);
    const mS = (x) => (x >= Tins - eps ? r3(x + L) : x);
    const mE = (x) => (x > Tins + eps ? r3(x + L) : x);
    const span = (o) => { const s0 = o.start, e0 = o.end; o.start = mS(s0); o.end = (s0 < Tins - eps && e0 > Tins + eps) ? r3(e0 + L) : mE(e0); };
    const inside = (o) => o.start >= A - eps && o.end <= Tins + eps;
    const D = Tins - A, cp = (x) => r3(Math.min(Tins + L, x + D));    // original → copy
    let nid = Math.max(0, ...p.segments.map(s => +s.id || 0)) + 1;
    const copies = p.segments.filter(inside).map(g => ({ ...g, id: nid++, start: cp(g.start), end: cp(g.end), ...(g.ord != null ? { ord: undefined } : {}) }));
    const fxCopies = (p.effects || []).filter(inside).map(e => ({ ...e, id: (e.id != null ? String(e.id) + 'd' + nid++ : undefined), start: cp(e.start), end: cp(e.end), ...(e.at != null ? { at: cp(e.at) } : {}) }));
    const segs = [];
    for (const g of p.segments) {
      if (g.start < Tins - eps && g.end > Tins + eps) { segs.push({ ...g, end: Tins }); segs.push({ ...g, id: nid++, start: r3(Tins + L), end: r3(g.end + L) }); }
      else segs.push({ ...g, start: mS(g.start), end: mE(g.end) });
    }
    p.segments = segs.concat(copies.filter(g => g.end - g.start > 0.005)).sort((a, b) => a.start - b.start);
    for (const o of p.overlays || []) span(o);
    for (const e of p.effects || []) { span(e); if (e.at != null) e.at = mS(e.at); }
    p.effects = (p.effects || []).concat(fxCopies);
    for (const x of p.sounds || []) if (x.at != null) x.at = mS(x.at);
    for (const w of p.words || []) { w.start = mS(w.start); w.end = mE(w.end); }
    let acc = 0;
    p.sources = list.map((c, k) => { const s = { file: 'tp:' + c.id, from: r3(acc), to: r3(acc + lens[k]) }; acc += lens[k]; return s; });
    p.duration = r3(acc);
    try { p.waveform = peaks(await to16k(audio), 50); } catch (e) {}
    await Store.putFile(pid, new File([blob], 'text post.mp4', { type: 'video/mp4' }));
    await Store.putProject(p);
    return { at: Tins, len: L };
  }
  window.tpDuplicateClip = duplicateClip;
  /* ---------- swap one clip of a made post for another clip (editor's "Replace clip") ----------
     The post is rebuilt with clip i swapped. Anything inside the old clip is stretched/squeezed to fit the new one;
     everything after it moves by the difference in length. The old clip's cuts are dropped: the new clip plays whole. */
  async function replaceClip(pid, clipId, T, progress) {
    const p = projects.get(pid);
    if (!p || !Array.isArray(p.sources) || !p.sources.length) throw new Error('Replacing clips works on text posts.');
    T = dropDeadSources(p)(T);
    const nc = clipById(clipId); if (!nc) throw new Error('That clip is no longer in your library.');
    const newFile = await Store.getFile('tp:' + clipId); if (!newFile) throw new Error('That clip’s video is missing. Add it to the library again.');
    let i = p.sources.findIndex(s => T >= s.from - 1e-6 && T < s.to - 1e-6);
    if (i < 0) i = p.sources.length - 1;
    const list = [];
    for (let k = 0; k < p.sources.length; k++) {
      if (k === i) { list.push({ ...nc, file: newFile }); continue; }
      const s = p.sources[k], id = s.file.replace(/^tp:/, ''), file = await Store.getFile(s.file);
      if (!file) throw new Error('One of this post’s clips is no longer in your library, so the post can’t be rebuilt.');
      list.push({ ...(clipById(id) || { id, name: 'clip' }), dur: s.to - s.from, file });
    }
    const A = p.sources[i].from, B = p.sources[i].to, Lold = B - A;
    const { blob, lens, audio } = await stitch(list, progress);
    const Lnew = lens[i], D = Lnew - Lold, eps = 1e-4, r3 = (x) => +x.toFixed(3);
    const map = (x) => x <= A + eps ? x : x >= B - eps ? r3(x + D) : r3(A + (x - A) * Lnew / Lold);
    const span = (o) => { o.start = map(o.start); o.end = Math.max(o.start + 0.05, map(o.end)); };
    const segs = [];
    let nid = Math.max(0, ...p.segments.map(s => +s.id || 0)) + 1;
    for (const s of p.segments) {
      if (s.end <= A + eps) segs.push(s);
      else if (s.start >= B - eps) segs.push({ ...s, start: r3(s.start + D), end: r3(s.end + D) });
      else {   // touches the old clip: keep only the parts outside it
        if (s.start < A - eps) segs.push({ ...s, end: A });
        if (s.end > B + eps) segs.push({ ...s, id: nid++, start: r3(B + D), end: r3(s.end + D) });
      }
    }
    segs.push({ id: nid++, start: r3(A), end: r3(A + Lnew), keep: true, reason: 'keep', text: `${sectionName(nc.section)} · ${nc.name}` });
    segs.sort((a, b) => a.start - b.start);
    p.segments = segs;
    for (const o of p.overlays || []) span(o);
    for (const e of p.effects || []) { span(e); if (e.at != null) e.at = map(e.at); }
    for (const s of p.sounds || []) if (s.at != null) s.at = map(s.at);
    p.words = (p.words || []).filter(w => w.end <= A + eps || w.start >= B - eps).map(w => ({ ...w, start: map(w.start), end: map(w.end) }));
    let acc = 0;
    p.sources = list.map((c, k) => { const s = { file: 'tp:' + c.id, from: r3(acc), to: r3(acc + lens[k]) }; acc += lens[k]; return s; });
    p.duration = r3(acc);
    try { p.waveform = peaks(await to16k(audio), 50); } catch (e) {}
    await Store.putFile(pid, new File([blob], 'text post.mp4', { type: 'video/mp4' }));
    await Store.putProject(p);
    if (window.btRefreshCover) await window.btRefreshCover(p, true).catch(() => {});   // new first clip → new cover
    return { at: A, len: Lnew };
  }
  window.tpReplaceClip = replaceClip;
  window.tpMakeOne = makeOne;
  window.tpInsertClip = insertClip;
  // sound rotation: remember when each sound was last given to a post so batches don't keep repeating one
  const soundLast = () => (S().tpSoundLast || {});
  function markSound(id) { const s = settingsCache; if (!s || !id) return; s.tpSoundLast = { ...(s.tpSoundLast || {}), [id]: Date.now() }; saveSettings(); }
  function pickSound(fw, usedSnd) {
    const lib = soundLib(); if (!lib.length) return null;
    const last = soundLast(), day = 20 * 3600e3, now = Date.now();
    const f = FW_SOUND[fw.id];
    if (f && soundById(f) && !usedSnd.has(f) && !(now - (last[f] || 0) < day)) return f;
    const free = lib.filter(s => !usedSnd.has(s.id)), pool = free.length ? free : lib;
    const oldest = Math.min(...pool.map(s => last[s.id] || 0));
    return rand(pool.filter(s => (last[s.id] || 0) - oldest < 3600e3)).id;   // least recently used (ties broken at random)
  }
  window.tpSounds = () => ({ list: soundLib(), last: soundLast(), note: soundNote, mark: markSound });
  window.tpLibrary = () => ({ sections: sections(), clips: clips(), sectionName, paintThumb });

  /* ---------- Export the clip library for the BestTake native app (Mac + iPhone).
     Writes ~/Documents/BestTake Library Export/: clips/<id>.<ext> + library.json
     (sections in order, and each clip's name, section, shot type and product). ---------- */
  async function exportForNative() {
    const s = await getSettings(), list = clips();
    if (!list.length) { toast('No clips in your library yet'); return; }
    const desk = await desktopFull(); if (!desk) return;
    const dir = await homePath(desk, '~/Documents/BestTake Library Export');
    await desk.fs.mkdir(`${dir}/clips`, { recursive: true });
    $('#bxLog').textContent = ''; $('#bxLog').classList.add('hidden');
    $('#bxCancel').classList.remove('hidden'); $('#bxClose').classList.add('hidden'); exportCancel = false;
    const prods = s.products || [];
    const out = [];
    let done = 0, missing = 0;
    for (let i = 0; i < list.length && !exportCancel; i++) {
      const c = list[i];
      bx('Exporting your clip library', `${i + 1} of ${list.length}: ${c.name}`, i / list.length);
      const f = await Store.getFile('tp:' + c.id);
      if (!f) { missing++; continue; }
      const ext = ((f.name || '').match(/\.(mov|mp4|m4v)$/i) || [, (f.type || '').includes('quicktime') ? 'mov' : 'mp4'])[1].toLowerCase();
      const file = `${c.id}.${ext}`;
      // Big clips go over in 8 MB pieces (one huge write hangs); the native app joins them on import.
      const PART = 8 * 1024 * 1024;
      const parts = f.size > PART ? Math.ceil(f.size / PART) : 0;
      if (!parts) {
        const st = await desk.fs.stat(`${dir}/clips/${file}`).catch(() => null);
        if (!st || st.size !== f.size) await desk.fs.writeFile(`${dir}/clips/${file}`, new Uint8Array(await f.arrayBuffer()));
      } else {
        for (let k = 0; k < parts && !exportCancel; k++) {
          const name = `${dir}/clips/${file}.part${String(k).padStart(4, '0')}`;
          const want = Math.min(PART, f.size - k * PART);
          const st = await desk.fs.stat(name).catch(() => null);
          if (st && st.size === want) continue;   // already there from an earlier run
          bx(null, `${i + 1} of ${list.length}: ${c.name} (${Math.round(100 * k / parts)}%)`, (i + k / parts) / list.length);
          await desk.fs.writeFile(name, new Uint8Array(await f.slice(k * PART, k * PART + want).arrayBuffer()));
        }
      }
      const pr = prods.find(p => p.key === c.product);
      out.push({ id: c.id, file, parts, size: f.size, name: c.name || '', section: c.section || 'unsorted', shot: c.shot || '', product: c.product || '',
                 productName: pr ? pr.name : '', productBrand: pr ? pr.brand : '', starred: !!c.fav, dur: c.dur || 0, added: c.added || 0 });
      done++;
    }
    const lib = { version: 1, exportedAt: new Date().toISOString(),
                  sections: sections().map(x => ({ id: x.id, name: x.name, color: x.color, hint: x.hint || '' })), clips: out };
    await desk.fs.writeFile(`${dir}/library.json`, JSON.stringify(lib, null, 2), 'utf8');
    bxDone(exportCancel ? `Stopped after ${done} clips` : `Exported ${done} clip${done === 1 ? '' : 's'}`,
      `Saved to Documents › BestTake Library Export. In the BestTake app on your Mac: Text posts › Import from web app.` + (missing ? ` ${missing} clip${missing === 1 ? ' was' : 's were'} missing its video and was skipped.` : ''));
  }

  async function make() {
    if (!picks.flat().length) { toast('Pick some clips first: click them, or hit Shuffle all'); return; }
    if (!canExport()) { toast('Making videos works in the BestTake Mac app (or Chrome).'); return; }
    exportCancel = false;
    $('#bxLog').textContent = ''; $('#bxLog').classList.add('hidden');
    $('#bxCancel').classList.remove('hidden'); $('#bxClose').classList.add('hidden'); $('#bxDrafts').classList.add('hidden');
    try {
      const id = await makeOne({ fw: F(), picks, texts, style: curStyle(), productKey: $('#tpProduct').value, caption, sound: soundNote(soundId) }, (f, label) => bx('Making your text post', label, f));
      bx(null, 'Opening it in the editor…', 0.97);
      $('#batchModal').classList.add('hidden');
      resetPost();
      showView('th');
      location.hash = '#' + id;
      toast('Text post ready: drag, trim, add sounds, then Approve');
    } catch (e) {
      if (String(e.message) === 'cancelled') { $('#batchModal').classList.add('hidden'); return; }
      console.error(e); bxDone('Couldn’t make the video', String(e.message || e));
    }
  }

  /* ---------- Make today's 10: one draft per framework in your daily lineup ---------- */
  const daily = () => ({ ...DAILY_DEFAULT, ...(S().fwDaily || {}) });
  function openDaily() {
    let m = $('#tpDailyModal');
    if (!m) {
      m = document.createElement('div'); m.id = 'tpDailyModal'; m.className = 'modal';
      m.innerHTML = `<div class="modal-card tpd-card" role="dialog" aria-modal="true" aria-labelledby="tpdTitle">
        <h2 id="tpdTitle">Make today's posts</h2>
        <p class="muted small">One draft per framework, with shuffled clips, rotated text and a caption. They land on the home screen so you can tweak each one, then Approve.</p>
        <div class="tpd-howmany"><label for="tpdN">How many to make</label><div class="tpd-step"><button class="btn icon sm" id="tpdNm" type="button" aria-label="Fewer">−</button><input id="tpdN" type="number" min="1" max="30" inputmode="numeric"><button class="btn icon sm" id="tpdNp" type="button" aria-label="More">+</button></div><span class="muted small" id="tpdNHint"></span></div>
        <details class="tpd-lineup"><summary>Daily lineup <span class="muted small" id="tpdLineSum"></span></summary><div id="tpdList" class="tpd-list"></div></details>
        <div class="tplbl"><span>Product</span><select id="tpdProduct"></select></div>
        <details class="tpd-lineup" id="tpdBtnBox"><summary>Button names to shuffle <span class="muted small" id="tpdBtnSum"></span></summary>
          <div id="tpdBtnList" class="tpd-list tpd-btns"></div>
          <div class="tpd-btnfoot"><button class="linkish" type="button" id="tpdBtnAll">Select all</button><button class="linkish" type="button" id="tpdBtnNone">Clear</button><span class="spacer"></span><button class="linkish" type="button" id="tpdBtnRef">Refresh from Trakr</button></div>
        </details>
        <label class="tpd-check"><input type="checkbox" id="tpdStar"> Use my ★ starred clips first <span class="muted small">(when a section has some)</span></label>
        <div class="row-btns"><b id="tpdTotal"></b><span class="spacer"></span><button class="btn" id="tpdCancel">Close</button><button class="btn primary" id="tpdGo">Make them</button></div>
      </div>`;
      document.body.appendChild(m);
      $('#tpdCancel').onclick = () => m.classList.add('hidden');
      m.addEventListener('keydown', (e) => { if (e.key === 'Escape') m.classList.add('hidden'); });
      $('#tpdGo').onclick = async () => { m.classList.add('hidden'); const st = await getSettings(); st.tpDailyProduct = $('#tpdProduct').value || ''; st.tpDailySet = true; st.tpDailyN = Math.max(1, parseInt($('#tpdN').value, 10) || 1); await saveSettings(); paintDailyBtn(); makeDaily($('#tpdProduct').value, Math.max(1, parseInt($('#tpdN').value, 10) || 1)); };
      const setN = (n) => { $('#tpdN').value = Math.max(1, Math.min(30, n)); paintN(); };
      $('#tpdNm').onclick = () => setN((parseInt($('#tpdN').value, 10) || 1) - 1);
      $('#tpdNp').onclick = () => setN((parseInt($('#tpdN').value, 10) || 0) + 1);
      $('#tpdN').oninput = paintN;
      $('#tpdStar').onchange = async (e) => { const s = await getSettings(); s.tpStarFirst = e.target.checked; await saveSettings(); };
      $('#tpdBtnAll').onclick = async () => { const s = await getSettings(); s.tpDailyBtns = [...$('#tpdBtnList').querySelectorAll('.tpd-btxt')].map(x => x.textContent); await saveSettings(); paintBtns(); };
      $('#tpdBtnNone').onclick = async () => { const s = await getSettings(); s.tpDailyBtns = []; await saveSettings(); paintBtns(); };
      $('#tpdBtnRef').onclick = () => { if (typeof Trakr !== 'undefined') Trakr.refreshUI(() => { m.classList.remove('hidden'); paintBtns(); }); };
    }
    $('#tpdStar').checked = S().tpStarFirst !== false;
    $('#tpdN').value = S().tpDailyN || 1;
    const d = daily(), list = $('#tpdList'); list.innerHTML = '';
    const paintTotal = () => { const n = Object.values(daily()).reduce((a, b) => a + b, 0); $('#tpdLineSum').textContent = `· ${n} a day`; paintN(); };
    for (const fw of FRAMEWORKS.filter(f => f.id !== 'classic')) {
      const r = document.createElement('div'); r.className = 'tpd-row';
      r.innerHTML = `<span class="tpdot" style="background:${esc(fw.color)}"></span><span class="tpd-name">${esc(fwLabel(fw))}${fw.note ? `<small class="muted">${esc(fw.note)}</small>` : ''}</span><button class="btn icon sm" aria-label="One less">−</button><b class="tpd-n">${d[fw.id] || 0}</b><button class="btn icon sm" aria-label="One more">+</button>`;
      const [minus, plus] = r.querySelectorAll('button'), nEl = r.querySelector('.tpd-n');
      const bump = async (delta) => { const s = await getSettings(); s.fwDaily = { ...daily(), [fw.id]: Math.max(0, Math.min(5, (daily()[fw.id] || 0) + delta)) }; await saveSettings(); nEl.textContent = s.fwDaily[fw.id]; paintTotal(); };
      minus.onclick = () => bump(-1); plus.onclick = () => bump(1);
      list.append(r);
    }
    const ps = $('#tpdProduct'); ps.innerHTML = '<option value="">Any product</option>' + (S().products || []).map(p => `<option value="${esc(p.key)}">${esc(p.name)}</option>`).join('');
    ps.value = S().tpDailySet ? (S().tpDailyProduct || '') : ($('#tpProduct').value || '');
    if (!ps._pick) ps._pick = productPick(ps, 'Any product'); else ps._pick.refresh();
    paintBtns();
    paintTotal();
    m.classList.remove('hidden');
  }
  /* button names for the batch: your Trakr button copy, check the ones to rotate through */
  const dailyBtns = () => (S().tpDailyBtns || []).filter(Boolean);
  function paintBtns() {
    const box = $('#tpdBtnList'); if (!box) return;
    const items = (typeof Trakr !== 'undefined' && Trakr.data()) ? Trakr.items('button', '') : [];
    const texts = [...new Set(items.map(i => i.copyText.trim().slice(0, 30)).filter(Boolean))];
    const on = new Set(dailyBtns());
    for (const v of on) if (!texts.includes(v)) texts.push(v);   // keep picks even if Trakr no longer has them
    box.innerHTML = texts.length ? '' : `<p class="muted small">${typeof Trakr !== 'undefined' && Trakr.data() ? 'No button copy in Trakr yet.' : 'Connect Trakr to see your button copy.'}</p>`;
    for (const v of texts) {
      const it = items.find(i => i.copyText.trim().slice(0, 30) === v);
      const row = document.createElement('label'); row.className = 'tpd-btn';
      row.innerHTML = `<input type="checkbox"><span class="tpd-btxt"></span><small class="muted"></small>`;
      row.querySelector('input').checked = on.has(v);
      row.querySelector('.tpd-btxt').textContent = v;
      row.querySelector('small').textContent = it ? ((it.brandNames && it.brandNames.length ? it.brandNames : [it.brandName]).filter(x => x && x !== 'General').join(', ') + (it.favorite ? ' ★' : '')) : 'saved';
      row.querySelector('input').onchange = async (e) => {
        const s = await getSettings(); const cur = new Set(s.tpDailyBtns || []);
        e.target.checked ? cur.add(v) : cur.delete(v); s.tpDailyBtns = [...cur]; await saveSettings(); sumBtns();
      };
      box.append(row);
    }
    sumBtns();
  }
  function sumBtns() {
    const n = dailyBtns().length;
    $('#tpdBtnSum').textContent = n ? `· shuffling ${n}` : '· off (each post uses the product’s button name)';
  }
  /* the lineup in turn order: one of each framework, then seconds, so a small number still spreads across frameworks */
  function lineup() {
    const d = daily(), order = [], max = Math.max(0, ...Object.values(d));
    for (let r = 0; r < max; r++) for (const fw of FRAMEWORKS) if (fw.id !== 'classic' && (d[fw.id] || 0) > r) order.push(fw);
    return order;
  }
  function paintN() {
    const n = Math.max(1, parseInt($('#tpdN').value, 10) || 1), order = lineup();
    const pick = Array.from({ length: n }, (_, i) => order.length ? order[i % order.length] : null).filter(Boolean);
    const names = [...new Set(pick.map(fwLabel))];
    $('#tpdNHint').textContent = order.length ? (n === 1 ? `Makes: ${names[0]}` : `Makes: ${names.slice(0, 3).join(', ')}${names.length > 3 ? ` + ${names.length - 3} more` : ''}`) : 'Add frameworks to your daily lineup below';
    $('#tpdTotal').textContent = `${n} post${n === 1 ? '' : 's'}`;
    $('#tpdGo').disabled = !order.length;
    $('#tpdGo').textContent = n === 1 ? 'Make 1 post' : `Make ${n} posts`;
  }
  function paintDailyBtn() {
    const b = $('#tpDaily'); if (!b) return; const st = S();
    if (!st.tpDailySet) { b.title = 'Pick how many and which product, then make them'; return; }
    const n = Math.max(1, st.tpDailyN || 1), pr = (st.products || []).find(p => p.key === st.tpDailyProduct);
    b.title = `Makes ${n} post${n === 1 ? '' : 's'}${pr ? ` for ${pr.name}` : ''} right away. Use ▾ to change.`;
  }
  async function makeDaily(productKey, howMany) {
    if (!canExport()) { toast('Making videos works in the BestTake Mac app (or Chrome).'); return; }
    const order = lineup(); if (!order.length) return;
    const plan = Array.from({ length: howMany || order.length }, (_, i) => order[i % order.length]);
    { const s = await getSettings(); s.tpDailyN = howMany; await saveSettings(); paintDailyBtn(); }
    exportCancel = false;
    $('#bxLog').textContent = ''; $('#bxLog').classList.add('hidden');
    $('#bxCancel').classList.remove('hidden'); $('#bxClose').classList.add('hidden'); $('#bxDrafts').classList.add('hidden');
    const usedSnd = new Set();
    const btns = dailyBtns().sort(() => Math.random() - 0.5);
    const used = new Set(), celebs = [...FILLS.celeb.opts].sort(() => Math.random() - 0.5);
    let made = 0, ci = 0, lastId = null, firstId = null; const skipped = [];
    for (let i = 0; i < plan.length; i++) {
      const fw = plan[i];
      const pk = fw.slots.map(sl => { const pool = poolFor(sl, productKey, used); if (!pool.length) return []; const c = wpick(pool); used.add(c.id); return [c.id]; });
      if (!pk[0].length) { skipped.push(fwLabel(fw)); bxLog(`${fwLabel(fw)}: skipped, no clips for ${fw.slots[0].name}\n`); continue; }
      const vals = {}; for (const k of usedKeys(fw)) vals[k] = k === 'celeb' ? celebs[ci++ % celebs.length] : rand(FILLS[k].opts);
      const tx = fw.slots.map(sl => sl.lines.length ? fillIn(rand(sl.lines), vals) : '');
      const cap = fw.captions.length ? rand(fw.captions) : '';
      // the framework's winning sound the first time, then rotate so the batch doesn't all share one
      // the framework's winning sound if it wasn't used today, otherwise the sound you've gone longest without
      const fwSnd = pickSound(fw, usedSnd);
      if (fwSnd) { usedSnd.add(fwSnd); markSound(fwSnd); }
      try {
        lastId = await makeOne({ fw, picks: pk, texts: tx, style: curStyle(), productKey, caption: cap, sound: fwSnd ? soundNote(fwSnd) : null, linkName: btns.length ? btns[made % btns.length] : '' }, (f, label) => bx(`Making post ${i + 1} of ${plan.length}`, `${fwLabel(fw)} · ${label}`, (i + f) / plan.length));
        made++; if (!firstId) firstId = lastId;
      } catch (e) {
        if (String(e.message) === 'cancelled') break;
        bxLog(`${fwLabel(fw)}: ${e.message || e}\n`);
      }
    }
    // skip the summary: open the first post in the editor; "Approve & next" walks through the rest
    if (made && firstId && !bxMin) {
      bxRunning = false; $('#batchModal').classList.add('hidden');
      showView('th'); location.hash = '#' + firstId;
      toast((made === 1 ? 'Post ready: review it, then Approve' : `${made} posts ready. Approve & next takes you through them`) + (skipped.length ? ` (skipped: ${skipped.join(', ')})` : ''));
      return;
    }
    bxDone(`Made ${made} post${made === 1 ? '' : 's'}`, made ? 'They’re on the home screen, waiting for review. Open each one to tweak it, then Approve.' + (skipped.length ? ` Skipped: ${skipped.join(', ')}.` : '') : 'Nothing was made. Add clips to your sections first.');
    refreshProjects();
    if (made) { $('#bxHome').classList.remove('hidden'); $('#bxClose').classList.remove('primary'); $('#bxHome').classList.add('primary'); }
  }
  const slotOf = (id) => picks.findIndex(a => a.includes(id));

  function wire() {
    $('#tpFilter').onchange = (e) => { filter = e.target.value; render(); };
    $('#tpSearch').oninput = (e) => { query = e.target.value.trim().toLowerCase(); render(); };
    $('#tpNewSec').onclick = addSection;
    const ex = $('#tpExportNative'); if (ex) ex.onclick = exportForNative;
    $('#tpSelect').onclick = () => setSelMode(!selMode);
    $('#tpSections').addEventListener('pointerdown', marqueeStart);
    let rz = 0; window.addEventListener('resize', () => { clearTimeout(rz); rz = setTimeout(() => { if (!$('#tpView').classList.contains('hidden')) render(); }, 200); });
    $('#tpBulkDone').onclick = () => setSelMode(false);
    $('#tpBulkAll').onclick = () => { $$('.tpclip').forEach(el => chosen.add(el.dataset.id)); paintChosen(); };
    $('#tpBulkNone').onclick = () => { chosen.clear(); paintChosen(); };
    $('#tpBulkMove').onchange = (e) => { const v = e.target.value; e.target.value = ''; if (v) bulkMove(v); };
    $('#tpBulkProd').onchange = (e) => { const v = e.target.value; e.target.value = ''; if (v) bulkProduct(v); };
    $('#tpBulkDel').onclick = bulkDelete;
    $('#tpBulkStar').onclick = bulkStar;
    document.addEventListener('keydown', (e) => { if (e.key === 'Escape' && selMode && !$('#tpView').classList.contains('hidden')) setSelMode(false); });
    $('#tpShuffleAll').onclick = () => { F().slots.forEach((_, k) => shuffleSlot(k, true)); renderBuilder(); markPicked(); };
    $('#tpMake').onclick = make;
    $('#tpTrakr').onclick = () => Trakr.refreshUI();
    $('#tpFw').onchange = (e) => setFramework(e.target.value);
    $('#tpLibMode').onchange = (e) => setLibMode(e.target.value);
    // one click: after the first time, it makes them right away with your last count + product; ▾ changes them
    $('#tpDaily').onclick = () => {
      const st = S();
      if (!st.tpDailySet || !lineup().length) { openDaily(); return; }
      makeDaily(st.tpDailyProduct || '', Math.max(1, st.tpDailyN || 1));
    };
    $('#tpDailyOpts').onclick = openDaily;
    paintDailyBtn();
    $('#tpSound').onchange = (e) => { if (e.target.value === '__add') { $('#tpSndAdd').classList.remove('hidden'); $('#tpSndName').focus(); e.target.value = soundId; return; } soundId = e.target.value; paintSound(); };
    $('#tpSndNext').onclick = () => { const l = soundLib(); const i = l.findIndex(s => s.id === soundId); soundId = l.length ? l[(i + 1) % l.length].id : ''; paintSound(); };
    $('#tpSndCancel').onclick = () => $('#tpSndAdd').classList.add('hidden');
    $('#tpSndSave').onclick = async () => { const n = $('#tpSndName').value.trim(); if (!n) { $('#tpSndName').focus(); return; } await addSound(n, $('#tpSndUrl').value.trim()); $('#tpSndName').value = ''; $('#tpSndUrl').value = ''; $('#tpSndAdd').classList.add('hidden'); toast('Sound saved to your go-to sounds'); };
    $('#tpCaption').oninput = (e) => { caption = e.target.value; };
    $('#tpCapNext').onclick = () => { const c = F().captions; caption = c[(c.indexOf(caption) + 1) % c.length] || ''; renderBuilder(); };
    getSettings().then((s) => { if (s.tpFramework && FRAMEWORKS.some(f => f.id === s.tpFramework)) { fwId = s.tpFramework; resetPost(); } if (s.tpLibMode === 'shot') libMode = 'shot'; });
  }
  /* ---------- previews: hover plays silently in the thumbnail; ▶ opens a big player with sound ---------- */
  const urls = new Map();
  async function clipUrl(id) {
    if (urls.has(id)) return urls.get(id);
    const f = await Store.getFile('tp:' + id); if (!f) return null;
    const u = URL.createObjectURL(f); urls.set(id, u); return u;
  }
  let hoverTok = 0;
  async function hoverPlay(th, id) {
    const tok = ++hoverTok;
    await new Promise(r => setTimeout(r, 180));   // don't start on a quick mouse pass
    if (tok !== hoverTok || !th.matches(':hover')) return;
    const u = await clipUrl(id); if (!u || tok !== hoverTok) return;
    let v = th.querySelector('video');
    if (!v) { v = document.createElement('video'); v.muted = true; v.loop = true; v.playsInline = true; v.className = 'tphv'; th.prepend(v); }
    v.src = u; v.play().catch(() => {});
    const bar = th.querySelector('.tpprog') || th.appendChild(Object.assign(document.createElement('i'), { className: 'tpprog' }));
    v.ontimeupdate = () => { bar.style.width = (v.currentTime / (v.duration || 1) * 100) + '%'; };
  }
  function hoverStop(th) { hoverTok++; const v = th.querySelector('video'); if (v) { v.pause(); v.remove(); } const b = th.querySelector('.tpprog'); if (b) b.remove(); }

  let pvList = [], pvIdx = 0, hoverId = null;
  // Space while pointing at a clip opens the big preview (like Quick Look on a Mac)
  document.addEventListener('keydown', (e) => {
    if (e.key !== ' ' || !hoverId || $('#tpView').classList.contains('hidden')) return;
    if (e.target.closest && e.target.closest('input, textarea, select, [contenteditable=true]')) return;
    const m = $('#tpPreview'); if (m && !m.classList.contains('hidden')) return;
    e.preventDefault(); openPreview(hoverId);
  });
  const tfmt = (t) => { t = Math.max(0, t || 0); const m = Math.floor(t / 60), s = t - m * 60; return `${m}:${s < 10 ? '0' : ''}${s.toFixed(1)}`; };
  async function openPreview(id) {
    // flip through the clips you can see, in order
    pvList = $$('.tpclip').map(el => el.dataset.id); pvIdx = Math.max(0, pvList.indexOf(id));
    let m = $('#tpPreview');
    if (!m) {
      m = document.createElement('div'); m.id = 'tpPreview'; m.className = 'modal';
      m.innerHTML = `<div class="modal-card tppv-card" role="dialog" aria-modal="true" aria-labelledby="tppvName">
        <div class="tppv-head"><b id="tppvName"></b><span class="muted small" id="tppvMeta"></span><span class="spacer"></span><button class="btn icon sm" id="tppvClose" aria-label="Close preview">×</button></div>
        <div class="tppv-stage"><button class="tppv-nav" id="tppvPrev" aria-label="Previous clip" title="Previous clip (↑)">‹</button><div class="tppv-vwrap"><video id="tppvVid" playsinline loop></video><div class="tppv-big" id="tppvBig" aria-hidden="true">▶</div></div><button class="tppv-nav" id="tppvNext" aria-label="Next clip" title="Next clip (↓)">›</button></div>
        <div class="tppv-ctrl">
          <div class="tppv-seekrow"><span class="tppv-t" id="tppvCur">0:00.0</span><input type="range" id="tppvSeek" class="tppv-seek" min="0" max="1000" step="1" value="0" aria-label="Scrub through the clip"><span class="tppv-t" id="tppvDur">0:00.0</span></div>
          <div class="tppv-btnrow">
            <button class="tppv-b" id="tppvBack" title="Back 1 second (←)" aria-label="Back 1 second">−1s</button>
            <button class="tppv-b" id="tppvFrB" title="Back 1 frame (,)" aria-label="Back 1 frame">‹ frame</button>
            <button class="tppv-b tppv-play" id="tppvPlay" title="Play / pause (Space)" aria-label="Play or pause">❚❚</button>
            <button class="tppv-b" id="tppvFrF" title="Forward 1 frame (.)" aria-label="Forward 1 frame">frame ›</button>
            <button class="tppv-b" id="tppvFwd" title="Forward 1 second (→)" aria-label="Forward 1 second">+1s</button>
            <span class="spacer"></span>
            <div class="tppv-speed" role="group" aria-label="Speed">${[0.25, 0.5, 1, 2].map(r => `<button class="tppv-b sm${r === 1 ? ' on' : ''}" data-rate="${r}">${r}×</button>`).join('')}</div>
            <button class="tppv-b" id="tppvMute" title="Sound on / off (M)" aria-label="Sound on or off">🔊</button>
          </div>
        </div>
        <div class="row-btns"><span class="muted small">Space play · ← → 1 sec · , . 1 frame · ↑ ↓ other clips · Enter add</span><span class="spacer"></span><button class="btn" id="tppvAdd">Add to post</button></div>
      </div>`;
      document.body.appendChild(m);
      const v = $('#tppvVid'), seek = $('#tppvSeek');
      const close = () => { m.classList.add('hidden'); v.pause(); };
      const syncPlay = () => { $('#tppvPlay').textContent = v.paused ? '▶' : '❚❚'; $('#tppvBig').classList.toggle('show', v.paused); };
      const nudge = (dt) => { v.pause(); v.currentTime = Math.max(0, Math.min((v.duration || 0) - 0.01, v.currentTime + dt)); };
      const toggle = () => { v.paused ? v.play().catch(() => {}) : v.pause(); };
      let scrubbing = false, wasPlaying = false;
      v.addEventListener('timeupdate', () => { if (!scrubbing) seek.value = Math.round(v.currentTime / (v.duration || 1) * 1000); $('#tppvCur').textContent = tfmt(v.currentTime); seek.style.setProperty('--p', (seek.value / 10) + '%'); });
      v.addEventListener('loadedmetadata', () => { $('#tppvDur').textContent = tfmt(v.duration); });
      v.addEventListener('play', syncPlay); v.addEventListener('pause', syncPlay);
      v.onclick = toggle; $('#tppvBig').onclick = toggle;
      seek.addEventListener('pointerdown', () => { scrubbing = true; wasPlaying = !v.paused; v.pause(); });
      seek.addEventListener('input', () => { v.currentTime = seek.value / 1000 * (v.duration || 0); $('#tppvCur').textContent = tfmt(v.currentTime); seek.style.setProperty('--p', (seek.value / 10) + '%'); });
      seek.addEventListener('change', () => { scrubbing = false; if (wasPlaying) v.play().catch(() => {}); });
      $('#tppvPlay').onclick = toggle;
      $('#tppvBack').onclick = () => nudge(-1); $('#tppvFwd').onclick = () => nudge(1);
      $('#tppvFrB').onclick = () => nudge(-1 / 30); $('#tppvFrF').onclick = () => nudge(1 / 30);
      m.querySelectorAll('[data-rate]').forEach(b => b.onclick = () => { v.playbackRate = +b.dataset.rate; m.querySelectorAll('[data-rate]').forEach(x => x.classList.toggle('on', x === b)); });
      $('#tppvMute').onclick = () => { v.muted = !v.muted; $('#tppvMute').textContent = v.muted ? '🔇' : '🔊'; };
      $('#tppvClose').onclick = close;
      m.addEventListener('pointerdown', (e) => { if (e.target === m) close(); });
      $('#tppvPrev').onclick = () => show(pvIdx - 1);
      $('#tppvNext').onclick = () => show(pvIdx + 1);
      $('#tppvAdd').onclick = () => { const cid = pvList[pvIdx]; addPick(cid); show(pvIdx); };
      m.addEventListener('keydown', (e) => {
        const onBtn = e.target.tagName === 'BUTTON' || e.target === seek;
        if (e.key === 'Escape') close();
        else if (e.key === 'ArrowRight' && e.target !== seek) { e.preventDefault(); nudge(e.shiftKey ? 5 : 1); }
        else if (e.key === 'ArrowLeft' && e.target !== seek) { e.preventDefault(); nudge(e.shiftKey ? -5 : -1); }
        else if (e.key === 'ArrowDown') { e.preventDefault(); show(pvIdx + 1); }
        else if (e.key === 'ArrowUp') { e.preventDefault(); show(pvIdx - 1); }
        else if (e.key === '.') { e.preventDefault(); nudge(1 / 30); }
        else if (e.key === ',') { e.preventDefault(); nudge(-1 / 30); }
        else if (e.key === 'm' || e.key === 'M') { e.preventDefault(); $('#tppvMute').click(); }
        else if (e.key === ' ' && !onBtn) { e.preventDefault(); toggle(); }
        else if (e.key === 'Enter' && !onBtn) { e.preventDefault(); $('#tppvAdd').click(); }
      });
    }
    m.classList.remove('hidden');
    await show(pvIdx);
    m.querySelector('.tppv-card').tabIndex = -1; m.querySelector('.tppv-card').focus();
  }
  async function show(i) {
    if (!pvList.length) return;
    pvIdx = (i + pvList.length) % pvList.length;
    const c = clipById(pvList[pvIdx]); if (!c) return;
    $('#tppvName').textContent = c.name;
    const prodN = c.product ? prodName(c.product) : '';
    $('#tppvMeta').textContent = `${sectionName(secOf(c))} · ${fmt(c.dur)}${prodN ? ' · ' + prodN : ''} · ${pvIdx + 1} of ${pvList.length}`;
    const k = slotFor(c, c.id);
    const picked = picks.flat().includes(c.id);
    const add = $('#tppvAdd');
    add.disabled = k < 0 || picked;
    add.textContent = picked ? 'In your post ✓' : k < 0 ? 'Not in this framework' : `Add to ${F().slots[k].name}`;
    add.classList.toggle('primary', !add.disabled);
    const v = $('#tppvVid'); v.src = await clipUrl(c.id); v.currentTime = 0; $('#tppvSeek').value = 0; $('#tppvSeek').style.setProperty('--p', '0%'); v.play().catch(() => {});
  }
  return { render, wire };
})();

/* home tabs: Talking heads | Text posts */
function showView(v) {
  $('#thView').classList.toggle('hidden', v !== 'th');
  $('#tpView').classList.toggle('hidden', v !== 'tp');
  $$('.hometabs button').forEach(b => b.classList.toggle('on', b.dataset.view === v));
  if (v === 'tp') getSettings().then(() => TP.render());
}
$$('.hometabs button').forEach(b => b.onclick = () => showView(b.dataset.view));
// "Go to home screen" in the Made-posts box: close it and jump to the review list
$('#bxHome').onclick = () => {
  $('#bxHome').classList.add('hidden'); $('#bxClose').classList.add('primary');
  $('#bxClose').click(); showView('th');
  const pl = $('#pipeline'); if (pl) pl.scrollIntoView({ behavior: 'smooth', block: 'start' }); else window.scrollTo({ top: 0, behavior: 'smooth' });
};
$('#bxClose').addEventListener('click', () => { $('#bxHome').classList.add('hidden'); $('#bxClose').classList.add('primary'); });
TP.wire();
