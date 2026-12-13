# BestTake

AI video editor for short-form TikTok Shop content (talking heads + text posts).

**The live app is a Claude artifact** ("BestTake – AI Video Editor"). That's where Lia works every day and where new features usually show up first. This repo keeps a copy of its code so the native Mac + iPhone apps never miss an update.

## Layout

| Folder / file | What it is |
|---|---|
| `artifact/` | Exact copy of the artifact's files (web app: HTML/JS/CSS). Synced from Claude, don't hand-edit here. |
| `FEATURES.md` | Feature log + Mac/iPhone parity checklist. The to-do list for the native apps. |
| `CLAUDE.md` | Rules for any AI or developer working in this repo. Read first. |
| `docs/design-spec.md` | Exact colors, sizes, radii the native apps must match. |
| `native/` | (Coming) SwiftUI Mac + iPhone app. |

## Branches

- `main` = what's live / released
- `dev` = work in progress. Merge into `main` only after testing.
