/* =========================================================
   FIRSTTAKE INBOX (Mac app only)
   Watches iCloud Drive › BestTake Inbox every 30 seconds. New takes saved there
   from the FirstTake phone app are imported into the batch queue on their own,
   then moved into BestTake Inbox › Imported so they're never brought in twice.
   ========================================================= */
(() => {
  const DIR = '~/Library/Mobile Documents/com~apple~CloudDocs/BestTake Inbox';
  const EVERY = 30000;
  const bar = $('#inboxBar'), txt = $('#inboxTxt'), btn = $('#inboxBtn');
  if (!bar) return;
  let desk = null, dir = '', timer = null, running = false, today = 0;
  const tries = new Map(), asked = new Set();
  const q = (p) => "'" + String(p).replace(/'/g, "'\\''") + "'";
  let lastErr = '';
  let seen;
  try { seen = new Set(JSON.parse(localStorage.getItem('bt-inbox-seen') || '[]')); } catch (e) { seen = new Set(); }
  const saveSeen = () => { try { localStorage.setItem('bt-inbox-seen', JSON.stringify([...seen].slice(-500))); } catch (e) {} };
  const isVid = (n) => /\.(mp4|mov|m4v)$/i.test(n) && !n.startsWith('.');
  const clock = () => new Date().toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' });
  const say = (t) => { txt.textContent = t; };

  async function readBig(path, name) {
    const type = /\.mov$/i.test(name) ? 'video/quicktime' : 'video/mp4';
    const tmp = `${await desk.os.tmpdir()}/besttake-inbox-${Date.now()}`;
    let step = 'make temp folder';
    try {
      await desk.fs.mkdir(tmp, { recursive: true });
      step = 'copy from iCloud';
      await desk.fs.copyFile(path, `${tmp}/v`);
      step = 'split';
      const r = await desk.childProcess.exec(`/usr/bin/split -b 16m ${q(tmp + '/v')} ${q(tmp + '/part.')}`, { timeout: 300000 }).catch(e => ({ code: 1, stderr: e.message }));
      if (r.code === 0) {
        step = 'read parts';
        const parts = (await desk.fs.readdir(tmp)).map(x => x.name).filter(n => n.startsWith('part.')).sort();
        const bufs = [];
        for (const p of parts) bufs.push(await desk.fs.readFile(`${tmp}/${p}`));
        if (bufs.length) return new File(bufs, name, { type });
      }
      step = 'read whole file';
      return new File([await desk.fs.readFile(`${tmp}/v`)], name, { type });
    } catch (err) {
      throw new Error(`${step}: ${String(err.message || err).split('\n')[0].slice(0, 120)}`);
    } finally {
      desk.fs.rm(tmp, { recursive: true, force: true }).catch(() => {});
    }
  }

  async function check() {
    if (running || !desk) return;
    running = true; lastErr = '';
    try {
      await desk.fs.mkdir(dir, { recursive: true }).catch(() => {});
      const entries = await desk.fs.readdir(dir);
      const got = []; let downloading = 0;
      for (const e of entries) {
        if (!e.isFile) continue;
        const ph = e.name.match(/^\.(.+)\.icloud$/);
        if (ph && isVid(ph[1])) {            // still in iCloud only: ask the Mac to download it
          downloading++;
          if (!asked.has(ph[1])) { asked.add(ph[1]); try { desk.childProcess.spawn('brctl', ['download', `${dir}/${ph[1]}`]).on('error', () => {}); } catch (err) {} }
          continue;
        }
        if (!isVid(e.name) || (tries.get(e.name) || 0) >= 4) continue;
        const path = `${dir}/${e.name}`;
        const st = await desk.fs.stat(path).catch(() => null);
        if (!st || !st.size) continue;
        const key = `${e.name}|${st.size}`;
        if (seen.has(key)) continue;
        if (Date.now() - st.mtimeMs < 15000) { downloading++; continue; }   // still being written
        try {
          got.push(await readBig(path, e.name));
          seen.add(key); tries.delete(e.name);
          await desk.fs.mkdir(`${dir}/Imported`, { recursive: true }).catch(() => {});
          await desk.fs.rename(path, `${dir}/Imported/${e.name}`).catch(() => {});
        } catch (err) {
          const n = (tries.get(e.name) || 0) + 1; tries.set(e.name, n);
          lastErr = `${e.name}: ${String(err.message || err).slice(0, 140)}`;
          console.error('inbox import failed', e.name, err);
          if (n >= 4) toast(`Couldn't auto-import ${e.name}. Drag it in instead.`);
        }
      }
      saveSeen();
      if (got.length) {
        await importFiles(got, { quiet: true });
        today += got.length;
        const msg = `${got.length} new take${got.length > 1 ? 's' : ''} from FirstTake added to your queue`;
        toast(msg);
        if ((await desk.permissions.state('notifications').catch(() => '')) === 'granted') desk.notification.show({ body: msg }).catch(() => {});
      }
      say(`Watching iCloud Drive › BestTake Inbox · checked ${clock()}` +
        (downloading ? ` · ${downloading} still syncing` : '') + (today ? ` · ${today} imported this session` : '') +
        (lastErr ? ` · last problem: ${lastErr}` : ''));
    } catch (err) {
      say(`Can't read iCloud Drive › BestTake Inbox (${String(err.message).split(':')[0]}). Is iCloud Drive on for this Mac?`);
    }
    running = false;
  }

  async function start() {
    dir = await homePath(desk, DIR);
    bar.classList.remove('off');
    btn.textContent = 'Check now';
    btn.onclick = () => { tries.clear(); check(); };
    clearInterval(timer);
    timer = setInterval(check, EVERY);
    window.addEventListener('focus', () => check());
    check();
  }

  (async () => {
    const d = await capability('desktop');
    if (!d || !d.fs) return;                 // only in the Mac app
    bar.classList.remove('hidden');
    const st = await d.permissions.state('full-access').catch(() => 'unavailable');
    if (st === 'granted') { desk = d; start(); return; }
    bar.classList.add('off');
    say('Turn on file access so BestTake can pick up takes from FirstTake on its own.');
    btn.textContent = 'Turn on';
    btn.onclick = async () => { const ok = await desktopFull(); if (ok) { desk = ok; start(); } };
  })();
})();
