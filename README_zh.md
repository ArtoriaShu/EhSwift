# EhSwift

[English](README.md) | **简体中文**

基于 **SwiftUI + UIKit（Swift 6）** 独立原生编写、**零第三方依赖**的 iPhone & iPad **E-Hentai / ExHentai** 阅读客户端。

---

## 核心功能

- **原生 iOS & iPadOS 交互体验**
  - 自适应导航架构：iPhone 使用 `TabView`，iPad 使用 `NavigationSplitView`；支持详细列表、紧凑网格、瀑布流三种目录密度与平滑的滚动迟滞导航栏显隐。
  - iOS 26+ 自动启用 Liquid Glass 材质，iOS 18–25 自动回退至 `.ultraThinMaterial`，并完整响应「降低透明度」与「减弱动态效果」无障碍设置。
- **浏览、榜单与高级搜索**
  - 支持首页（Front Page）、关注（Watched）、热门（Popular）及排行榜（Toplist，含时间维度与 `ptt` 数值分页）。
  - 10 分类位掩码筛选（长按可独选单一分类）、页数范围、最低评分、日期跳转、以图搜本、搜索历史、快捷搜索（Quick Search）保存及本地内容屏蔽规则（按标题 / 上传者 / 标签）。
- **UIKit 组合布局阅读器**
  - 基于 `UICollectionViewCompositionalLayout` + `UIScrollView` 双指缩放构建，支持从右向左（日漫）、从左向右、条漫垂直滚动及双页对开（RTL / LTR）。
  - 内置 `ImageIO` 降采样解码、有界内存/磁盘分页缓存、`nl` 失败重连换源、优先原图、自定义点击翻页区域、自动定时翻页、阅读器独立亮度与持久化阅读进度。
- **画廊详情、账号与云端同步**
  - 完整元数据检查器、预览缩略图雪碧图切片、标签投票、画廊评分、评论发布、种子列表与磁力链接、画廊统计、MyTags 及父子版本跳转。
  - 使用独立临时会话（`.nonPersistent()`）`WKWebView` 显式登录，凭据仅存储于系统 Keychain（`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`），支持 E-Hentai / ExHentai（`igneous`）、10 分组云端收藏同步及图片配额（Image Limits）查看。
- **离线下载、CBZ 与备份恢复**
  - 用户主动触发的离线下载队列，支持暂停 / 恢复 / 取消 / 重试、并发数与请求间隔调节、509 配额熔断保护、离线空间配额控制、CBZ/ZIP 导出与本地导入，以及 JSON 书库备份与还原。
