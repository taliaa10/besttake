# BestTake design spec (from artifact/style.css)

Dark UI only. CSS px = iOS pt, 1:1.

## Colors
| Token | Hex | Use |
|---|---|---|
| bg | #111114 | App background |
| panel | #15151A | Side panels |
| surface | #1C1C21 | Buttons, cards |
| surface2 | #2B2B33 | Raised / hover |
| border | #26262D | Default borders |
| border2 | #34343C | Button borders |
| text | #ECECF1 | Main text |
| muted | #9C9CA8 | Secondary text |
| dim | #6E6E7A | Hints, disabled |
| accent | #FF6F96 | Primary buttons, highlights (text on it: #111114) |
| blue | #4C8DFF | Selection / info |
| green | #3DDC84 | "Connected / on" dots |
| danger text | #FF8C8C (border #5A2C33) | Delete buttons |

## Type
- UI font: system (SF Pro Text), base 14 / line height 1.4
- Most used sizes: 13 (buttons, labels), 12, 11, 10. Buttons weight 500, primary 600.
- Caption fonts: TikTok Sans, TikTok Classic (in `artifact/fonts/`)

## Shapes
- Button: height 34, padding 0 13, radius 8, 1px border2. Icon button 34×34.
- Common radii: 8, 10, 6, 4, 12. Cards/bars: 14.

## Timeline lanes (height)
ruler 18–24 · video 64 · waveform 42 · overlays 28 · sounds 26 · captions 24
