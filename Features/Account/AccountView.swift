import ComicCore
import SwiftUI

public struct AccountView: View {
    private static let supportedHosts: [String] = ["e-hentai.org", "exhentai.org"]

    @Bindable var store: AppStore

    @Namespace private var openedGalleryNamespace

    @State private var selectedHost: String = "e-hentai.org"
    @State private var username: String = ""
    @State private var memberID: String = ""
    @State private var passHash: String = ""
    @State private var igneous: String = ""
    @State private var validationError: String?
    @State private var manualValidationError: String?
    @State private var isSubmitting: Bool = false
    @State private var isSwitchingHost = false
    @State private var showWebSignInSheet: Bool = false
    @State private var showSignOutConfirmation: Bool = false
    @State private var isRefreshingLimits: Bool = false
    @State private var isResettingLimits: Bool = false
    @State private var showResetLimitsAlert: Bool = false
    @State private var imageLimitsError: String?
    @State private var showMyTagsSheet: Bool = false
    @State private var showSiteSettingsSheet: Bool = false
    @State private var showOpenGallerySheet: Bool = false
    @State private var openedDetailGallery: GallerySummary? = nil

    private var l10n: L10n { store.l10n }

    private var isSignedIn: Bool {
        if case .authorized = store.sessionStatus { return true }
        return false
    }

    public init(store: AppStore) {
        self.store = store
    }

    public var body: some View {
        Form {
            accountHeroSection

            if isSignedIn {
                imageLimitsSection
            }

            accountToolsSection
            manualSessionSection
            securityComplianceSection
        }
        .comicGroupedFormStyle()
        .navigationTitle(l10n.tabTitle(.account))
        .comicInlineNavigationTitle()
        .navigationDestination(item: $openedDetailGallery) { gallery in
            DetailView(store: store, gallery: gallery, heroNamespace: openedGalleryNamespace)
        }
        .sheet(isPresented: $showWebSignInSheet) {
            AccountWebSignInSheet(initialTargetHost: selectedHost, l10n: l10n) { webMemberID, webPassHash, webIgneous, chosenHost in
                guard showWebSignInSheet, !store.isAppLocked else { return }
                selectedHost = chosenHost
                saveSession(
                    memberID: webMemberID,
                    passHash: webPassHash,
                    igneous: webIgneous,
                    host: chosenHost,
                    errorMessage: $validationError
                )
            }
        }
        .sheet(isPresented: $showMyTagsSheet) {
            MyTagsManagerSheet(store: store)
        }
        .sheet(isPresented: $showSiteSettingsSheet) {
            SiteSettingsWebSheet(store: store)
        }
        .sheet(isPresented: $showOpenGallerySheet) {
            OpenGalleryByURLSheet(
                store: store,
                onOpenDetail: { gallery in
                    guard !store.isAppLocked else { return }
                    showOpenGallerySheet = false
                    store.selectedGallery = gallery
                    openedDetailGallery = gallery
                },
                onOpenReader: { gallery in
                    guard !store.isAppLocked else { return }
                    showOpenGallerySheet = false
                    store.openReader(for: gallery)
                }
            )
        }
        .alert(
            l10n.t(
                en: "Reset Image Viewing Limit?",
                zhHans: "确认重置图片浏览配额？",
                zhHant: "確認重置圖片瀏覽配額？",
                ja: "画像閲覧上限をリセットしますか？"
            ),
            isPresented: $showResetLimitsAlert
        ) {
            if let costGP = store.imageLimits?.resetCostGP {
                Button(
                    l10n.t(
                        en: "Reset Limit (\(costGP) GP)",
                        zhHans: "确认消耗 \(costGP) GP 重置",
                        zhHant: "確認消耗 \(costGP) GP 重置",
                        ja: "\(costGP) GP を消費してリセット"
                    ),
                    role: .destructive
                ) {
                    Task { await resetImageLimitsAction() }
                }
            }
            Button(l10n.cancel, role: .cancel) {}
        } message: {
            if let costGP = store.imageLimits?.resetCostGP {
                Text(
                    l10n.t(
                        en: "This will spend \(costGP) GP from your E-Hentai account to reset your image viewing usage to 0. This cannot be undone.",
                        zhHans: "此操作将从你的 E-Hentai 账号扣除 \(costGP) GP，将已用图片配额清零。该操作不可撤销。",
                        zhHant: "此操作將從你的 E-Hentai 帳號扣除 \(costGP) GP，將已用圖片配額歸零。此操作無法復原。",
                        ja: "E-Hentai アカウントから \(costGP) GP を消費し、画像の閲覧使用量をゼロに戻します。取り消すことはできません。"
                    )
                )
            }
        }
        .confirmationDialog(
            l10n.t(
                en: "Sign Out & Clear Credentials?",
                zhHans: "退出登录并清除凭据？",
                zhHant: "登出並清除憑據？",
                ja: "サインアウトして認証情報を消去しますか？"
            ),
            isPresented: $showSignOutConfirmation,
            titleVisibility: .visible
        ) {
            Button(
                l10n.t(en: "Sign Out", zhHans: "退出登录", zhHant: "登出", ja: "サインアウト"),
                role: .destructive
            ) {
                Task {
                    guard !store.isAppLocked else { return }
                    await store.signOut()
                    memberID = ""
                    passHash = ""
                    igneous = ""
                    validationError = nil
                    manualValidationError = nil
                    imageLimitsError = nil
                }
            }
            Button(l10n.cancel, role: .cancel) {}
        } message: {
            Text(
                ComicPlatform.isMacOS
                    ? l10n.t(
                        en: "All session cookies and tokens stored in macOS Keychain for this app will be permanently deleted. Public live browsing on e-hentai.org remains available.",
                        zhHans: "本应用存储在 macOS 钥匙串中的所有会话 Cookie 和令牌将被永久删除。e-hentai.org 公开浏览仍可正常使用。",
                        zhHant: "本應用程式儲存在 macOS 鑰匙圈中的所有連線 Cookie 與權杖將被永久刪除。e-hentai.org 公開瀏覽仍可正常使用。",
                        ja: "このアプリの macOS キーチェーンに保存されたすべてのセッション Cookie とトークンが完全に削除されます。e-hentai.org の公開閲覧は引き続き利用できます。"
                    )
                    : l10n.t(
                        en: "All session cookies and tokens stored in iOS Keychain for this app will be permanently deleted. Public live browsing on e-hentai.org remains available.",
                        zhHans: "本应用存储在 iOS 钥匙串中的所有会话 Cookie 和令牌将被永久删除。e-hentai.org 公开浏览仍可正常使用。",
                        zhHant: "本應用程式儲存在 iOS 鑰匙圈中的所有連線 Cookie 與權杖將被永久刪除。e-hentai.org 公開瀏覽仍可正常使用。",
                        ja: "このアプリの iOS Keychain に保存されたすべてのセッション Cookie とトークンが完全に削除されます。e-hentai.org の公開閲覧は引き続き利用できます。"
                    )
            )
        }
        .onChange(of: store.isAppLocked) { _, locked in
            guard locked else { return }
            showWebSignInSheet = false
            showSignOutConfirmation = false
            showResetLimitsAlert = false
            showMyTagsSheet = false
            showSiteSettingsSheet = false
            showOpenGallerySheet = false
        }
        .task {
            await store.refreshSessionStatus()
            syncHostFromSession()
            if isSignedIn && store.imageLimits == nil {
                await refreshImageLimitsAction()
            }
        }
    }

