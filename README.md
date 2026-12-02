# EhSwift

**English** | [简体中文](README_zh.md)

A clean-room, native **iPhone & iPad** E-Hentai / ExHentai client built with **SwiftUI + targeted UIKit (`Swift 6`)** and **zero third-party dependencies**.

---

## Features

- **Native iOS & iPadOS Ergonomics**
  - Adaptive navigation with iPhone `TabView` and iPad `NavigationSplitView`, multi-density catalog layouts (Detailed List, Compact Grid, Waterfall), and smooth scroll-hysteresis chrome.
  - Liquid Glass chrome on iOS 26+ with automatic `.ultraThinMaterial` and Reduce Transparency / Reduce Motion accessibility fallbacks on iOS 18–25.
- **Browse, Feeds & Advanced Search**
  - Front Page, Watched, Popular, and Toplist (with timeframe selector and numeric `ptt` pagination).
  - 10-category bitmask filter sheet (long-press to solo), page bounds, minimum rating, date seek, image similarity search, search history, saved Quick Searches, and client-side block rules (title / uploader / tag).
- **UIKit Compositional Reader**
  - Unified `UICollectionViewCompositionalLayout` + `UIScrollView` pinch-to-zoom reader supporting Right-to-Left, Left-to-Right, Vertical Webtoon, and Dual-Page Spreads (RTL / LTR).
  - `ImageIO` downsampled decoding, bounded memory/disk page cache, `nl` reload recovery, original image preference, configurable tap zones, auto-read timer, custom brightness, and durable reading progress.
