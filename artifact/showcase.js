/* =========================================================
   TIKTOK SHOWCASE SYNC (through your BMC Coach connection)
   Pulls every product in your TikTok Shop showcase, with its product ID, into your
   product list, so it's in the Product picker in Post details. Press it again any time
   you add products. Products you added or edited yourself keep your names and buttons.
   ========================================================= */
const Showcase = (() => {
  const SERVER = 'BMC Coach', TOOL = 'my_showcase';
  const norm = (t) => String(t || '').toLowerCase().replace(/[^a-z0-9]/g, '');
  const SKIP = /(official|exclusive|new|pick|buy|gift|free|live|bundle|sale|\d)/i;
  function brandOf(title, known) {
    let t = String(title || '').trim(), b = '';
    // leading [tags]: use the first one that is a brand name, skip promo tags like [NEW] or [Buy 3 Get 4]
    for (let i = 0; i < 3; i++) {
      const m = t.match(/^\s*[\[【]([^\]】]+)[\]】]\s*/); if (!m) break;
      const inner = m[1].replace(/\b(official|store|shop)\b/ig, '').trim();
      t = t.slice(m[0].length);
      if (!b && inner && !SKIP.test(m[1].replace(/\bofficial\b/ig, ''))) b = inner;
    }
    if (!b) {
      const head = norm(t.slice(0, 40));
      const k = known.find(x => x && head.startsWith(norm(x)));
      if (k) return k;
      const bar = t.split(/\s[|–—]\s/)[0];
      b = bar.split(/\s+/).length <= 3 && bar.length < 28 ? bar : t.split(/\s+/)[0];
    }
    const k = known.find(x => x && norm(x) === norm(b));
    return (k || b).replace(/[\/\\:]/g, '-').trim();
  }
  function shortName(title) {
    let t = String(title || '').replace(/^(\s*[\[【][^\]】]*[\]】]\s*)+/, '');
    const parts = t.split(/\s[|–—-]\s|,\s|\s\(/).map(x => x.trim()).filter(Boolean);
    t = parts[0] || t;
    const p2 = (parts[1] || '').replace(/\s+(from|for|with)\s+the\b.*$/i, '').trim();
    if (p2 && t.length < 26 && !/^(from|for|with|by)\b/i.test(p2)) t += ' · ' + p2;
    return t.length > 64 ? t.slice(0, 62).replace(/\s+\S*$/, '') + '…' : t;
  }
  function parse(res) {
    let pl = res && (res.payload !== undefined ? res.payload : res);
    if (pl && Array.isArray(pl.content)) { const tx = pl.content.find(c => c.type === 'text'); pl = tx ? tx.text : pl; }
    if (typeof pl === 'string') { try { pl = JSON.parse(pl); } catch (e) { pl = null; } }
    if (pl && pl.structuredContent) pl = pl.structuredContent;
    return pl;
  }
  async function sync(btn) {
    const mcp = await claude.use('mcp').catch(() => null);
    if (!mcp) { toast("Showcase sync needs your BMC Coach connection, which isn't available here. Open BestTake from Claude while signed in."); return; }
    const label = btn && btn.textContent; if (btn) { btn.disabled = true; btn.textContent = 'Syncing…'; }
    try {
      const all = []; let token = null, total = null;
      for (let page = 0; page < 40; page++) {
        // pages of 20: BMC steps its page token in 20s, so bigger pages skip products
        const res = await mcp.callTool(SERVER, TOOL, token ? { limit: 20, page_token: token } : { limit: 20 });
        const pl = parse(res);
        if (!pl) throw new Error('BMC sent something BestTake could not read');
        if (pl.error) throw new Error(pl.error.split('\n')[0]);
        total = pl.total_in_showcase ?? total;
        all.push(...(pl.products || []));
        if (btn) btn.textContent = `Syncing… ${all.length}${total ? ' of ' + total : ''}`;
        token = pl.next_page_token; if (!token || !(pl.products || []).length) break;
      }
      const s = await getSettings();
      const known = [...new Set(s.products.map(p => p.brand).filter(Boolean))];
      const byId = new Map(s.products.filter(p => p.id).map(p => [String(p.id), p]));
      const seen = new Set(); let added = 0, updated = 0;
      for (const it of all) {
        const id = String(it.product_id || '').replace(/\D/g, ''); if (!id || seen.has(id)) continue; seen.add(id);
        const img = [it.image_url, it.main_image, it.image, it.thumbnail_url, it.cover].find(u => typeof u === 'string' && /^https:\/\//.test(u)) || null;
        const shopName = [it.shop_name, it.seller_name, it.shop, it.store_name].find(x => typeof x === 'string' && x.trim()) || '';
        const sc = { title: it.title, price: it.sale_price ?? it.original_price ?? null, bps: it.commission_rate_bps ?? null, inStock: it.in_stock !== false, img, shop: shopName.trim(), at: Date.now() };
        const ex = byId.get(id);
        if (ex) { ex.showcase = sc; if (sc.shop && !ex.shop) ex.shop = sc.shop; if (ex.source === 'showcase' && !ex.edited) ex.name = shortName(it.title); updated++; continue; }
        const brand = brandOf(it.title, known); if (brand && !known.includes(brand)) known.push(brand);
        s.products.push({ key: 'sc' + id, name: shortName(it.title), brand: brand || 'Other', id, shop: sc.shop, linkName: '', tags: '', source: 'showcase', showcase: sc });
        added++;
      }
      // products no longer in your showcase stay in your list, just marked
      for (const p of s.products) if (p.source === 'showcase' && p.id && !seen.has(String(p.id))) p.showcase = { ...(p.showcase || {}), gone: true };
      s.showcaseSyncedAt = Date.now();
      await saveSettings();
      toast(`Showcase synced: ${seen.size} products${added ? `, ${added} new` : ''}`);
      if (!$('#productsModal').classList.contains('hidden')) renderProducts();
      if (typeof P !== 'undefined' && P && !$('#editor').classList.contains('hidden')) renderEditorDetails();
      refreshProjects();
    } catch (e) {
      console.error(e);
      const m = String((e && (e.message || e.code)) || e);
      toast(/not_granted|denied|consent/i.test(m) ? 'BestTake needs your OK to use BMC Coach. Press Sync showcase again and allow it.' : /not_connected|server/i.test(m) ? 'Connect BMC Coach in Claude first, then sync again.' : "Couldn't sync the showcase: " + m, 7000);
    } finally { if (btn) { btn.disabled = false; btn.textContent = label; } }
  }
  // button in Products & settings
  const row = $('#prFind') && $('#prFind').parentNode;
  if (row) {
    const b = document.createElement('button'); b.className = 'btn sm primary'; b.id = 'scSync'; b.type = 'button'; b.textContent = 'Sync TikTok showcase';
    b.title = 'Pull every product in your TikTok Shop showcase (with IDs) through BMC Coach';
    b.onclick = () => sync(b); row.insertBefore(b, $('#prCount'));
    $('#prFind').oninput = () => renderProducts();
  }
  // product links: pull the product ID out of any TikTok Shop link; short /t/ links get opened (Mac app) to find it
  const idFrom = (u) => { const m = String(u).match(/\/(?:pdp|product|view\/product)\/(?:[^\/?#]*\/)?(\d{15,22})/) || String(u).match(/[?&](?:product_id|id)=(\d{15,22})/) || String(u).match(/^\s*(\d{15,22})\s*$/); return m ? m[1] : null; };
  const nameFrom = (u) => { const m = String(u).match(/\/pdp\/([a-z0-9-]{6,})\/\d{15,}/i); if (!m) return ''; const w = m[1].split('-').map(x => x.length <= 2 && !/^\d/.test(x) ? x : x[0].toUpperCase() + x.slice(1)); return w.join(' ').replace(/\bBy Dr G\b/i, 'by Dr.G'); };
  const isLink = (t) => /^\s*https?:\/\/\S*tiktok\.com\//i.test(t) || /^\s*\d{15,22}\s*$/.test(t);
  async function resolve(u) {
    u = String(u).trim();
    let id = idFrom(u), name = nameFrom(u), final = u;
    if (!id && /tiktok\.com\/t\//i.test(u)) {
      try {
        const desk = await capability('desktop');
        if (desk && desk.childProcess) {
          const r = await desk.childProcess.exec(`/usr/bin/curl -sL -o /dev/null -m 15 -A 'Mozilla/5.0 (Macintosh)' -w '%{url_effective}' ${JSON.stringify(u)}`, { timeout: 20000 });
          final = String(r.stdout || '').trim(); id = idFrom(final); name = nameFrom(final) || name;
        }
      } catch (e) { console.warn(e); }
      if (!id) throw new Error('Short links only open in the BestTake Mac app. Open the link on your computer and paste the long one (it has the product number in it).');
    }
    if (!id) throw new Error('No product number in that link');
    // share links carry the full title (and a picture) in og_info
    let title = '', img = null;
    try { const og = JSON.parse(new URL(final).searchParams.get('og_info') || 'null'); if (og) { title = String(og.title || ''); if (/^https:\/\//.test(og.image || '')) img = og.image; } } catch (e) {}
    return { id, name: title ? shortName(title) : name, title, img, url: final };
  }
  async function addFromLink(u) {
    const { id, name, title, img } = await resolve(u);
    const s = await getSettings();
    let pr = s.products.find(p => String(p.id) === id);
    if (pr) return { pr, added: false };
    const known = [...new Set(s.products.map(p => p.brand).filter(Boolean))];
    const nm = name || 'Product ' + id.slice(-6);
    pr = { key: 'ln' + id, name: nm.length > 64 ? nm.slice(0, 62).replace(/\s+\S*$/, '') + '…' : nm, brand: title ? brandOf(title, known) : name ? brandOf(name.replace(/^.*\bby\s+/i, ''), known) : 'Other', id, shop: '', linkName: '', tags: '', source: 'link', showcase: title ? { title, img, at: Date.now() } : undefined };
    if (!title && /\bby\s+dr\.?\s?g\b/i.test(name)) pr.brand = known.find(b => /^dr\.?\s?g$/i.test(b)) || 'Dr.G';
    s.products.push(pr); await saveSettings();
    return { pr, added: true };
  }
  return { sync, brandOf, shortName, isLink, resolve, addFromLink };
})();
