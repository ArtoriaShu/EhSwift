<p align="center">
  <img src="docs/images/app-icon.png" width="112" height="112" alt="EhSwift 应用图标" />
</p>

<h1 align="center">EhSwift</h1>

<p align="center">
  <strong>一款基于 Swift 6、SwiftUI 与 UIKit 独立原生编写的 E-Hentai / ExHentai 全平台苹果客户端。</strong><br/>
  零第三方依赖，完整覆盖 iPhone、iPad 与 Mac——提供多模式组合阅读器、离线 CBZ 归档与免 Mac SideStore 自动续签。
</p>

<p align="center">
  <a href="README.md">English</a> · <strong>简体中文</strong>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/iOS%20%26%20iPadOS-18.0%2B-000000?style=flat-square&logo=apple" alt="iOS & iPadOS 18+" />
  <img src="https://img.shields.io/badge/macOS-15.0%2B-1D1D1F?style=flat-square&logo=apple" alt="macOS 15+" />
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  <img src="https://img.shields.io/badge/第三方依赖-零依赖-0F766E?style=flat-square" alt="零第三方依赖" />
  <img src="https://img.shields.io/badge/多语言-4%20种界面语言-7C3AED?style=flat-square" alt="4 种语言" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/协议-GPL--3.0-16A34A?style=flat-square" alt="GPL-3.0 License" /></a>
</p>

<p align="center">
  <img src="docs/images/app-showcase-zh.svg" width="100%" alt="EhSwift 覆盖 macOS、iPadOS 与 iPhone 的原生界面展示" />
</p>

---

## 简介

EhSwift 是一款免费、轻量、完全使用 Apple 原生系统框架（`Swift 6`、`SwiftUI`、`UIKit`、`ImageIO`、`WebKit`、`LocalAuthentication`）构建的 **E-Hentai / ExHentai** 阅读客户端，**零第三方依赖**。它同时针对 iPhone（`TabView`）、iPad（`NavigationSplitView`）与 macOS（`EhSwiftMac` 原生多窗口与键鼠操作）深度适配，兼顾隐私隔离与免电脑云端发版更新体验。

## 核心功能

### 原生 iPhone、iPad 与 macOS 交互体验
- **全平台自适应架构**：iPhone 采用 `TabView`，iPad 采用 `NavigationSplitView`，同时提供原生 **macOS 15+** 客户端（`EhSwiftMac`），支持独立多窗口阅读（`WindowGroup(id: "reader")`）、系统菜单栏快捷键与原生设置窗口。
- **多密度目录浏览**：支持 **详细列表**、**紧凑网格** 与 **瀑布流** 三种目录视图，支持自定义首页 Feed 顺序与平滑滚动迟滞导航栏显隐。
- **Liquid Glass 与无障碍适配**：iOS 26+ 自动启用 Liquid Glass 材质，iOS 18–25 自动回退 `.ultraThinMaterial`，完整响应「降低透明度」与「减弱动态效果」系统辅助功能。
- **线条熊猫应用图标家族**：内置 4 款可自由切换的线条熊猫主题图标（默认眨眼青绿、线蓝、线琥珀、线酒红），全部支持浅色、深色与着色模式。

### 浏览、榜单与高级搜索
- **完整频道覆盖**：支持最新（Front Page）、关注（Watched，含 `sk` Cookie 同步）、热门（Popular）及排行榜（Toplist，含时间维度切换与 `ptt` 数值分页）。
- **精细化检索筛选**：10 分类位掩码筛选面板（长按任意分类可独选）、页数范围、最低评分、日期跳转、以图搜本、`-exclude` 排除与精确匹配语法、游标分页、搜索历史、**快捷搜索（Quick Search）** 保存及本地屏蔽规则（按标题 / 上传者 / 标签）。
- **完整画廊详情**：元数据检查器、预览缩略图雪碧图切片、标签投票、画廊评分、评论发布、种子列表与磁力链接、画廊统计、MyTags 以及父子版本跳转。