    private var accountHeroSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                if case .authorized(let user, _, let expiresAt) = store.sessionStatus {
                    HStack(alignment: .top, spacing: 12) {
                        accountIcon("checkmark.seal.fill", color: .green)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(user)
                                .font(.title3.weight(.semibold))
                                .accessibilityAddTraits(.isHeader)
                            Text(store.activeLiveHostLabel)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.accentColor.opacity(0.12), in: Capsule())
                            Text(expirationLabel(for: expiresAt))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }

                    hostPicker(
                        title: l10n.t(en: "Active Site", zhHans: "当前站点", zhHant: "目前站點", ja: "利用サイト"),
                        selection: Binding(get: { store.activeLiveHost }, set: { switchHost($0) })
                    )
                    signOutButton
                        .buttonStyle(.borderedProminent)
                        .tint(.red)

                    browserSignInButton
                        .buttonStyle(.borderless)
                } else {
                    HStack(alignment: .top, spacing: 12) {
                        accountIcon("person.crop.circle.badge.plus", color: .accentColor)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(l10n.t(en: "Sign in to E-Hentai / ExHentai", zhHans: "登录 E-Hentai / ExHentai", zhHant: "登入 E-Hentai / ExHentai", ja: "E-Hentai / ExHentai にサインイン"))
                                .font(.title3.weight(.semibold))
                                .accessibilityAddTraits(.isHeader)
                            Text(l10n.t(
                                en: "Sign in to access ExHentai, cloud favorites, higher image limits, and the Watched feed.",
                                zhHans: "登录后可访问 ExHentai、使用云端收藏和更高的图片配额，并查看关注动态。",
                                zhHant: "登入後可存取 ExHentai、使用雲端收藏與更高的圖片配額，並查看關注動態。",
                                ja: "サインインすると ExHentai、クラウドのお気に入り、画像閲覧上限の引き上げ、ウォッチフィードを利用できます。"
                            ))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    if case .expired = store.sessionStatus {
                        Label(
                            l10n.t(en: "Your session expired. Sign in again to reconnect.", zhHans: "登录会话已过期，请重新登录。", zhHant: "登入連線已過期，請重新登入。", ja: "セッションの有効期限が切れました。再度サインインしてください。"),
                            systemImage: "exclamationmark.circle"
                        )
                        .font(.footnote)
                        .foregroundStyle(.orange)
                    }

                    hostPicker(
                        title: l10n.t(en: "Target Site", zhHans: "目标站点", zhHant: "目標站點", ja: "対象サイト"),
                        selection: $selectedHost
                    )
                    browserSignInButton
                        .buttonStyle(.borderedProminent)

                    if case .expired = store.sessionStatus {
                        signOutButton
                            .buttonStyle(.bordered)
                            .tint(.red)
                    }
                }

                if isSubmitting || isSwitchingHost {
                    ProgressView()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                }

                if let validationError {
                    Label(LogRedactor.redact(validationError), systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
            .controlSize(.large)
            .disabled(store.isAppLocked || isSubmitting || isSwitchingHost)
            .padding(.vertical, 6)
        }
    }

    private func accountIcon(_ systemImage: String, color: Color) -> some View {
        Image(systemName: systemImage)
            .font(.title2.weight(.semibold))
            .foregroundStyle(color)
            .frame(width: 42, height: 42)
            .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
            .accessibilityHidden(true)
    }

    private func expirationLabel(for expiresAt: Date?) -> String {
        if let expiresAt {
            let date = expiresAt.formatted(date: .abbreviated, time: .shortened)
            return l10n.t(en: "Expires \(date)", zhHans: "有效期至 \(date)", zhHant: "有效期限至 \(date)", ja: "有効期限 \(date)")
        }
        return l10n.t(en: "Expiration date unavailable", zhHans: "暂无有效期信息", zhHant: "暫無有效期限資訊", ja: "有効期限は不明です")
    }

    private func hostPicker(title: String, selection: Binding<String>) -> some View {
        Picker(title, selection: selection) {
            Text("E-Hentai").tag("e-hentai.org")
            Text("ExHentai").tag("exhentai.org")
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityLabel(title)
    }

    private var browserSignInButton: some View {
        Button {
            guard !store.isAppLocked else { return }
            ComicHaptics.selection()
            validationError = nil
            showWebSignInSheet = true
        } label: {
            Label(
                isSignedIn
                    ? l10n.t(en: "Sign In Again", zhHans: "重新登录", zhHant: "重新登入", ja: "再サインイン")
                    : l10n.t(en: "Sign In with Browser", zhHans: "使用浏览器登录", zhHant: "使用瀏覽器登入", ja: "ブラウザでサインイン"),
                systemImage: "safari"
            )
            .fontWeight(.semibold)
            .frame(maxWidth: .infinity)
        }
    }

    private var signOutButton: some View {
        Button(role: .destructive) {
            guard !store.isAppLocked else { return }
            showSignOutConfirmation = true
        } label: {
            Label(
                l10n.t(en: "Sign Out", zhHans: "退出登录", zhHant: "登出", ja: "サインアウト"),
                systemImage: "rectangle.portrait.and.arrow.right"
            )
            .fontWeight(.semibold)
            .frame(maxWidth: .infinity)
        }
    }

    private func switchHost(_ host: String) {
        guard host != store.activeLiveHost, !store.isAppLocked, !isSwitchingHost else { return }
        ComicHaptics.selection()
        validationError = nil
        isSwitchingHost = true
        Task {
            defer { isSwitchingHost = false }
            guard !store.isAppLocked else { return }
            let error = await store.switchLiveHost(host)
            guard !store.isAppLocked else { return }
            if let error {
                validationError = error
                ComicHaptics.warning()
            } else {
                selectedHost = host
                await refreshImageLimitsAction()
            }
        }
    }

    // MARK: - Image Viewing Limits & Balances (home.php)

    private var imageLimitsSection: some View {
        Section {
            if let limits = store.imageLimits {
                VStack(alignment: .leading, spacing: 10) {
                    imageQuotaUsage(limits)

                    if let gp = limits.currentGP, !gp.isEmpty || (limits.currentCredits?.isEmpty == false) {
                        HStack(spacing: 10) {
                            if !gp.isEmpty {
                                Label(gp, systemImage: "bolt.circle.fill")
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(.orange)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.orange.opacity(0.14), in: Capsule())
                            }
                            if let credits = limits.currentCredits, !credits.isEmpty {
                                Label(credits, systemImage: "bitcoinsign.circle.fill")
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(.blue)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.blue.opacity(0.14), in: Capsule())
                            }
                            Spacer(minLength: 0)
                        }
                    } else if let credits = limits.currentCredits, !credits.isEmpty {
                        HStack(spacing: 10) {
                            Label(credits, systemImage: "bitcoinsign.circle.fill")
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.blue)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.blue.opacity(0.14), in: Capsule())
                            Spacer(minLength: 0)
                        }
                    }

                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        if let costGP = limits.resetCostGP {
                            Text(
                                l10n.t(
                                    en: "Reset Cost: \(costGP) GP",
                                    zhHans: "重置费用：\(costGP) GP",
                                    zhHant: "重置費用：\(costGP) GP",
                                    ja: "リセット費用: \(costGP) GP"
                                )
                            )
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Text(
                            l10n.t(
                                en: "Updated \(limits.fetchedAt.formatted(date: .omitted, time: .shortened))",
                                zhHans: "更新于 \(limits.fetchedAt.formatted(date: .omitted, time: .shortened))",
                                zhHant: "更新於 \(limits.fetchedAt.formatted(date: .omitted, time: .shortened))",
                                ja: "更新: \(limits.fetchedAt.formatted(date: .omitted, time: .shortened))"
                            )
                        )
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    }
                }
                .padding(.vertical, 4)
            } else if isRefreshingLimits {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text(
                        l10n.t(
                            en: "Fetching image viewing limits…",
                            zhHans: "正在获取图片配额…",
                            zhHant: "正在取得圖片配額…",
                            ja: "画像閲覧上限を取得中…"
                        )
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            } else if imageLimitsError == nil {
                Text(
                    l10n.t(
                        en: "Quota details have not been loaded yet. Tap Refresh Quota to query your current image viewing limits.",
                        zhHans: "尚未加载图片配额信息，点击下方“刷新配额”以查询当前使用情况。",
                        zhHant: "尚未載入圖片配額資訊，點擊下方「重新整理配額」以查詢目前使用情況。",
                        ja: "画像閲覧上限はまだ読み込まれていません。「配額を更新」をタップして現在の利用状況を取得してください。"
                    )
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.vertical, 2)
            }

            if let imageLimitsError {
                Label(LogRedactor.redact(imageLimitsError), systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }

            Button {
                ComicHaptics.selection()
                Task { await refreshImageLimitsAction() }
            } label: {
                HStack {
                    if isRefreshingLimits {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label(
                            l10n.t(
                                en: "Refresh Quota",
                                zhHans: "刷新配额",
                                zhHant: "重新整理配額",
                                ja: "配額を更新"
                            ),
                            systemImage: "arrow.clockwise"
                        )
                    }
                    Spacer()
                }
            }
            .disabled(isRefreshingLimits || isResettingLimits)

            if let costGP = store.imageLimits?.resetCostGP {
                Button(role: .destructive) {
                    ComicHaptics.warning()
                    showResetLimitsAlert = true
                } label: {
                    HStack {
                        if isResettingLimits {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Label(
                                l10n.t(
                                    en: "Reset Image Limit (\(costGP) GP)",
                                    zhHans: "重置图片配额 (\(costGP) GP)",
                                    zhHant: "重置圖片配額 (\(costGP) GP)",
                                    ja: "画像閲覧上限をリセット (\(costGP) GP)"
                                ),
                                systemImage: "arrow.counterclockwise.circle"
                            )
                        }
                        Spacer()
                    }
                }
                .disabled(isResettingLimits || isRefreshingLimits)
            }
        } header: {
            Text(l10n.imageLimitsTitle)
        } footer: {
            Text(
                l10n.t(
                    en: "Quota and balances from home.php. Resetting your image limit always requires explicit confirmation showing the exact GP cost.",
                    zhHans: "来自 home.php 的配额与余额状态。重置图片配额前必须经过二次确认并明确展示所需消耗的 GP。",
                    zhHant: "來自 home.php 的配額與餘額狀態。重置圖片配額前必須經過二次確認並明確顯示所需消耗的 GP。",
                    ja: "home.php から取得した上限と残高です。リセット実行前には消費 GP を明示した確認ダイアログが表示されます。"
                )
            )
        }
    }

    @ViewBuilder
    private func imageQuotaUsage(_ limits: ImageLimitsInfo) -> some View {
        if let currentUsage = limits.currentUsage, let maxLimit = limits.maxLimit {
            HStack(alignment: .firstTextBaseline) {
                Label(
                    l10n.t(en: "Used Quota", zhHans: "已用配额", zhHant: "已用配額", ja: "使用済み上限"),
                    systemImage: "photo.stack"
                )
                .font(.subheadline.weight(.semibold))

                Spacer()

                Text("\(currentUsage) / \(maxLimit)")
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(imageLimitsTintColor(for: limits.usageFraction))
            }

            ProgressView(value: limits.usageFraction)
                .tint(imageLimitsTintColor(for: limits.usageFraction))
        } else if let ipStatus = limits.ipStatus {
            Label {
                switch ipStatus {
                case .normal:
                    Text(l10n.t(
                        en: "IP-based quota. No resolution restriction.",
                        zhHans: "配额按 IP 计算。当前分辨率未受限。",
                        zhHant: "配額按 IP 計算。目前解析度未受限。",
                        ja: "IP ベースの上限。解像度の制限はありません。"
                    ))
                case .reducedResolution:
                    Text(l10n.t(
                        en: "IP-based quota. Only lower-resolution images are available.",
                        zhHans: "配额按 IP 计算。当前只能查看低分辨率图片。",
                        zhHant: "配額按 IP 計算。目前只能檢視低解析度圖片。",
                        ja: "IP ベースの上限。低解像度の画像のみ表示できます。"
                    ))
                }
            } icon: {
                Image(systemName: "photo.stack")
            }
            .font(.subheadline)
        }
    }

    // MARK: - Account Tools & Utilities (My Tags, uconfig.php, Open by URL/GID)

    private var accountToolsSection: some View {
        Section {
            if isSignedIn {
                Button {
                    ComicHaptics.selection()
                    showMyTagsSheet = true
                } label: {
                    Label(
                        l10n.t(
                            en: "My Tags Manager",
                            zhHans: "我的标签管理 (My Tags)",
                            zhHant: "我的標籤管理 (My Tags)",
                            ja: "マイタグ管理 (My Tags)"
                        ),
                        systemImage: "tag.fill"
                    )
                }

                Button {
                    ComicHaptics.selection()
                    showSiteSettingsSheet = true
                } label: {
                    Label(
                        l10n.t(
                            en: "Site Settings (uconfig.php)",
                            zhHans: "站点偏好设置 (uconfig.php)",
                            zhHant: "站點偏好設定 (uconfig.php)",
                            ja: "サイト設定 (uconfig.php)"
                        ),
                        systemImage: "gearshape.2"
                    )
                }
            }

            Button {
                ComicHaptics.selection()
                showOpenGallerySheet = true
            } label: {
                Label(
                    l10n.t(
                        en: "Open Gallery by URL / GID",
                        zhHans: "通过链接或 GID 打开画廊",
                        zhHant: "透過連結或 GID 開啟畫廊",
                        ja: "URL / GID からギャラリーを開く"
                    ),
                    systemImage: "link"
                )
            }
        } header: {
            Text(
                l10n.t(
                    en: "Tools & Site Preferences",
                    zhHans: "账号工具与站点偏好",
                    zhHant: "帳號工具與站點偏好",
                    ja: "ツールとサイト設定"
                )
            )
        }
    }

    private func imageLimitsTintColor(for fraction: Double) -> Color {
        if fraction >= 0.90 { return .red }
        if fraction >= 0.75 { return .orange }
        return .accentColor
    }

    private func refreshImageLimitsAction() async {
        guard !isRefreshingLimits else { return }
        isRefreshingLimits = true
        imageLimitsError = nil
        let err = await store.refreshImageLimits()
        isRefreshingLimits = false
        if let err {
            imageLimitsError = LogRedactor.redact(err)
            ComicHaptics.warning()
        }
    }

    private func resetImageLimitsAction() async {
        guard !store.isAppLocked, !isResettingLimits, store.imageLimits?.resetCostGP != nil else { return }
        isResettingLimits = true
        imageLimitsError = nil
        let err = await store.resetImageLimitsConfirmed()
        isResettingLimits = false
        if let err {
            imageLimitsError = LogRedactor.redact(err)
            ComicHaptics.warning()
        }
    }

    // MARK: - Manual Session Cookie Entry (Zero Clipboard Auto-Read)

    private var manualSessionSection: some View {
        Section {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 12) {
                    hostPicker(
                        title: l10n.t(en: "Target Site", zhHans: "目标站点", zhHant: "目標站點", ja: "対象サイト"),
                        selection: $selectedHost
                    )

                    VStack(alignment: .leading, spacing: 4) {
                        Text(
                            l10n.t(
                                en: "Display Label (Optional)",
                                zhHans: "显示名称（可选）",
                                zhHant: "顯示名稱（選填）",
                                ja: "表示ラベル（任意）"
                            )
                        )
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        TextField(
                            l10n.t(en: "e.g. Personal Account", zhHans: "例如：个人账号", zhHant: "例如：個人帳號", ja: "例: 個人アカウント"),
                            text: $username
                        )
                        .textContentType(.username)
                        .comicDisableAutocapitalization()
                        .autocorrectionDisabled()
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("ipb_member_id")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        SecureField(
                            l10n.t(en: "Enter ipb_member_id manually", zhHans: "手动输入 ipb_member_id", zhHant: "手動輸入 ipb_member_id", ja: "ipb_member_id を手動入力"),
                            text: $memberID
                        )
                        .comicDisableAutocapitalization()
                        .autocorrectionDisabled()
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("ipb_pass_hash")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        SecureField(
                            l10n.t(en: "Enter ipb_pass_hash manually", zhHans: "手动输入 ipb_pass_hash", zhHant: "手動輸入 ipb_pass_hash", ja: "ipb_pass_hash を手動入力"),
                            text: $passHash
                        )
                        .comicDisableAutocapitalization()
                        .autocorrectionDisabled()
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(
                            l10n.t(
                                en: "igneous (Optional)",
                                zhHans: "igneous（可选）",
                                zhHant: "igneous（選填）",
                                ja: "igneous（任意）"
                            )
                        )
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        SecureField(
                            l10n.t(en: "Optional igneous cookie", zhHans: "可选的 igneous Cookie", zhHant: "選填的 igneous Cookie", ja: "任意の igneous Cookie"),
                            text: $igneous
                        )
                        .comicDisableAutocapitalization()
                        .autocorrectionDisabled()
                    }

                    if let manualValidationError {
                        Text(LogRedactor.redact(manualValidationError))
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }

                    Button {
                        submitManualSession()
                    } label: {
                        HStack {
                            Spacer()
                            if isSubmitting {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Label(
                                    l10n.t(
                                        en: "Save Session to Keychain",
                                        zhHans: "保存会话至钥匙串",
                                        zhHant: "儲存連線至鑰匙圈",
                                        ja: "セッションを Keychain に保存"
                                    ),
                                    systemImage: "key.fill"
                                )
                                .fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(isSubmitting || trimmedManualInputIsIncomplete)

                    Text(
                        ComicPlatform.isMacOS
                            ? l10n.t(
                                en: "Enter cookies explicitly via keyboard or paste action. Values are stored exclusively in macOS Keychain, never logged, never injected with nw=1, and never read automatically from the clipboard.",
                                zhHans: "请通过键盘输入或主动粘贴填入 Cookie。凭据仅存储于 macOS 钥匙串，绝不记录日志、绝不注入 nw=1，也绝不自动读取剪贴板。",
                                zhHant: "請透過鍵盤輸入或主動貼上填入 Cookie。憑據僅儲存於 macOS 鑰匙圈，絕不記錄日誌、絕不注入 nw=1，也絕不自動讀取剪貼簿。",
                                ja: "Cookie はキーボード入力または手動ペーストで入力してください。値は macOS キーチェーンのみに保存され、ログ出力・nw=1 注入・クリップボード自動読み取りは一切行いません。"
                            )
                            : l10n.t(
                                en: "Enter cookies explicitly via keyboard or paste action. Values are stored exclusively in iOS Keychain, never logged, never injected with nw=1, and never read automatically from the clipboard.",
                                zhHans: "请通过键盘输入或主动粘贴填入 Cookie。凭据仅存储于 iOS 钥匙串，绝不记录日志、绝不注入 nw=1，也绝不自动读取剪贴板。",
                                zhHant: "請透過鍵盤輸入或主動貼上填入 Cookie。憑據僅儲存於 iOS 鑰匙圈，絕不記錄日誌、絕不注入 nw=1，也絕不自動讀取剪貼簿。",
                                ja: "Cookie はキーボード入力または手動ペーストで入力してください。値は iOS Keychain のみに保存され、ログ出力・nw=1 注入・クリップボード自動読み取りは一切行いません。"
                            )
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
                #if os(macOS)
                .textFieldStyle(.roundedBorder)
                #endif
                .padding(.vertical, 8)
            } label: {
                Label(
                    l10n.t(en: "Manual Cookie Sign-In (Advanced)", zhHans: "手动 Cookie 登录（高级）", zhHant: "手動 Cookie 登入（進階）", ja: "Cookie で手動サインイン（詳細）"),
                    systemImage: "key"
                )
            }
            .disabled(store.isAppLocked || isSwitchingHost)
        }
    }

    private var trimmedManualInputIsIncomplete: Bool {
        memberID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || passHash.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func syncHostFromSession() {
        let host = store.activeLiveHost
        if Self.supportedHosts.contains(host) {
            selectedHost = host
        }
    }

    private func submitManualSession() {
        let submittedIgneous = igneous.trimmingCharacters(in: .whitespacesAndNewlines)
        saveSession(
            memberID: memberID,
            passHash: passHash,
            igneous: submittedIgneous.isEmpty ? nil : submittedIgneous,
            host: selectedHost,
            errorMessage: $manualValidationError
        )
    }

    private func saveSession(
        memberID: String,
        passHash: String,
        igneous: String?,
        host: String,
        errorMessage: Binding<String?>
    ) {
        guard !store.isAppLocked, !isSubmitting, !isSwitchingHost else { return }
        isSubmitting = true
        validationError = nil
        manualValidationError = nil
        let submittedUsername = username

        Task {
            defer { isSubmitting = false }
            guard !store.isAppLocked else { return }
            let error = await store.saveLiveEHSession(
                memberID: memberID,
                passHash: passHash,
                igneous: igneous,
                username: submittedUsername,
                host: host
            )
            guard !store.isAppLocked else { return }
            if let error {
                errorMessage.wrappedValue = error
                ComicHaptics.warning()
            } else {
                self.memberID = ""
                self.passHash = ""
                self.igneous = ""
                ComicHaptics.success()
                await refreshImageLimitsAction()
            }
        }
    }

    // MARK: - Explicit Security Compliance Card

    private var securityComplianceSection: some View {
        Section {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 10) {
                    ComplianceRow(
                        icon: "lock.shield",
                        title: l10n.t(en: "Strict System TLS / ATS", zhHans: "严格系统 TLS / ATS", zhHant: "嚴格系統 TLS / ATS", ja: "厳格なシステム TLS / ATS"),
                        detail: l10n.t(
                            en: "HTTPS-only transport with TLS 1.2+ system certificate validation. No custom DNS/DoH, domain fronting, or trust overrides.",
                            zhHans: "仅使用 HTTPS 并遵循系统 TLS 1.2+ 证书校验，无自定义 DNS/DoH、域前置或证书信任绕过。",
                            zhHant: "僅使用 HTTPS 並遵循系統 TLS 1.2+ 憑證驗證，無自訂 DNS/DoH、域前置或憑證信任繞過。",
                            ja: "TLS 1.2+ システム証明書検証を備えた HTTPS 専用通信。独自 DNS/DoH やドメインフロンティングは行いません。"
                        )
                    )
                    ComplianceRow(
                        icon: "key.horizontal.fill",
                        title: l10n.t(en: "Keychain-Only Secret Storage", zhHans: "仅限钥匙串存储凭据", zhHant: "僅限鑰匙圈儲存憑據", ja: "Keychain 専用シークレット保存"),
                        detail: ComicPlatform.isMacOS
                            ? l10n.t(
                                en: "Session tokens use macOS Keychain and are never stored in UserDefaults, SQLite, or plaintext files.",
                                zhHans: "会话令牌仅保存在 macOS 钥匙串，绝不存入 UserDefaults、SQLite 或明文文件。",
                                zhHant: "連線權杖僅儲存在 macOS 鑰匙圈，絕不存入 UserDefaults、SQLite 或明文檔案。",
                                ja: "セッショントークンは macOS キーチェーンのみに保存され、UserDefaults や SQLite、平文ファイルには保存されません。"
                            )
                            : l10n.t(
                                en: "Session tokens use iOS Keychain (WhenUnlockedThisDeviceOnly) and are never stored in UserDefaults, SQLite, or plaintext files.",
                                zhHans: "会话令牌仅保存在 iOS 钥匙串 (WhenUnlockedThisDeviceOnly)，绝不存入 UserDefaults、SQLite 或明文文件。",
                                zhHant: "連線權杖僅儲存在 iOS 鑰匙圈 (WhenUnlockedThisDeviceOnly)，絕不存入 UserDefaults、SQLite 或明文檔案。",
                                ja: "セッショントークンは iOS Keychain のみに保存され、UserDefaults や SQLite、平文ファイルには保存されません。"
                            )
                    )
                    ComplianceRow(
                        icon: "hand.raised.fill",
                        title: l10n.t(en: "No Anti-Bot or CAPTCHA Bypass", zhHans: "无反爬或验证码绕过", zhHant: "無反爬或驗證碼繞過", ja: "ボット対策・CAPTCHA 回避なし"),
                        detail: l10n.t(
                            en: "Never runs hidden WebViews, spoofed user agents, or automated Cloudflare/CAPTCHA bypasses.",
                            zhHans: "绝不运行隐藏 WebView、伪造 User-Agent 或自动绕过 Cloudflare / 验证码。",
                            zhHant: "絕不執行隱藏 WebView、偽造 User-Agent 或自動繞過 Cloudflare / 驗證碼。",
                            ja: "非表示 WebView、UA 偽装、自動 Cloudflare / CAPTCHA 回避は一切行いません。"
                        )
                    )
                    ComplianceRow(
                        icon: "nosign",
                        title: l10n.t(en: "No Content-Warning Injection", zhHans: "无内容警告 Cookie 注入", zhHant: "無內容警告 Cookie 注入", ja: "コンテンツ警告 Cookie 注入なし"),
                        detail: l10n.t(
                            en: "Never silently injects nw=1 or overrides site-enforced content gates.",
                            zhHans: "绝不静默注入 nw=1，也绝不绕过站点强制的内容确认门槛。",
                            zhHant: "絕不靜默注入 nw=1，也絕不繞過站點強制之內容確認門檻。",
                            ja: "nw=1 を暗黙的に注入したり、サイトのコンテンツ制限を上書きしたりしません。"
                        )
                    )
                    ComplianceRow(
                        icon: "doc.on.clipboard",
                        title: l10n.t(en: "No Clipboard Sniffing or Log Leaks", zhHans: "无剪贴板窥探或日志泄露", zhHant: "無剪貼簿窺探或日誌洩漏", ja: "クリップボード監視・ログ漏洩なし"),
                        detail: l10n.t(
                            en: "Never inspects the system clipboard automatically. All diagnostic strings pass through LogRedactor to strip tokens, cookies, and emails.",
                            zhHans: "绝不自动读取系统剪贴板。所有诊断文本均经过 LogRedactor 脱敏以清除令牌、Cookie 与邮箱。",
                            zhHant: "絕不自動讀取系統剪貼簿。所有診斷文字皆經過 LogRedactor 去敏化以清除權杖、Cookie 與電子郵件。",
                            ja: "クリップボードを自動参照しません。すべての診断文字列は LogRedactor でトークン・Cookie・メールを伏せ字化します。"
                        )
                    )
                }
                .padding(.vertical, 8)
            } label: {
                Label(
                    l10n.t(
                        en: "Security & Compliance Guarantees",
                        zhHans: "安全与合规保障",
                        zhHant: "安全與合規保障",
                        ja: "セキュリティとコンプライアンス保証"
                    ),
                    systemImage: "lock.shield"
                )
            }
        }
    }
}

private struct ComplianceRow: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(.tint)
                .frame(width: 24, alignment: .center)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - My Tags Manager Sheet (Watched / Hidden Tags & Tag Sets)

private struct MyTagsManagerSheet: View {
    @Bindable var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTagSetNo: Int = 1
    @State private var pageData: MyTagsPageData? = nil
    @State private var isLoading: Bool = false
    @State private var isMutating: Bool = false
    @State private var errorMessage: String? = nil

    @State private var newTagText: String = ""
    @State private var newTagMode: Int = 0 // 0 = Watched, 1 = Hidden
    @State private var newTagWeight: Int = 10

    private var l10n: L10n { store.l10n }

    var body: some View {
        ComicSheetContainer(
            title: l10n.t(en: "My Tags", zhHans: "我的标签", zhHant: "我的標籤", ja: "マイタグ")
        ) {
            Form {
                if let pageData, pageData.tagSets.count > 1 {
                    Section(l10n.t(en: "Tag Set", zhHans: "标签组", zhHant: "標籤組", ja: "タグセット")) {
                        Picker(
                            l10n.t(en: "Active Tag Set", zhHans: "当前标签组", zhHant: "目前標籤組", ja: "アクティブなタグセット"),
                            selection: $selectedTagSetNo
                        ) {
                            ForEach(pageData.tagSets) { set in
                                Text("\(set.number). \(set.name)").tag(set.number)
                            }
                        }
                        .onChange(of: selectedTagSetNo) { _, newSet in
                            Task { await loadTags(tagSetNo: newSet) }
                        }
                    }
                }

                Section(
                    l10n.t(en: "Add Watched / Hidden Tag", zhHans: "添加关注或隐藏标签", zhHant: "新增關注或隱藏標籤", ja: "ウォッチ / 非表示タグを追加")
                ) {
                    TextField(
                        l10n.t(en: "e.g. female:glasses or parody:blue archive", zhHans: "例如：female:glasses 或 parody:blue archive", zhHant: "例如：female:glasses 或 parody:blue archive", ja: "例: female:glasses または parody:blue archive"),
                        text: $newTagText
                    )
                    .comicDisableAutocapitalization()
                    .autocorrectionDisabled()
                    #if os(macOS)
                    .textFieldStyle(.roundedBorder)
                    #endif

                    Picker(
                        l10n.t(en: "Action", zhHans: "规则类型", zhHant: "規則類型", ja: "動作"),
                        selection: $newTagMode
                    ) {
                        Text(l10n.t(en: "Watched", zhHans: "关注 (Watched)", zhHant: "關注 (Watched)", ja: "ウォッチ")).tag(0)
                        Text(l10n.t(en: "Hidden", zhHans: "隐藏 (Hidden)", zhHant: "隱藏 (Hidden)", ja: "非表示")).tag(1)
                    }
                    .pickerStyle(.segmented)

                    Stepper(value: $newTagWeight, in: -99...99) {
                        LabeledContent(
                            l10n.t(en: "Tag Weight", zhHans: "标签权重", zhHant: "標籤權重", ja: "タグの重み"),
                            value: newTagWeight >= 0 ? "+\(newTagWeight)" : "\(newTagWeight)"
                        )
                        .font(.subheadline.monospacedDigit())
                    }

                    Button {
                        Task { await addNewTag() }
                    } label: {
                        HStack {
                            Spacer()
                            if isMutating {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Label(
                                    l10n.t(en: "Add Tag", zhHans: "添加到我的标签", zhHant: "新增至我的標籤", ja: "タグを追加"),
                                    systemImage: "plus.circle.fill"
                                )
                                .fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(isMutating || newTagText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if let errorMessage {
                    Section {
                        Label(LogRedactor.redact(errorMessage), systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    if isLoading && pageData == nil {
                        HStack(spacing: 10) {
                            ProgressView()
                                .controlSize(.small)
                            Text(l10n.t(en: "Loading My Tags…", zhHans: "正在加载我的标签…", zhHant: "正在載入我的標籤…", ja: "マイタグを読み込み中…"))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    } else if let entries = pageData?.entries, !entries.isEmpty {
                        ForEach(entries) { entry in
                            HStack(spacing: 10) {
                                if let hex = entry.colorHex, !hex.isEmpty {
                                    Circle()
                                        .fill(Color(hexString: hex))
                                        .frame(width: 10, height: 10)
                                }

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(displayMyTag(entry.tag))
                                        .font(.subheadline.weight(.medium))
                                    if displayMyTag(entry.tag) != entry.tag {
                                        Text(entry.tag)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }

                                Spacer()

                                if entry.isWatched {
                                    Label(
                                        l10n.t(en: "Watched", zhHans: "关注", zhHant: "關注", ja: "ウォッチ"),
                                        systemImage: "eye.fill"
                                    )
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.green)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.green.opacity(0.14), in: Capsule())
                                }
                                if entry.isHidden {
                                    Label(
                                        l10n.t(en: "Hidden", zhHans: "隐藏", zhHant: "隱藏", ja: "非表示"),
                                        systemImage: "eye.slash.fill"
                                    )
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.red)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.red.opacity(0.14), in: Capsule())
                                }

                                Text(entry.weight >= 0 ? "+\(entry.weight)" : "\(entry.weight)")
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(.secondary)

                                Button(role: .destructive) {
                                    Task { await deleteTag(tagID: entry.tagID) }
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.subheadline)
                                }
                                .buttonStyle(.borderless)
                                .disabled(isMutating)
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    Task { await deleteTag(tagID: entry.tagID) }
                                } label: {
                                    Label(l10n.t(en: "Delete", zhHans: "删除", zhHant: "刪除", ja: "削除"), systemImage: "trash")
                                }
                            }
                        }
                    } else {
                        Text(
                            l10n.t(
                                en: "No tags configured in this tag set yet.",
                                zhHans: "当前标签组尚未配置任何标签。",
                                zhHant: "目前標籤組尚未設定任何標籤。",
                                ja: "このタグセットにはまだタグが登録されていません。"
                            )
                        )
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    }
                } header: {
                    Text(
                        l10n.t(
                            en: "Configured Tags (\(pageData?.entries.count ?? 0))",
                            zhHans: "已配置标签 (\(pageData?.entries.count ?? 0))",
                            zhHant: "已設定標籤 (\(pageData?.entries.count ?? 0))",
                            ja: "登録済みタグ (\(pageData?.entries.count ?? 0))"
                        )
                    )
                }
            }
            .comicGroupedFormStyle()
        } leadingFooter: {
            Button {
                Task { await loadTags(tagSetNo: selectedTagSetNo) }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .disabled(isLoading)
            .accessibilityLabel(l10n.refresh)
        } trailingFooter: {
            Button(l10n.done) { dismiss() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        }
        .task {
            await loadTags(tagSetNo: selectedTagSetNo)
        }
    }

    private func displayMyTag(_ raw: String) -> String {
        guard store.settings.enableTagTranslation else { return raw }
        if let colon = raw.firstIndex(of: ":") {
            let ns = String(raw[..<colon]).trimmingCharacters(in: .whitespaces)
            let name = String(raw[raw.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            let tag = ComicTag(namespace: ns, name: name)
            let translated = store.displayTag(tag)
            if translated != name {
                return "\(store.displayNamespace(ns)):\(translated)"
            }
        }
        return raw
    }

    private func loadTags(tagSetNo: Int) async {
        isLoading = true
        errorMessage = nil
        let result = await store.loadMyTags(tagSetNo: tagSetNo)
        isLoading = false
        switch result {
        case .success(let data):
            pageData = data
            selectedTagSetNo = data.activeTagSetNo
        case .failure(let error):
            errorMessage = store.l10n.serviceErrorMessage(error)
        }
    }

    private func addNewTag() async {
        let cleaned = newTagText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, !isMutating else { return }
        isMutating = true
        errorMessage = nil
        let isWatched = (newTagMode == 0)
        let isHidden = (newTagMode == 1)
        let result = await store.addMyTag(
            tag: cleaned,
            isWatched: isWatched,
            isHidden: isHidden,
            weight: newTagWeight,
            tagSetNo: selectedTagSetNo
        )
        isMutating = false
        switch result {
        case .success(let data):
            pageData = data
            newTagText = ""
            ComicHaptics.success()
        case .failure(let error):
            errorMessage = store.l10n.serviceErrorMessage(error)
            ComicHaptics.warning()
        }
    }

    private func deleteTag(tagID: Int) async {
        guard !isMutating else { return }
        isMutating = true
        errorMessage = nil
        let result = await store.deleteMyTag(tagID: tagID, tagSetNo: selectedTagSetNo)
        isMutating = false
        switch result {
        case .success(let data):
            pageData = data
            ComicHaptics.success()
        case .failure(let error):
            errorMessage = store.l10n.serviceErrorMessage(error)
            ComicHaptics.warning()
        }
    }
}

// MARK: - Open Gallery by URL / GID Sheet

private struct OpenGalleryByURLSheet: View {
    @Bindable var store: AppStore
    let onOpenDetail: (GallerySummary) -> Void
    let onOpenReader: (GallerySummary) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var inputText: String = ""
    @State private var isLoading: Bool = false
    @State private var errorMessage: String? = nil
    @State private var resolvedGallery: GallerySummary? = nil

    private var l10n: L10n { store.l10n }

    var body: some View {
        ComicSheetContainer(
            title: l10n.t(en: "Open by URL / GID", zhHans: "按链接 / GID 打开", zhHant: "依連結 / GID 開啟", ja: "URL / GID から開く"),
            minHeight: 360,
            idealHeight: 460
        ) {
            Form {
                Section {
                    TextField(
                        l10n.t(
                            en: "https://e-hentai.org/g/123456/abcdef1234/ or gid/token",
                            zhHans: "输入画廊链接或 gid/token",
                            zhHant: "輸入畫廊連結或 gid/token",
                            ja: "ギャラリーURL または gid/token を入力"
                        ),
                        text: $inputText
                    )
                    .comicDisableAutocapitalization()
                    .autocorrectionDisabled()
                    .comicKeyboardTypeURL()
                    #if os(macOS)
                    .textFieldStyle(.roundedBorder)
                    #endif
                    .submitLabel(.go)
                    .onSubmit {
                        Task { await resolveGallery() }
                    }

                    Button {
                        Task { await resolveGallery() }
                    } label: {
                        HStack {
                            Spacer()
                            if isLoading {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Label(
                                    l10n.t(en: "Resolve Gallery", zhHans: "解析画廊", zhHant: "解析畫廊", ja: "ギャラリーを取得"),
                                    systemImage: "magnifyingglass"
                                )
                                .fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(isLoading || inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } header: {
                    Text(
                        l10n.t(
                            en: "Gallery URL or GID / Token",
                            zhHans: "画廊链接或 GID / Token",
                            zhHant: "畫廊連結或 GID / Token",
                            ja: "ギャラリーURL または GID / Token"
                        )
                    )
                } footer: {
                    Text(
                        l10n.t(
                            en: "Enter or manually paste an E-Hentai/ExHentai gallery URL (e.g. /g/123456/a1b2c3d4e5/) or gid/token. Clipboard is never read automatically.",
                            zhHans: "支持输入或手动粘贴 E-Hentai / ExHentai 画廊链接或 gid/token。应用绝不自动读取剪贴板。",
                            zhHant: "支援輸入或手動貼上 E-Hentai / ExHentai 畫廊連結或 gid/token。應用程式絕不自動讀取剪貼簿。",
                            ja: "E-Hentai / ExHentai のギャラリー URL または gid/token を入力してください。クリップボードを自動読み取りすることはありません。"
                        )
                    )
                }

                if let errorMessage {
                    Section {
                        Label(LogRedactor.redact(errorMessage), systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                if let gallery = resolvedGallery {
                    Section(
                        l10n.t(en: "Matched Gallery", zhHans: "已找到画廊", zhHant: "已找到畫廊", ja: "一致したギャラリー")
                    ) {
                        HStack(alignment: .top, spacing: 12) {
                            SyntheticCoverArtwork(gallery: gallery)
                                .frame(width: 62, height: 88)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                            VStack(alignment: .leading, spacing: 4) {
                                Text(gallery.title)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(3)
                                Text("\(l10n.categoryTitle(gallery.category)) · \(gallery.pageCount) P")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                if !gallery.uploader.isEmpty {
                                    Text(gallery.uploader)
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                        .padding(.vertical, 4)

                        Button {
                            ComicHaptics.selection()
                            onOpenDetail(gallery)
                        } label: {
                            Label(
                                l10n.t(en: "Open Gallery Detail", zhHans: "打开画廊详情", zhHant: "開啟畫廊詳情", ja: "ギャラリー詳細を開く"),
                                systemImage: "doc.text.image"
                            )
                        }

                        Button {
                            ComicHaptics.lightImpact()
                            onOpenReader(gallery)
                        } label: {
                            Label(
                                l10n.startReading,
                                systemImage: "book.pages"
                            )
                            .fontWeight(.semibold)
                        }
                    }
                }
            }
            .comicGroupedFormStyle()
        } trailingFooter: {
            Button(l10n.done) { dismiss() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.cancelAction)
        }
    }

    private func resolveGallery() async {
        let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isLoading else { return }
        isLoading = true
        errorMessage = nil
        resolvedGallery = nil
        let result = await store.openGalleryByInput(trimmed)
        isLoading = false
        switch result {
        case .success(let summary):
            resolvedGallery = summary
            ComicHaptics.success()
        case .failure(let error):
            errorMessage = store.l10n.serviceErrorMessage(error)
            ComicHaptics.warning()
        }
    }
}
