# BestTake feature log + parity checklist

**How to use:** whenever a feature is added to the artifact, add a dated line to the log and a row to the checklist. Native work ticks the boxes.
⬜ = not built yet · ✅ = done · — = not needed (web only)

## Feature log (newest first)
- 2026-12-24: Export/upload dialog: big % next to the progress bar; bar and % turn green ("✓ 100%") when finished (also in the minimized bar). Web + native. ✅ Mac / ✅ iPhone
- 2026-12-19: iPhone recorder: VIDEO · PHOTO switch; Photo takes a still of exactly what you see (Retouch included) and saves it to Photos. Native iPhone only.
- 2026-12-19: iPhone recorder: Ring light (glowing band around the screen, full screen brightness) with Brightness and Tone (warm ↔ cool) sliders + Warm/Natural/Cool presets. Native iPhone only.
- 2026-12-18: iPhone Liquid Glass themes + Settings › Appearance (System / Light / Dark). Dark = glass over a pink/blue/purple glow (mockup B), Light = frosted glass over a pastel wash (mockup C). Camera stays dark. Native iPhone only; Mac stays dark.
- 2026-12-17: iPhone nav bar is now the real iOS 26 Liquid Glass tab bar (system TabView), selected tab in app pink. Native only.
- 2026-12-17: Edit text right on the video: click a selected text (or double-click any text) to type in place. Enter = done, Shift+Enter = new line, Esc = cancel. Web + native. ✅ Mac / ✅ iPhone (code)
- 2026-12-17: With a text/picture/sticker selected, drag anywhere on the video to move it (a plain click still deselects + plays). Web + native. ✅ Mac / ✅ iPhone (code)
- 2026-12-17: Fix: H (go to start), play-from-the-top and the cover frame use the first clip ON THE TIMELINE, so an added/moved clip at the front counts. Native already uses timeline 0:00.
- 2026-12-17: Double-click a text/sticker/picture end snaps to the clip it sits on *on the timeline* (works after moving clips). Native: added the same double-click snap (Mac + iPhone).
- 2026-12-15 · Set product for many videos now uses the same searchable product picker as Post details (search by name/brand/product ID, paste a TikTok Shop link, recent & most used first, No product). Web: picker extracted into productPicker() and shared. Native: ProductPicker reused. ✅ Mac / ✅ iPhone (code)
- 2026-12-15 · Home / All videos: drag a box over videos (or ⌘-click / Select) and Set product for all of them at once; also delete. Web + native. ✅ Mac / ✅ iPhone (code; iPhone build pending)
- 2026-12-15 · Artifact fix: the desktop (FFmpeg) export also places text/stickers by timeline position after clips are moved (the earlier fix only covered the browser export).
- 2026-12-15 · Native fix: Q / W only trim the clip under the playhead (split + cut its left / right part), like the web app; before they cut every clip to that side.
- 2026-12-15 · Artifact fix: after moving clips, text/stickers show (and export) where the timeline shows them; ↑/↓ step through the timeline's order. Native already works this way (overlays are in timeline time).
- 2026-12-15 · Duplicate selected (⌘D + toolbar button): text, stickers, pictures and sounds copy right after the original; a text-post clip is stitched in twice with its edits (web). Native: also clips in any video (copy inserted after, later overlays shift). ✅ Mac / ✅ iPhone (code; iPhone build pending)
- 2026-12-15 · Artifact: fast hover tooltips (0.2 s instead of the browser's 1–2 s). Mac app: tooltip delay 0.25 s. ✅ Mac / — iPhone (no hover)
- 2026-12-15 · Artifact: Save to my clips. Select clips on the timeline (or the whole video), and it renders them with your edits (speed, quick actions, flip, cuts, mute) and no text into one new library clip; optional keep stickers/pictures and added sounds. Toolbar bookmark button, ⇧S. ✅ Mac / ✅ iPhone (code; iPhone build pending). Native saves without stickers/sounds.
- 2026-12-15 · Cut engine keeps natural pauses: under 0.25 s always, and up to 0.6 s after a comma (lists no longer get choppy 0.1 s cuts). Web + native. Native editor: labeled Re-cut button in the top bar (asks first; Undo brings clips back).
- 2026-12-14 · Native Text posts library now matches the artifact: click a clip to add it to Build a post, + arms a step, hover plays clips silently, ▶ / Space opens the big preview (scrub, frame step, speeds, Add to step), star on each clip, × remove, product + Move to under each clip, Show all N (2 rows), rename/delete sections, Select mode with drag-a-box, Shift ranges and the floating bulk bar.
- 2026-12-13: Artifact sync check: live artifact still at version 1797201143-aa28; all 26 files identical to `artifact/`, no new or changed features. Restored `artifact/.version` after the forced-resync test.
- 2026-12-13: Native sync: phase 4. Uploader runs from the Mac app after Export all approved (Terminal, Test mode, drafted/failed chips, Run uploader), FirstTake inbox watcher on Mac, iPhone editor matched to mobile.js (control row, tool row, slide-up sheet), simulator build fixed (Cinematic only on device).
- 2026-12-13: Native sync: phase 3. The editor matches the artifact: video lane at the bottom; artifact checkboxes, selects, sliders and pills; TikTok view rebuilt from ttview.js; every panel restyled. Also added: Trakr (Refresh, pickers, Copy vault), animated stickers, 5 text styles (one renderer for preview + export), learning from edits, Make today's posts (lineup, button names, ★ first), shot types, multi-clip slots + Pick copy + Next sound, products CSV sheets, brand hashtags, video quality, Quality inspector, export note for the uploader, Export all approved, artifact-style dialogs + progress box, full keyboard shortcuts. iPhone recordings bar removed on Mac too. Not yet: showcase sync (needs BMC Coach / TikTok Shop API), running the uploader from the app, sticker export check.
- 2026-12-13: Native sync: phase 2 — AI cut engine (ported engine.js) + Apple on-device speech, transcript, captions, sounds (starter pack rendered from sounds.js recipes), quick actions, pictures, add/replace clip, trim, rotation, Trakr copy, Content folder export, demo editor. Not yet: shot types view + text styles in Text posts, Make today's options, quality inspector, hover preview, Claude-picked takes, product sheet import/download, showcase sync, learning from tweaks.
- 2026-12-13: Native sync: phase 1 built and tested (iPhone + Mac). Not yet: AI cut + speech, captions, transcript, sounds library, Trakr copy, images/stickers, add/replace clip, trim handles.
- 2026-12-13: Baseline. Repo created from artifact version 1797201143-aa28. Everything below existed as of this date.

## Parity checklist

| Feature | Artifact file | Mac | iPhone |
|---|---|---|---|
| AI cut: best take (keeps last attempt of a restarted line) | engine.js | ✅ | ✅ |
| AI cut: dead air removal | engine.js | ✅ | ✅ |
| AI cut: um/uh filler removal | engine.js | ✅ | ✅ |
| On-device speech recognition (sherpa-onnx) | asr/ | ✅ (Apple Speech) | ✅ (Apple Speech) |
| Batch queue: drop raw clips, approve & exit | app.js | ✅ | ✅ |
| CapCut-style timeline (video, waveform, overlays, sounds, captions lanes) | app.js, deskui.js | ✅ | ✅ |
| Hover-to-preview + draggable clips | app.js | ✅ | ✅ trim/move (hover is Mac-only) |
| Speed per clip / apply to all | app.js | ✅ | ✅ |
| Captions (words per caption, size, position, TikTok fonts) | app.js | ✅ | ✅ |
| Text + image overlays | app.js | ✅ | ✅ |
| Fill 9:16 / fit with bars, rotation | app.js | ✅ | ✅ |
| Sounds library + Sounds lane (volume, ducking, fades, starter pack, favorites, shuffle) | sounds.js | ✅ | ✅ |
| Text posts: clip library in sections, shot types, build a post (multi-clip slots, Pick copy, Next sound, text styles), Make today's posts (lineup, button names, ★ first) | textposts.js | ✅ | ✅ |
| Post details: caption, usual hashtags, product picker, link name (max 30) | app.js | ✅ | ✅ |
| Products & settings (search, sheets CSV, video quality, brand hashtags, learning, content folder) | app.js | ✅ | ✅ |
| Showcase sync (currently via BMC Coach; native → TikTok Shop API later) | showcase.js | ⬜ use artifact Download sheet → Import sheet until the TikTok Shop API | ⬜ same |
| Trakr: Refresh from Trakr, pickers (button/caption/post text), Copy vault (Add/Copy, CTAs, blocks) | trakr.js | ✅ | ✅ |
| TikTok view overlay (preview-only For You layout) | ttview.js | ✅ | ✅ |
| Quality inspector | app.js | ✅ | ✅ |
| Export MP4 (resolution, frame rate, quality, encoder speed) | app.js | ✅ (AVFoundation) | ✅ (AVFoundation) |
| Native FFmpeg renderer (HDR LUTs hlg/pq) | native.js, luts/ | ✅ (AVFoundation) | — |
| FirstTake inbox: auto-import from iCloud "BestTake Inbox" | inbox.js | ✅ (pick the folder once) | — (camera built in) |
| Uploader → TikTok drafts (Chrome uploader now, Shop API switch later) | app.js | ✅ runs after Export all approved (via Terminal), Test mode, drafted/failed status | ✅ exports; uploader runs on the Mac |
| Phone layout (bottom tool row + slide-up sheets) | mobile.js | — | ✅ |
| Desktop layout (icon rail + panels) | deskui.js | ✅ | — |
| **New in native:** built-in camera (from FirstTake iOS) | — | — | ✅ |
| **New in native:** iCloud Drive + CloudKit project sync | — | ✅ iCloud Drive | ✅ iCloud Drive |
| Text styles (plain · outline · box · soft · shadow), drawn with one renderer for preview and export | app.js | ✅ | ✅ |
| Animated stickers (arrow, circle, underline, check, sparkles) | app.js | ✅ (export: verify on next test) | ✅ |
| Learning from your edits (talking heads + text posts) | app.js | ✅ (no AI-hint part) | ✅ |
| Keyboard shortcuts (full artifact list) | app.js | ✅ | — |
| Export note (.json) next to each video for the uploader; Export all approved | app.js | ✅ | ✅ |
| Artifact-style dialogs + progress box with minimize-to-bar | style.css | ✅ | ✅ |


- 2026-12-13 — iPhone UI pass: TikTok-style text editor (preview with dashed box, text bar + keyboard toggle, size/color/style/align/rotate tools, delete); panels are native slide-up sheets with Done; product/sound/Trakr pickers are sheets on iPhone (popovers on Mac); text alignment left/center/right (also in export); TikTok view + back button tap fixes.
- 2026-12-13 — New home layout (option C): Today tab (Review button, thumbnails of every video waiting, oldest first with an Earlier badge, daily goal, Make more, Cutting now, Export all), iPhone swipe review (full screen, Approve / Fix, TikTok view, wrap-up page with Export all), Mac review player (Approve & next, Open in editor, Skip, Delete, Return/E/arrow keys). Talking heads tab renamed All videos with an All / Talking / Text filter; iPhone bar is Record · Today · Videos · Text.
- 2026-12-14 — Artifact: Text posts › Export to native app (clips + sections → Documents/BestTake Library Export). Native: Text posts › Import from web app (Mac) puts every clip in its section, creates missing sections, keeps names/products/shot types/stars, skips clips already imported. AI for the cut: Claude API (key in Keychain, Products & settings › AI for the cut) fixes misheard words and picks the pieces to keep (same prompts + safety net as the web app); Apple Intelligence as the offline backup; rules if neither.
- 2026-12-14 — Native: Whisper speech-to-text on the device (WhisperKit 1.1, large-v3 turbo where supported, word timings, VAD chunking); model downloads once to Application Support; Apple's recognizer is the fallback. Native only (the web app keeps sherpa-onnx).