- **运行时中文标签翻译（`EhTagTranslation`）**
  - 可选开启中文标签展示与中英双向搜索联想（输入中文标签即可生成标准 `namespace:"tag$"` 搜索语法）。
  - **不随安装包内置任何词库**：开启后由设备在运行时直接从 [EhTagTranslation/Database](https://github.com/EhTagTranslation/Database)（`CC BY-NC-SA 3.0`）通过 jsDelivr / GitHub Releases 下载并本地缓存，每 3 天自动检查更新。
- **隐私保护与多语言界面**
  - 内置 Face ID / Touch ID 应用锁、`scenePhase` 后台切换隐私模糊（同时覆盖书库与全屏阅读器）以及敏感信息自动脱敏日志（`LogRedactor`）。
  - 支持应用内实时切换语言：跟随系统、English、简体中文、繁體中文、日本語。
  - 默认提供离线 **模拟模式（Mock Mode）**，无需登录即可安全体验完整界面与交互。

---

## 项目结构

```text
EhSwift/
├── ios-comic-client.xcodeproj   # Xcode 工程（自动同步目录 + 本地 ComicCore 包）
├── App/                         # 应用入口、AppStore 状态容器、iPhone/iPad 自适应根视图
├── DesignSystem/                # 动效规范、触感反馈、自适应玻璃材质、流式标签布局
├── Features/
│   ├── Browse/                  # 多密度目录列表、数据源切换、画廊卡片、搜索联想
│   ├── Search/                  # 分类筛选面板、快捷搜索、以图搜本
│   ├── Detail/                  # 画廊详情、元数据检查器、预览图、评论、种子与统计
│   ├── Favorites/               # 10 分组本地与云端收藏、批量移动与移除
│   ├── History/                 # 持久化阅读历史与一键续读
│   ├── Reader/                  # UIKit 组合布局阅读器、缩放手势、HUD 与阅读设置
│   ├── Downloads/               # 离线下载队列、CBZ 导入导出、空间配额与 509 熔断
│   ├── Account/                 # 模式切换、Keychain 会话管理、WebView 登录、MyTags
│   └── Settings/                # 外观语言、标签库更新、阅读默认项、缓存、隐私锁与备份
└── Packages/ComicCore/          # 本地 SwiftPM 核心包（模型、解析器、网络服务、缓存与单元测试）
```

---

## 环境要求

- **macOS** + **Xcode 16+**（Swift 6）
- **最低系统版本**：`iOS 18.0+` / `iPadOS 18.0+`
- **第三方依赖**：无（仅依赖 Apple 系统原生框架）

---

## 免费免电脑安装与自动续签（推荐，无需 Mac）

无需付费开发者账号，日常也不需要 Mac 或任何电脑，所有 iPhone / iPad（`iOS 18.0+`）用户均可使用 **SideStore + 自动续签** 免费安装并接收版本更新：

### 软件源地址（兼容 SideStore / AltStore / LiveContainer / Feather）

```text
https://raw.githubusercontent.com/ArtoriaShu/EhSwift/main/apps.json
```

### 一次性配置步骤（约 5 分钟）

1. **安装本地回环 VPN（App Store 免费）**：在 iPhone / iPad 的 App Store 安装 [**LocalDevVPN**](https://apps.apple.com/app/localdevvpn/id6755608044)，打开一次并连接以初始化本地回环 VPN 配置（纯本地回环，不走外网代理）。
2. **首次安装 SideStore（仅需一次电脑，支持 Windows / Linux / macOS）**：参考 [SideStore 官方文档](https://docs.sidestore.io) 使用跨平台安装器 **iloader** 连接手机，登录你自己的免费 Apple ID，一键安装 **SideStore**（会自动配置好配对文件，完成后即可拔线，日常不再需要电脑）。
3. **开启开发者权限**：前往手机 **设置 → 通用 → VPN 与设备管理** 信任你的 Apple ID 证书，并开启 **设置 → 隐私与安全性 → 开发者模式**。
4. **订阅软件源并安装 EhSwift**：打开 LocalDevVPN → 打开 SideStore → 在 **Sources（源）** 中添加上面的 `apps.json` 链接 → 直接安装 **EhSwift**。以后本仓库发布新版本时，可直接在 SideStore 内一键更新。
5. **导入自动续签快捷指令（解决免费账号 7 天过期）**：
   - 用 iPhone Safari 点击下载已签名的快捷指令文件：[**EhSwift-Auto-Refresh.shortcut**](https://raw.githubusercontent.com/ArtoriaShu/EhSwift/main/shortcuts/EhSwift-Auto-Refresh.shortcut)，下载后点击文件即可直接添加到「快捷指令」App。
   - 打开导入的快捷指令检查：
     - 因为每位用户的 SideStore 使用自己的 Apple ID 签名，若其中 `SideStore` 那一步显示「未知操作」，删掉该步后搜索添加 **SideStore → Refresh All Apps（刷新所有应用）** 即可。
     - **（可选）** 如果你平时常驻 **Shadowrocket（小火箭）** 等代理软件，因 iOS 同一时间只能开 1 个 VPN，可在快捷指令末尾按注释提示加一步「Shadowrocket → 打开连接」，续签完自动恢复代理。
   - 打开 iOS **快捷指令 → 自动化 → 创建个人自动化**，触发条件选 **充电器（连接电源时）** 或 **特定时间**（如每天/每 3 天凌晨），设为 **立即运行**（关闭「运行前询问」），选择刚才导入的 `EhSwift-Auto-Refresh` 即可（仅在连接 Wi-Fi 时执行）。

> **提示**
> - 免费个人 Apple ID 最多同时激活 3 个侧载应用（`SideStore` + `EhSwift` 占用 2 个，且 `EhSwift` 仅消耗 1 个 App ID）。如需安装更多应用，可使用 **LiveContainer + SideStore** 组合突破 3 应用上限。
> - 本仓库通过 GitHub Actions（`.github/workflows/release-ipa.yml`）在云端自动构建无签名 `.ipa`、发布到 GitHub Releases 并自动更新 `apps.json`，发版与安装全程不依赖本机 Mac。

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

### 2. 编译 iOS 模拟器版本（`xcodebuild`）

```bash
xcodebuild build \
  -project ios-comic-client.xcodeproj \
  -scheme ios-comic-client \
  -configuration Debug \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO
```

### 3. 通过 Xcode 安装到你的 iPhone / iPad

1. 使用 Xcode 打开 `ios-comic-client.xcodeproj`。
2. 选中 `ios-comic-client` Target → **Signing & Capabilities**。
3. 在 **Team** 中选择你自己的 Apple ID 账号，并将 **Bundle Identifier** 修改为唯一标识（默认占位符为 `com.example.ehswift`）。
4. 连接已开启「开发者模式」的 iPhone / iPad，按 `⌘R` 编译安装；首次运行需在设备「设置 → 通用 → VPN 与设备管理」中信任开发者证书。

---

## 安全与合规说明

- **严格 HTTPS 与系统 ATS**：不包含任何 TLS 证书绕过、域前置、CAPTCHA/Cloudflare 反爬绕过或静默跳过内容警告的逻辑。
- **显式用户控制**：默认以离线模拟模式启动，由用户主动切换至实时模式，并通过可见的临时 WebView 登录。
- **不内置第三方数据集**：中文标签翻译词库仅在运行时由用户设备直接从 `EhTagTranslation/DatabaseReleases` 下载。

---

## 致谢与开源协议

- **开源协议**：[GNU General Public License v3.0](LICENSE)
- **标签翻译数据**：运行时下载的中文标签翻译来源于 [EhTagTranslation/Database](https://github.com/EhTagTranslation/Database)，遵循 [CC BY-NC-SA 3.0](https://creativecommons.org/licenses/by-nc-sa/3.0/) 许可协议。