- **Gallery Detail, Account & Sync**
  - Full metadata inspector, preview thumbnail sprites, tag voting, gallery rating, comments composer, torrent list & magnet links, gallery stats, MyTags, and version/parent links.
  - Ephemeral `.nonPersistent()` `WKWebView` sign-in backed by iOS Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`), supporting E-Hentai & ExHentai (`igneous`) cookies, 10-slot cloud favorites sync, and Image Limits display.
- **Offline Downloads, CBZ & Backup**
  - User-initiated offline download queue with pause/resume/cancel/retry, configurable concurrency & delay, automatic 509 quota circuit-breaker, storage quota management, CBZ/ZIP export & local import, and JSON library backup/restore.
- **Runtime Chinese Tag Translations (`EhTagTranslation`)**
  - Optional Chinese tag display and bilingual reverse autocomplete (typing Chinese tags generates canonical `namespace:"tag$"` search tokens).
  - **Not bundled in the app binary**: downloaded on-device at runtime from [EhTagTranslation/Database](https://github.com/EhTagTranslation/Database) (`CC BY-NC-SA 3.0`) via jsDelivr / GitHub Releases, cached locally in Application Support, and auto-refreshed every 3 days when enabled.
- **Privacy & Localization**
  - Built-in Face ID / Touch ID app lock, `scenePhase` app-switcher privacy blur (covering both library and reader), and redacted diagnostic logging (`LogRedactor`).
  - Live multi-language UI switcher: System, English, Simplified Chinese, Traditional Chinese, and Japanese.
  - Built-in offline **Mock Mode** (synthetic fixtures) for safe UI testing without signing in.

---

## Project Structure

```text
EhSwift/
├── ios-comic-client.xcodeproj   # Xcode project (auto-synced groups + local ComicCore package)
├── App/                         # App entry, AppStore state container, AdaptiveRootView
├── DesignSystem/                # Motion tokens, haptics, adaptive glass chrome, flow layout
├── Features/
│   ├── Browse/                  # Multi-density catalog, feeds, cards, search suggestions
│   ├── Search/                  # Category filter sheet, Quick Searches, image search
│   ├── Detail/                  # Gallery detail, metadata inspector, previews, comments, torrents
│   ├── Favorites/               # 10-category local & cloud favorites, batch move/remove
│   ├── History/                 # Durable reading history & direct resume
│   ├── Reader/                  # UIKit compositional reader, zoom, HUD & reader settings
│   ├── Downloads/               # Offline queue, CBZ export/import, quota & 509 breaker
│   ├── Account/                 # Service mode switch, Keychain session, WebView sign-in, MyTags
│   └── Settings/                # Appearance, tag DB sync, reader defaults, cache, app lock, backup
└── Packages/ComicCore/          # Local SwiftPM package (models, parsers, services, cache, tests)
```

---

## Requirements

- **macOS** with **Xcode 16+** (Swift 6)
- **Deployment Target:** `iOS 18.0+` / `iPadOS 18.0+`
- **Third-Party Dependencies:** None (Apple system frameworks only)

---

## Free Installation & Auto-Signing (No Mac Required)

No paid Apple Developer account and no daily computer connection required. Anyone with an iPhone or iPad (`iOS 18.0+`) can install **EhSwift**, receive updates, and auto-refresh the 7-day free signature directly on-device using **SideStore**:

### Universal Source URL (SideStore / AltStore / LiveContainer / Feather)

```text
https://raw.githubusercontent.com/ArtoriaShu/EhSwift/main/apps.json
```

### One-Time Setup (~5 Minutes)

1. **Install a Local Loopback VPN (Free on App Store):** Install [**LocalDevVPN**](https://apps.apple.com/app/localdevvpn/id6755608044) from the App Store and connect once to create the local loopback VPN profile (local-only, no external traffic routing).
2. **Install SideStore Once (Windows / Linux / macOS):** Follow the [SideStore docs](https://docs.sidestore.io) using the cross-platform **iloader** utility with your free Apple ID to install **SideStore** and its pairing file. After this one-time step, no computer is needed for updates or renewals.
3. **Trust & Enable Developer Mode:** On your device, trust your Apple ID profile in **Settings → General → VPN & Device Management**, and enable **Settings → Privacy & Security → Developer Mode**.
4. **Add Source & Install EhSwift:** Enable LocalDevVPN, open **SideStore → Sources**, add the `apps.json` URL above, and install **EhSwift**. Future releases will appear directly inside SideStore as one-tap updates.
5. **Import the Auto-Refresh Shortcut (Automate 7-Day Renewal):**
   - Open this signed shortcut link in iOS Safari and tap the downloaded file to add it to Apple Shortcuts: [**EhSwift-Auto-Refresh.shortcut**](https://raw.githubusercontent.com/ArtoriaShu/EhSwift/main/shortcuts/EhSwift-Auto-Refresh.shortcut).
   - Open the imported shortcut to verify:
     - Because SideStore is signed with each user's personal Apple ID Team ID, if the SideStore step shows *Unknown Action*, delete that step and add **SideStore → Refresh All Apps** in its place.
     - **(Optional)** If you normally keep a proxy VPN such as **Shadowrocket** enabled, iOS only allows one active VPN at a time—follow the comment at the end of the shortcut to add a reconnect action (e.g., *Shadowrocket → Connect*) so your proxy automatically resumes after refreshing.
   - In **Shortcuts → Automation → New Personal Automation**, choose a trigger such as **Charger (Is Connected)** or **Time of Day** (e.g., daily or every few days), set it to **Run Immediately** (disable *Ask Before Running*), and run `EhSwift-Auto-Refresh` (it only runs when connected to Wi-Fi).

> **Notes**
> - A free personal Apple ID allows up to 3 active sideloaded apps (`SideStore` + `EhSwift` use 2 slots, and `EhSwift` uses only 1 App ID). To bypass the 3-app limit, pair SideStore with **LiveContainer**.
> - Releases are built automatically in the cloud via GitHub Actions (`.github/workflows/release-ipa.yml`), which packages the unsigned `.ipa`, publishes to GitHub Releases, and updates `apps.json` with zero local Mac dependency.

---

## Build & Run (Developers)

### 1. Run Unit Tests (`SwiftPM`)

```bash
cd Packages/ComicCore
swift test
```

Optional read-only live Non-H smoke test:

```bash
cd Packages/ComicCore
EH_LIVE_SMOKE=1 swift test --filter EHLiveServiceTests.liveNonHReadOnlySmoke
```

### 2. Build for iOS Simulator (`xcodebuild`)

```bash
xcodebuild build \
  -project ios-comic-client.xcodeproj \
  -scheme ios-comic-client \
  -configuration Debug \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO
```

### 3. Deploy to Your iPhone / iPad via Xcode

1. Open `ios-comic-client.xcodeproj` in Xcode.
2. Select the `ios-comic-client` target → **Signing & Capabilities**.
3. Choose your own Apple ID **Team** and set a unique **Bundle Identifier** (default placeholder is `com.example.ehswift`).
4. Connect your iPhone/iPad (with **Developer Mode** enabled) and press `⌘R`.

---

## Security & Compliance Notes

- **Strict HTTPS & System ATS:** No TLS certificate validation bypasses, no domain fronting, no CAPTCHA/Cloudflare/anti-bot bypasses, and no silent content-warning overrides.
- **Explicit User Control:** Defaults to offline Mock Mode until the user switches to Live E-Hentai mode; sign-in uses an explicit, user-visible ephemeral WebView.
- **No Bundled Third-Party Datasets:** Tag translations are fetched on-device at runtime directly from `EhTagTranslation/DatabaseReleases`.

---

## Credits & License

- **License:** [GNU General Public License v3.0](LICENSE)
- **Tag Translations:** Runtime Chinese tag translation data is sourced from [EhTagTranslation/Database](https://github.com/EhTagTranslation/Database) under [CC BY-NC-SA 3.0](https://creativecommons.org/licenses/by-nc-sa/3.0/).
