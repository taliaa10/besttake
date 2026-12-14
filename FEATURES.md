# BestTake feature log + parity checklist

**How to use:** whenever a feature is added to the artifact, add a dated line to the log and a row to the checklist. Native work ticks the boxes.
⬜ = not built yet · ✅ = done · — = not needed (web only)

## Feature log (newest first)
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
| Hover-to-preview + draggable clips | app.js | ✅ trim/move · ⬜ hover preview | ✅ trim/move · ⬜ hover preview |
| Speed per clip / apply to all | app.js | ✅ | ✅ |
| Captions (words per caption, size, position, TikTok fonts) | app.js | ✅ | ✅ |
| Text + image overlays | app.js | ✅ | ✅ |
| Fill 9:16 / fit with bars, rotation | app.js | ✅ | ✅ |
| Sounds library + Sounds lane (volume, ducking, fades, starter pack, favorites, shuffle) | sounds.js | ✅ | ✅ |
| Text posts: clip library in sections (Before / Reveal / B-roll), build a post, "Make today's posts" | textposts.js | ✅ · ⬜ shot types, text styles, Trakr | ✅ · ⬜ shot types, text styles, Trakr |
| Post details: caption, usual hashtags, product picker, link name (max 30) | app.js | ✅ | ✅ |
| Products & settings (product name/ID, shop, brand folder, import/download sheet) | app.js | ✅ · ⬜ sheets | ✅ · ⬜ sheets |
| Showcase sync (currently via BMC Coach; native → TikTok Shop API later) | showcase.js | ⬜ needs TikTok Shop API (LLC) | ⬜ needs TikTok Shop API (LLC) |
| Trakr copy vault (saved captions, buttons, CTAs) | trakr.js | ✅ (paste) | ✅ (paste) |
| TikTok view overlay (preview-only For You layout) | ttview.js | ✅ | ✅ |
| Quality inspector | app.js | ⬜ | ⬜ |
| Export MP4 (resolution, frame rate, quality, encoder speed) | app.js | ✅ (AVFoundation) | ✅ (AVFoundation) |
| Native FFmpeg renderer (HDR LUTs hlg/pq) | native.js, luts/ | ✅ (AVFoundation) | — |
| FirstTake inbox: auto-import from iCloud "BestTake Inbox" | inbox.js | ⬜ | — (camera built in) |
| Uploader → TikTok drafts (Chrome uploader now, Shop API switch later) | app.js | ✅ Content folder + Open drafts | ✅ Content folder + Open drafts |
| Phone layout (bottom tool row + slide-up sheets) | mobile.js | — | ✅ |
| Desktop layout (icon rail + panels) | deskui.js | ✅ | — |
| **New in native:** built-in camera (from FirstTake iOS) | — | — | ✅ |
| **New in native:** iCloud Drive + CloudKit project sync | — | ✅ iCloud Drive | ✅ iCloud Drive |
