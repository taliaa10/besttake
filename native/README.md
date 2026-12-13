# BestTake native (Mac + iPhone)

One SwiftUI app, two platforms. Open `BestTake.xcodeproj` in Xcode.

- `BestTake/App` – app entry, home header + tabs (Record is iPhone-only)
- `BestTake/Shared` – theme (copied from the artifact's style.css), models, iCloud library
- `BestTake/Home` – Talking heads, Text posts, Products & settings
- `BestTake/Editor` – editor (Mac layout + iPhone layout), timeline, export
- `BestTake/Record` – FirstTake's camera (teleprompter, retouch, studio audio), iPhone only
- `BestTake/Resources/frameworks.json` – text post frameworks, exported from the artifact

Projects sync through iCloud Drive › BestTake (container iCloud.com.mslialove.besttake).
