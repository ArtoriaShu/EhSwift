<p align="center">
  <img src="docs/images/app-icon.png" width="112" height="112" alt="EhSwift App Icon" />
</p>

<h1 align="center">EhSwift</h1>

<p align="center">
  <strong>A clean-room, native Apple client for E-Hentai &amp; ExHentai built with Swift 6, SwiftUI, and UIKit.</strong><br/>
  Zero third-party dependencies across iPhone, iPad, and Mac—with compositional reading, offline CBZ downloads, and free SideStore auto-refresh.
</p>

<p align="center">
  <strong>English</strong> · <a href="README_zh.md">简体中文</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/iOS%20%26%20iPadOS-18.0%2B-000000?style=flat-square&logo=apple" alt="iOS & iPadOS 18+" />
  <img src="https://img.shields.io/badge/macOS-15.0%2B-1D1D1F?style=flat-square&logo=apple" alt="macOS 15+" />
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  <img src="https://img.shields.io/badge/Dependencies-Zero-0F766E?style=flat-square" alt="Zero Dependencies" />
  <img src="https://img.shields.io/badge/Languages-4%20Locales-7C3AED?style=flat-square" alt="4 Languages" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPL--3.0-16A34A?style=flat-square" alt="GPL-3.0 License" /></a>
</p>

<p align="center">
  <img src="docs/images/app-showcase-en.svg" width="100%" alt="EhSwift Native Workspace Across macOS, iPadOS, and iPhone" />
</p>

---

## Overview

EhSwift is a free, lightweight, clean-room native E-Hentai / ExHentai reader built exclusively with Apple system frameworks (`Swift 6`, `SwiftUI`, `UIKit`, `ImageIO`, `WebKit`, and `LocalAuthentication`)—with **zero third-party dependencies**. It adapts seamlessly across iPhone (`TabView`), iPad (`NavigationSplitView`), and macOS (`EhSwiftMac` with multi-window reading and keyboard navigation), while keeping credentials isolated in Keychain and shipping a zero-Mac SideStore release pipeline.

## Features

### Native iPhone, iPad & macOS Ergonomics
- **Adaptive multi-platform layout**: iPhone `TabView`, iPad `NavigationSplitView`, and native **macOS 15+** app (`EhSwiftMac`) with dedicated multi-window reader sessions (`WindowGroup(id: "reader")`), menu bar commands, and a native Settings window.
- **Multi-density catalog browsing**: Switch smoothly between **Detailed List**, **Compact Grid**, and **Waterfall** layouts with custom home feed ordering and scroll-hysteresis chrome.
- **Liquid Glass & Accessibility**: Automatically enables Liquid Glass chrome on iOS 26+ with `.ultraThinMaterial` and Reduce Transparency / Reduce Motion accessibility fallbacks on iOS 18–25.
- **Line-Art Panda App Icons**: Choose from 4 curated line-art panda icons (Winking Teal default, Blue, Amber, Maroon), each supporting Light, Dark, and Tinted appearances.

### Browse, Feeds & Advanced Search
- **Complete feed coverage**: Front Page (`Latest`), `Watched` (with `sk` cookie sync), `Popular`, and `Toplist` (timeframe selector + numeric `ptt` pagination).
- **Precision filtering**: 10-category bitmask filter sheet (long-press any category to solo), page bounds, minimum rating, date seek, image similarity search, `-exclude` & exact-match search syntax, cursor pagination, search history, saved **Quick Searches**, and client-side block rules (title / uploader / tag).
- **Rich gallery detail**: Full metadata inspector, preview thumbnail sprites, tag voting, gallery rating, comments composer, torrent list & magnet links, gallery stats, MyTags, and parent/version links.

### Native Multi-Mode Reader Engine
- **Four reading layouts**: **Right-to-Left (Manga)**, **Left-to-Right**, **Vertical Webtoon** (with customizable page spacing and stable scroll anchor), and **Dual-Page Spreads (RTL / LTR)** with first-page solo cover and optional separate landscape direction.
- **Platform-tuned performance**: Unified `UICollectionViewCompositionalLayout` + `UIScrollView` pinch-to-zoom on iOS/iPadOS, and a dedicated native SwiftUI reader (`MacComicReaderView`) with keyboard navigation and trackpad magnification on macOS.
- **Resilient image pipeline**: Off-main-thread `ImageIO` downsampled decoding, bounded memory/disk page cache, automatic `nl` reload recovery, original image preference, configurable tap zones, auto-read timer, custom brightness, and durable reading progress.

<p align="center">
  <img src="docs/images/reader-modes-en.svg" width="100%" alt="EhSwift Native Multi-Mode Reader Engine" />
</p>

