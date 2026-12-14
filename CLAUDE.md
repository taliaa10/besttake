# Rules for anyone working on BestTake (AI agents + developers)

Owner: Lia (not a developer; gives direction). Explain changes in plain words.

## Source of truth
- The **Claude artifact** is the live web app and the feature blueprint. `artifact/` is a synced copy of it.
- The **native apps** (`native/`, SwiftUI, Mac + iPhone) must have every feature in the artifact unless FEATURES.md marks it "web only".

## Two editors: Claude and ChatGPT (Codex)
Lia also edits the app with ChatGPT, straight in her Mac folder `~/Documents/BestTake/BestTake` (not via GitHub).
- BEFORE changing anything: compare the Mac folder with the repo (hash every file). Any file that differs is ChatGPT's newer work: copy it into the repo and commit "Sync from Mac folder: …" first.
- When deploying: copy ONLY the files you changed into the Mac folder. Never copy the whole folder over it (that erased ChatGPT's recording preview / save-to-drafts once).
- Right before copying, check those files haven't changed on the Mac since your sync. If they have, merge first.

## Before you change anything
1. `git pull` and read the history since your last session (`git log`, `git diff`).
2. Read `FEATURES.md` for what's new and what isn't ported yet.
3. Read the files you're about to touch.
4. Work on a branch off `dev`, never straight on `main`.

## Syncing the artifact (automatic: never wait for Lia to ask)
- Artifact: "BestTake – AI Video Editor", slug `652c8da5-bb6f-4736-b1db-daa85cf212b6`.
- Any chat that edits the artifact syncs right after publishing. A daily scheduled task also catches anything missed.
- `artifact/.version` holds the last synced artifact version. If the live version differs, sync.
- Sync commits go to `dev`.
1. Copy all artifact files into `artifact/` exactly (same paths, add new files, remove deleted ones). Update `artifact/.version`.
2. Commit with a message saying what changed ("Artifact: added X").
3. Add a line to the Feature log in `FEATURES.md` with the date, and add it to the parity checklist as ⬜ Mac / ⬜ iPhone.

## Porting to native ("sync session")
- Check `git log -- artifact/` since the last "Native sync" commit, plus every ⬜ in FEATURES.md.
- Port what's missing, tick ✅, and commit "Native sync: <date>".
- Port the *behavior*, not the code. Web-only tricks (browser renderer, canvas) get native equivalents (AVFoundation, FFmpeg).

## Design
- NEVER guess what BestTake looks like. Open/screenshot the real artifact (or read its code) and copy it exactly. Mockups live on the "BestTake native mockups (Mac + iPhone)" design canvas.
- iPhone gets BOTH Talking heads and Text posts, plus a Record tab. Record is iPhone-only for now.
- Match `docs/design-spec.md` exactly. CSS px = iOS pt (1:1).
- One shared Theme file. No default SwiftUI control sizes or text styles (native FirstTake came out too chunky).

## Never
- Commit passwords, API keys or tokens. Use Keychain / environment config.
- Push straight to `main`.