### 原生多模式阅读引擎
- **四种阅读模式**：支持 **从右向左（日漫 RTL）**、**从左向右（LTR）**、**条漫垂直滚动**（可调页间距与稳定滚动锚点）及 **双页对开（RTL / LTR）**，支持首页封面单独展示与横竖屏独立阅读方向。
- **双端深度优化**：iOS / iPadOS 基于 `UICollectionViewCompositionalLayout` + `UIScrollView` 双指捏合缩放；macOS 配备专属原生阅读器（`MacComicReaderView`），完整支持方向键/空格翻页、键鼠缩放与触控板手势。
- **稳健图片管线**：后台 `ImageIO` 降采样解码、有界内存/磁盘分页缓存、`nl` 失败自动换源重载、优先原图、自定义点击翻页热区、自动定时翻页、阅读器独立亮度控制与持久化阅读进度。

<p align="center">
  <img src="docs/images/reader-modes-zh.svg" width="100%" alt="EhSwift 原生多模式阅读引擎" />
</p>

### 账号同步、离线下载、CBZ 与隐私保护
- **隔离账号与云端同步**：使用独立临时会话（`.nonPersistent()`）`WKWebView` 显式登录，凭据仅存储于系统 Keychain（`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`），完整支持 E-Hentai / ExHentai（`igneous`）、10 分组本地与云端收藏同步（支持批量移动与移除）以及基于 IP 的图片配额（Image Limits）状态展示。
- **智能离线下载队列**：用户主动触发的离线下载任务队列，支持暂停 / 恢复 / 取消 / 重试、并发数与请求延迟调节、**509 配额超限自动熔断保护**与离线存储空间配额上限管理。
- **CBZ 归档与 JSON 备份**：支持流式 CBZ / ZIP 导出、本地 CBZ 漫画包导入，以及完整的 JSON 书库备份与还原。
- **运行时中文标签翻译（`EhTagTranslation`）**：可选开启中文标签展示与中英双向搜索联想（输入中文标签自动生成标准 `namespace:"tag$"` 检索语法）。**安装包零内置任何词库**——开启后由设备在运行时直接从 [EhTagTranslation/Database](https://github.com/EhTagTranslation/Database)（`CC BY-NC-SA 3.0`）通过 jsDelivr / GitHub Releases 下载并缓存，每 3 天自动检查更新。
- **隐私优先设计**：内置 Face ID / Touch ID 应用锁、`scenePhase` 及 macOS 失焦后台隐私模糊（同时保护书库与阅读器）、敏感信息自动脱敏日志（`LogRedactor`），以及内置离线 **模拟模式（Mock Mode）** 供免登录安全体验。

<p align="center">
  <img src="docs/images/offline-sync-zh.svg" width="100%" alt="离线下载、云端同步与隐私优先架构" />
</p>

### 4 种界面语言原生支持
- 默认跟随系统语言，也可在 **设置 → 语言** 中随时切换并即时生效：
  - **English** · **简体中文** · **繁體中文** · **日本語**

---

## 系统要求

- **iPhone & iPad**：`iOS 18.0+` / `iPadOS 18.0+`
- **Mac**：`macOS 15.0（Sequoia）` 及以上（原生 `EhSwiftMac` 目标）
- **开发者编译**：macOS + **Xcode 16+**（`Swift 6.0`）
- **第三方依赖**：无（仅依赖 Apple 系统原生框架）

---

## 免费免电脑安装与自动续签（推荐，无需 Mac）

无需付费开发者账号，日常也不需要 Mac 或任何电脑。所有 iPhone / iPad（`iOS 18.0+`）用户均可使用 **SideStore + 自动续签** 免费安装、一键更新并在设备端自动续期 7 天免费签名：

<p align="center">
  <img src="docs/images/sideload-flow-zh.svg" width="100%" alt="免 Mac 免费安装与 7 天自动续签流程" />
</p>

### 通用软件源地址（兼容 SideStore / AltStore / LiveContainer / Feather）

```text
https://raw.githubusercontent.com/ArtoriaShu/EhSwift/main/apps.json
```

### 一次性配置步骤（约 5 分钟）

1. **安装本地回环 VPN（App Store 免费）**：在 App Store 安装 [**LocalDevVPN**](https://apps.apple.com/app/localdevvpn/id6755608044)，打开并连接一次以初始化本地回环 VPN 配置（纯本地回环，不走外网代理）。
2. **首次安装 SideStore（仅需一次电脑，支持 Windows / Linux / macOS）**：参考 [SideStore 官方文档](https://docs.sidestore.io) 使用跨平台安装器 **iloader** 连接手机，登录你自己的免费 Apple ID 一键安装 **SideStore**（自动配置配对文件，完成后即可拔线，日常不再需要电脑）。
3. **开启开发者权限**：前往手机 **设置 → 通用 → VPN 与设备管理** 信任你的 Apple ID 证书，并开启 **设置 → 隐私与安全性 → 开发者模式**。
4. **订阅软件源并安装 EhSwift**：打开 LocalDevVPN → 打开 SideStore → 在 **Sources（源）** 中添加上面的 `apps.json` 链接 → 一键安装 **EhSwift**。后续发布新版本时可直接在 SideStore 内一键升级。
5. **导入自动续签快捷指令（解决免费账号 7 天过期）**：
   - 使用 iPhone Safari 下载已签名的快捷指令文件：[**EhSwift-Auto-Refresh.shortcut**](https://raw.githubusercontent.com/ArtoriaShu/EhSwift/main/shortcuts/EhSwift-Auto-Refresh.shortcut)，点击文件即可直接添加到「快捷指令」App。
   - 打开导入的快捷指令检查：
     - 因每位用户的 SideStore 使用个人 Apple ID 签名，若其中 `SideStore` 步骤显示「未知操作」，删除该步并重新搜索添加 **SideStore → Refresh All Apps（刷新所有应用）** 即可。
     - **（可选）** 若你平时常驻 **Shadowrocket（小火箭）** 等代理软件，由于 iOS 同一时间仅允许 1 个活跃 VPN，可在快捷指令末尾按注释提示添加一步「Shadowrocket → 打开连接」，续签完成后自动恢复代理。
   - 打开 **快捷指令 → 自动化 → 创建个人自动化**，触发条件选择 **充电器（连接电源时）** 或 **特定时间**（如每天/每 3 天凌晨），设为 **立即运行**（关闭「运行前询问」），选择 `EhSwift-Auto-Refresh` 即可（仅在连接 Wi-Fi 时执行）。

> **提示**
> - 免费个人 Apple ID 最多同时激活 3 个侧载应用（`SideStore` + `EhSwift` 共占 2 个，且 `EhSwift` 仅消耗 1 个 App ID）。如需突破 3 应用上限，可搭配 **LiveContainer + SideStore** 使用。
> - 本仓库通过 GitHub Actions（`.github/workflows/release-ipa.yml`）在云端自动执行单元测试、构建无签名 `.ipa`、发布至 GitHub Releases 并自动更新 `apps.json`，发版与安装全程不依赖本地 Mac。

---

## 编译与运行（开发者）

### 1. 运行核心单元测试（`SwiftPM`）

```bash
cd Packages/ComicCore
swift test
```

可选：执行只读公开 Non-H 端到端冒烟测试：

```bash
cd Packages/ComicCore
EH_LIVE_SMOKE=1 swift test --filter EHLiveServiceTests.liveNonHReadOnlySmoke
```

### 2. 编译 iOS 模拟器或 macOS 原生版本（`xcodebuild`）

```bash
# iOS / iPadOS 模拟器
xcodebuild build \
  -project ios-comic-client.xcodeproj \
  -scheme ios-comic-client \
  -configuration Debug \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO

# macOS 原生客户端（macOS 15+）
xcodebuild build \
  -project ios-comic-client.xcodeproj \
  -scheme EhSwiftMac \
  -configuration Release
```

### 3. 通过 Xcode 安装到你的 iPhone / iPad

1. 使用 Xcode 打开 `ios-comic-client.xcodeproj`。
2. 选中 `ios-comic-client` Target → **Signing & Capabilities**。
3. 在 **Team** 中选择你的 Apple ID，并将 **Bundle Identifier** 修改为唯一标识（默认占位符为 `com.example.ehswift`）。
4. 连接已开启「开发者模式」的 iPhone / iPad，按 `⌘R` 编译安装；首次运行需在设备 **设置 → 通用 → VPN 与设备管理** 中信任开发者证书。

---

## 常用交互与快捷键

| 操作 | iOS / iPadOS 手势 | macOS 快捷键 |
| --- | --- | --- |
| 切换功能页（浏览 → 设置） | 底部标签栏 / iPad 侧边栏 | `⌘ 1` – `⌘ 6` |
| 刷新当前列表 | 下拉刷新 | `⌘ R` |
| 立即锁定会话（开启应用锁时） | 锁定按钮 / 切入后台 | `⇧ ⌘ L` |
| 下一页 / 上一页 | 点击热区或左右滑动 | `←` / `→` / `[` / `]` / `空格` / `⇧ 空格` |
| 跳转至首页 / 末页 | 底部进度滑条 | `Home` / `End` |
| 放大 / 缩小 / 重置缩放 | 双指捏合或双击画面 | `+` / `-` / `0` 或触控板捏合 |
| 显示 / 隐藏阅读器菜单（HUD） | 点击屏幕中央区域 | `H` |
| 重载当前页（`nl` 换源恢复） | HUD 重载按钮 | `R` |
| 退出阅读器 | 返回按钮 / 边缘右滑 | `Esc` |

---

## 项目目录结构

```text
EhSwift/
├── ios-comic-client.xcodeproj   # Xcode 工程（iOS/iPadOS + EhSwiftMac 目标与本地 ComicCore 包）
├── App/                         # 应用入口、AppStore 状态容器、AdaptiveRootView、macOS 菜单与图标资源
├── DesignSystem/                # 动效规范、触感反馈、自适应 Liquid Glass 材质、多语言与跨平台适配层
├── Features/
│   ├── Browse/                  # 多密度目录列表、频道切换、画廊卡片、首页自定义顺序与搜索联想
│   ├── Search/                  # 10 分类位掩码筛选、快捷搜索与以图搜本
│   ├── Detail/                  # 画廊详情、元数据检查器、预览图、评论、种子与统计
│   ├── Favorites/               # 10 分组本地与云端收藏、网格视图、批量移动与移除
│   ├── History/                 # 持久化阅读历史与一键续读
│   ├── Reader/                  # UIKit 组合布局阅读器（iOS/iPadOS）、MacComicReaderView（macOS）与 HUD
│   ├── Downloads/               # 离线下载队列、流式 CBZ 导入导出、空间配额与 509 熔断保护
│   ├── Account/                 # 模式切换、Keychain 会话、临时 WebView 登录、MyTags 与 IP 配额状态
│   └── Settings/                # 外观图标、语言切换、标签库同步、阅读默认项、应用锁与 JSON 备份
├── Packages/ComicCore/          # 本地 SwiftPM 核心包（模型、解析器、网络服务、缓存与单元测试）
├── shortcuts/                   # 已签名的 SideStore 自动续签快捷指令
├── scripts/                     # 软件源更新与快捷指令生成脚本
└── .github/workflows/           # GitHub Actions 云端 IPA 自动构建、发版与 apps.json 同步流水线
```

---

## 安全与合规说明

- **严格 HTTPS 与系统 ATS**：不包含任何 TLS 证书绕过、域前置、CAPTCHA/Cloudflare 反爬绕过或静默跳过内容警告的逻辑。
- **显式用户控制**：默认以离线模拟模式启动，由用户主动切换至实时模式，并通过可见的独立临时（`.nonPersistent()`）WebView 登录。
- **不内置第三方数据集**：中文标签翻译词库仅在运行时由用户设备直接从 `EhTagTranslation/DatabaseReleases` 下载。

---

## 致谢与开源协议

- **开源协议**：EhSwift 基于 **GNU General Public License v3.0（GPL-3.0）** 开源，完整条款见 [LICENSE](LICENSE)。
- **标签翻译数据**：可选运行时下载的中文标签翻译来源于 [EhTagTranslation/Database](https://github.com/EhTagTranslation/Database)，遵循 [CC BY-NC-SA 3.0](https://creativecommons.org/licenses/by-nc-sa/3.0/) 许可协议。