### Account, Offline Downloads, CBZ & Privacy
- **Isolated Account & Cloud Sync**: Ephemeral `.nonPersistent()` `WKWebView` sign-in backed by system Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`), supporting E-Hentai & ExHentai (`igneous`) cookies, 10-folder local & cloud favorites sync with batch move/remove, and IP-based Image Limits quota status.
- **Smart Offline Downloads**: User-initiated download queue with pause/resume/cancel/retry, configurable concurrency & request delay, automatic **509 quota circuit-breaker**, and storage quota guardrails.
- **CBZ Archives & JSON Backup**: Streaming CBZ/ZIP export, local CBZ archive import, and full JSON library backup/restore.
- **Runtime Chinese Tag Translations (`EhTagTranslation`)**: Optional Chinese tag display and bilingual reverse autocomplete (typing Chinese tags generates canonical `namespace:"tag$"` tokens). **Never bundled in the binary**—fetched on-device at runtime from [EhTagTranslation/Database](https://github.com/EhTagTranslation/Database) (`CC BY-NC-SA 3.0`) via jsDelivr / GitHub Releases, cached in Application Support, and auto-refreshed every 3 days.
- **Privacy-First Controls**: Face ID / Touch ID App Lock, `scenePhase` & macOS inactive app-switcher privacy blur (covering both library and reader), redacted diagnostic logging (`LogRedactor`), and built-in offline **Mock Mode** for safe UI exploration without signing in.

<p align="center">
  <img src="docs/images/offline-sync-en.svg" width="100%" alt="Offline Downloads, Cloud Sync, and Privacy-First Architecture" />
</p>

### Multi-Language Support (4 Locales)
- Follows system language automatically, or switch live in **Settings → Language** with instant UI updates:
  - **English** · **简体中文** · **繁體中文** · **日本語**

---

## Requirements

- **iPhone & iPad**: `iOS 18.0+` / `iPadOS 18.0+`
- **Mac**: `macOS 15.0 (Sequoia)` or later (optional native `EhSwiftMac` target)
- **Developers**: macOS with **Xcode 16+** (`Swift 6.0`)
- **Third-Party Dependencies**: None (Apple system frameworks only)

---

## Free Installation & Auto-Refresh (No Mac Required)

No paid Apple Developer account and no daily computer connection required. Anyone with an iPhone or iPad (`iOS 18.0+`) can install **EhSwift**, receive one-tap updates, and auto-renew the 7-day free signature directly on-device using **SideStore**:

<p align="center">
  <img src="docs/images/sideload-flow-en.svg" width="100%" alt="Zero-Mac Free Installation and 7-Day Auto-Refresh Pipeline" />
</p>

### Universal Source URL (SideStore / AltStore / LiveContainer / Feather)

```text
https://raw.githubusercontent.com/ArtoriaShu/EhSwift/main/apps.json
```

### One-Time Setup (~5 Minutes)

1. **Install a Local Loopback VPN (Free on App Store)**: Install [**LocalDevVPN**](https://apps.apple.com/app/localdevvpn/id6755608044) from the App Store and connect once to create the local loopback VPN profile (local-only, no external traffic routing).
2. **Install SideStore Once (Windows / Linux / macOS)**: Follow the [SideStore docs](https://docs.sidestore.io) using the cross-platform **iloader** utility with your free Apple ID to install **SideStore** and its pairing file. After this one-time step, no computer is needed for updates or renewals.
3. **Trust & Enable Developer Mode**: On your device, trust your Apple ID profile in **Settings → General → VPN & Device Management**, and enable **Settings → Privacy & Security → Developer Mode**.
4. **Add Source & Install EhSwift**: Enable LocalDevVPN, open **SideStore → Sources**, add the `apps.json` URL above, and install **EhSwift**. Future releases will appear directly inside SideStore as one-tap updates.
5. **Import the Auto-Refresh Shortcut (Automate 7-Day Renewal)**:
   - Open this signed shortcut link in iOS Safari and tap the downloaded file to add it to Apple Shortcuts: [**EhSwift-Auto-Refresh.shortcut**](https://raw.githubusercontent.com/ArtoriaShu/EhSwift/main/shortcuts/EhSwift-Auto-Refresh.shortcut).
   - Open the imported shortcut to verify:
     - Because SideStore is signed with each user's personal Apple ID Team ID, if the SideStore step shows *Unknown Action*, delete that step and add **SideStore → Refresh All Apps** in its place.
     - **(Optional)** If you normally keep a proxy VPN such as **Shadowrocket** enabled, iOS only allows one active VPN at a time—follow the comment at the end of the shortcut to add a reconnect action (e.g. *Shadowrocket → Connect*) so your proxy resumes automatically after refreshing.
   - In **Shortcuts → Automation → New Personal Automation**, choose a trigger such as **Charger (Is Connected)** or **Time of Day** (e.g. daily or every few days), set it to **Run Immediately** (disable *Ask Before Running*), and run `EhSwift-Auto-Refresh` (runs only on Wi-Fi).

> **Notes**
> - A free personal Apple ID allows up to 3 active sideloaded apps (`SideStore` + `EhSwift` use 2 slots, and `EhSwift` uses only 1 App ID). To bypass the 3-app limit, pair SideStore with **LiveContainer**.
> - Releases are built automatically in the cloud via GitHub Actions (`.github/workflows/release-ipa.yml`), which runs unit tests, packages the unsigned `.ipa`, publishes to GitHub Releases, and updates `apps.json` with zero local Mac dependency.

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

### 2. Build for iOS Simulator or macOS (`xcodebuild`)

```bash
# iOS / iPadOS Simulator
xcodebuild build \
  -project ios-comic-client.xcodeproj \
  -scheme ios-comic-client \
  -configuration Debug \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO

