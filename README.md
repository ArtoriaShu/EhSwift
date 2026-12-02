# EhSwift

A clean-room, native **iPhone & iPad** E-Hentai / ExHentai client built with **SwiftUI + targeted UIKit (`Swift 6`)** and **zero third-party dependencies**.

基于 **SwiftUI + UIKit（Swift 6）** 原生编写、零第三方依赖的 iPhone & iPad **E-Hentai / ExHentai** 阅读客户端。

---

## Features / 核心功能

- **Native iOS & iPadOS Ergonomics**
  - Adaptive navigation: iPhone `TabView` / iPad `NavigationSplitView`, multi-density catalog layouts (Detailed List, Compact Grid, Waterfall), and smooth scroll-hysteresis chrome.
  - Liquid Glass chrome on iOS 26+ with automatic `.ultraThinMaterial` and Reduce Transparency / Reduce Motion accessibility fallbacks on iOS 18–25.
- **Browse, Feeds & Advanced Search**
  - Front Page, Watched, Popular, and Toplist (with timeframe & numeric `ptt` pagination).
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
  - Optional Chinese tag display and bilingual reverse autocomplete (e.g. searching Chinese tags directly generates canonical `namespace:"tag$"` tokens).
  - **Not bundled in the app binary**: downloaded on-device at runtime from [EhTagTranslation/Database](https://github.com/EhTagTranslation/Database) (`CC BY-NC-SA 3.0`) via jsDelivr / GitHub Releases, cached locally in Application Support, and auto-refreshed every 3 days when enabled.
- **Privacy & Localization**
  - Built-in Face ID / Touch ID app lock, `scenePhase` app-switcher privacy blur (covering both library and reader), and redacted diagnostic logging (`LogRedactor`).
  - Live multi-language UI switcher: System, English, 简体中文, 繁體中文, 日本語.
  - Built-in offline **Mock Mode** (synthetic fixtures) for safe UI testing without signing in.

---

## Project Structure / 项目结构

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

## Requirements / 环境要求

- **macOS** with **Xcode 16+** (Swift 6)
- **Deployment Target:** `iOS 18.0+` / `iPadOS 18.0+`
- **Third-Party Dependencies:** None (Apple system frameworks only)

---

## Build & Run / 编译与运行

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

## Security & Compliance Notes / 安全与合规说明

- **Strict HTTPS & System ATS:** No TLS certificate validation bypasses, no domain fronting, no CAPTCHA/Cloudflare/anti-bot bypasses, and no silent content-warning overrides.
- **Explicit User Control:** Defaults to offline Mock Mode until the user switches to Live E-Hentai mode; sign-in uses an explicit, user-visible ephemeral WebView.
- **No Bundled Third-Party Datasets:** Tag translations are fetched on-device at runtime directly from `EhTagTranslation/DatabaseReleases`.

---

## Credits & License / 致谢与许可

- **License:** [GNU General Public License v3.0](LICENSE)
- **Tag Translations:** Runtime Chinese tag translation data is sourced from [EhTagTranslation/Database](https://github.com/EhTagTranslation/Database) under [CC BY-NC-SA 3.0](https://creativecommons.org/licenses/by-nc-sa/3.0/).