# Native macOS app (macOS 15+)
xcodebuild build \
  -project ios-comic-client.xcodeproj \
  -scheme EhSwiftMac \
  -configuration Release
```

### 3. Deploy to iPhone / iPad via Xcode

1. Open `ios-comic-client.xcodeproj` in Xcode.
2. Select the `ios-comic-client` target → **Signing & Capabilities**.
3. Choose your Apple ID **Team** and set a unique **Bundle Identifier** (default placeholder is `com.example.ehswift`).
4. Connect your iPhone/iPad (with **Developer Mode** enabled) and press `⌘R`.

---

## Usage & Keyboard Shortcuts

| Action | iOS / iPadOS Gesture | macOS Shortcut |
| --- | --- | --- |
| Switch tabs (Browse → Settings) | Bottom tab bar / iPad sidebar | `⌘ 1` – `⌘ 6` |
| Reload current feed | Pull to refresh | `⌘ R` |
| Lock session (when App Lock enabled) | Lock button / background | `⇧ ⌘ L` |
| Next / Previous page | Tap zones or horizontal swipe | `←` / `→` / `[` / `]` / `Space` / `⇧ Space` |
| Jump to first / last page | Bottom scrubber | `Home` / `End` |
| Zoom in / out / reset | Pinch or double-tap page | `+` / `-` / `0` or trackpad pinch |
| Toggle Reader HUD | Tap center zone | `H` |
| Reload current page (`nl` recovery) | HUD Reload button | `R` |
| Close Reader | Back button / edge swipe | `Esc` |

---

## Project Structure

```text
EhSwift/
├── ios-comic-client.xcodeproj   # Xcode project (iOS/iPadOS + EhSwiftMac targets & local ComicCore package)
├── App/                         # App entry, AppStore state container, AdaptiveRootView, macOS commands & assets
├── DesignSystem/                # Motion tokens, haptics, adaptive Liquid Glass chrome, localization, platform shims
├── Features/
│   ├── Browse/                  # Multi-density catalog, feeds, cards, custom feed order, search suggestions
│   ├── Search/                  # 10-category bitmask filter, Quick Searches, image similarity search
│   ├── Detail/                  # Gallery detail, metadata inspector, previews, comments, torrents & stats
│   ├── Favorites/               # 10-folder local & cloud favorites, grid layouts, batch move/remove
│   ├── History/                 # Durable reading history & direct resume
│   ├── Reader/                  # UIKit compositional reader (iOS/iPadOS), MacComicReaderView (macOS), HUD
│   ├── Downloads/               # Offline queue, streaming CBZ export/import, quota & 509 circuit-breaker
│   ├── Account/                 # Service mode switch, Keychain session, ephemeral WebView login, MyTags & IP quota
│   └── Settings/                # Appearance, app icons, language, tag DB sync, reader defaults, lock & JSON backup
├── Packages/ComicCore/          # Local SwiftPM package (models, parsers, network services, cache & unit tests)
├── shortcuts/                   # Signed SideStore auto-refresh Apple Shortcut
├── scripts/                     # Source feed updater & shortcut generator scripts
└── .github/workflows/           # Automated cloud IPA build, GitHub Release & apps.json publisher
```

---

## Security & Compliance

- **Strict HTTPS & System ATS**: No TLS certificate validation bypasses, no domain fronting, no CAPTCHA/Cloudflare/anti-bot bypasses, and no silent content-warning overrides.
- **Explicit User Control**: Defaults to offline Mock Mode until the user switches to Live E-Hentai mode; sign-in uses an explicit, user-visible `.nonPersistent()` WebView.
- **No Bundled Third-Party Datasets**: Tag translations are fetched on-device at runtime directly from `EhTagTranslation/DatabaseReleases`.

---

## Credits & License

- **License**: EhSwift is free and open-source software licensed under the **GNU General Public License v3.0 (GPL-3.0)**. See [LICENSE](LICENSE) for the full license text.
- **Tag Translations**: Optional runtime Chinese tag translation data is sourced from [EhTagTranslation/Database](https://github.com/EhTagTranslation/Database) under [CC BY-NC-SA 3.0](https://creativecommons.org/licenses/by-nc-sa/3.0/).
