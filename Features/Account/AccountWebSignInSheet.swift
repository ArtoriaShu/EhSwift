import ComicCore
import SwiftUI
import WebKit

/// User-visible, ephemeral `WKWebView` sign-in sheet for optional E-Hentai authentication.
/// Security & compliance guarantees:
/// - Uses `.nonPersistent()` `WKWebsiteDataStore` (zero shared Safari cookies, wiped on close).
/// - Strict HTTPS-only navigation with system TLS validation.
/// - Zero hidden/background WebViews, zero JS DOM injection, zero user-agent spoofing, zero CAPTCHA bypass.
public struct AccountWebSignInSheet: View {
    public struct DetectedSession: Equatable, Sendable {
        public let memberID: String
        public let passHash: String
        public let igneous: String?
    }

    private static let loginURL = URL(string: "https://forums.e-hentai.org/index.php?act=Login")!
    private static let exHentaiURL = URL(string: "https://exhentai.org/")!

    public let l10n: L10n
    public let onSignedIn: @MainActor (_ memberID: String, _ passHash: String, _ igneous: String?, _ host: String) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var targetHost: String
    @State private var currentHost: String = "forums.e-hentai.org"
    @State private var isLoading: Bool = true
    @State private var pageError: String?
    @State private var detectedSession: DetectedSession?
    @State private var isClosing = false
    @State private var statusMessage: String?
    @State private var reloadToken: Int = 0
    @State private var navigateURL: URL?
    @State private var navigateToken: Int = 0
    @State private var inspectCookiesToken: Int = 0
    @State private var saveImmediatelyOnNextInspection: Bool = false

    public init(
        initialTargetHost: String = "e-hentai.org",
        l10n: L10n = L10n(language: .system),
        onSignedIn: @escaping @MainActor (_ memberID: String, _ passHash: String, _ igneous: String?, _ host: String) -> Void
    ) {
        self._targetHost = State(initialValue: initialTargetHost)
        self.l10n = l10n
        self.onSignedIn = onSignedIn
    }

    private var hasValidExHentaiIgneous: Bool {
        guard let ig = detectedSession?.igneous?.trimmingCharacters(in: .whitespacesAndNewlines),
              !ig.isEmpty,
              ig.lowercased() != "mystery" else {
            return false
        }
        return true
    }

    public var body: some View {
        sheetContent
            .onChange(of: targetHost) {
                clearTransientState()
                statusMessage = nil
            }
            .onDisappear {
                isClosing = true
                clearTransientState()
            }
    }

    private var signInTitle: String {
        targetHost == "exhentai.org"
            ? l10n.t(en: "Sign In (ExHentai)", zhHans: "登录 ExHentai", zhHant: "登入 ExHentai", ja: "サインイン (ExHentai)")
            : l10n.t(en: "Sign In (E-Hentai)", zhHans: "登录 E-Hentai", zhHant: "登入 E-Hentai", ja: "サインイン (E-Hentai)")
    }

    @ViewBuilder
    private var sheetContent: some View {
        #if os(macOS)
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(signInTitle)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                cancelButton
                    .keyboardShortcut(.cancelAction)
                saveButton
                    .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Color.comicSecondarySystemBackground)
            Divider()
            browserContent
        }
        .comicSheetFrame(minWidth: 720, idealWidth: 900, minHeight: 560, idealHeight: 720)
        #else
        NavigationStack {
            browserContent
                .navigationTitle(signInTitle)
                .comicInlineNavigationTitle()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        cancelButton
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        saveButton
                    }
                }
        }
        #endif
    }

    private var cancelButton: some View {
        Button(l10n.cancel) {
            isClosing = true
            clearTransientState()
            dismiss()
        }
    }

    private var saveButton: some View {
        Button(l10n.t(en: "Extract & Sign In", zhHans: "提取并登录", zhHant: "擷取並登入", ja: "取得してサインイン")) {
            handleSaveTapped()
        }
        .fontWeight(.semibold)
    }

    private var browserContent: some View {
        VStack(spacing: 0) {
            addressAndStatusHeader
            Divider()
            EphemeralLoginWebView(
                initialURL: Self.loginURL,
                targetHost: targetHost,
                reloadToken: reloadToken,
                navigateURL: navigateURL,
                navigateToken: navigateToken,
                inspectCookiesToken: inspectCookiesToken,
                onNavigationStateChanged: { host, loading, errorMessage in
                    guard !isClosing else { return }
                    if let host, !host.isEmpty {
                        currentHost = host
                    }
                    isLoading = loading
                    pageError = errorMessage
                },
                onCookiesEvaluated: { session, inspectedHost, wasManualCheck in
                    guard !isClosing, inspectedHost == targetHost else { return }
                    detectedSession = session
                    if let session {
                        if targetHost == "exhentai.org", !hasValidExHentaiIgneous {
                            if wasManualCheck && saveImmediatelyOnNextInspection {
                                saveImmediatelyOnNextInspection = false
                                statusMessage = l10n.t(
                                    en: "ExHentai requires a valid igneous cookie. Tap \"Continue to ExHentai\" above with an authorized account, or switch Target Site to E-Hentai.",
                                    zhHans: "访问 ExHentai 需要有效的 igneous Cookie。请先点击上方「前往 ExHentai 验证」，或切换目标站点为 E-Hentai。",
                                    zhHant: "存取 ExHentai 需要有效的 igneous Cookie。請先點擊上方「前往 ExHentai 驗證」，或切換目標站點為 E-Hentai。",
                                    ja: "ExHentai には有効な igneous Cookie が必要です。上の「ExHentai へ進む」をタップするか、E-Hentai に切り替えてください。"
                                )
                                ComicHaptics.warning()
                            }
                        } else {
                            statusMessage = nil
                            if wasManualCheck && saveImmediatelyOnNextInspection {
                                saveImmediatelyOnNextInspection = false
                                commitSession(session)
                            }
                        }
                    } else if wasManualCheck {
                        saveImmediatelyOnNextInspection = false
                        statusMessage = l10n.t(
                            en: "Complete sign-in in the page below first so session cookies are issued.",
                            zhHans: "请先在下方网页中完成登录，等待会话 Cookie 下发后再保存。",
                            zhHant: "請先在下方網頁中完成登入，等待連線 Cookie 下發後再儲存。",
                            ja: "下のページでサインインを完了し、セッション Cookie が発行されてから保存してください。"
                        )
                        ComicHaptics.warning()
                    }
                }
            )
            #if os(iOS)
            .ignoresSafeArea(edges: .bottom)
            #endif
        }
    }

    // MARK: - Header & Compliance Status Strip

    private var addressAndStatusHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(l10n.t(en: "Target Site", zhHans: "目标站点", zhHant: "目標站點", ja: "対象サイト"), selection: $targetHost) {
                Text("E-Hentai").tag("e-hentai.org")
                Text("ExHentai").tag("exhentai.org")
            }
            .pickerStyle(.segmented)

            HStack(spacing: 8) {
                Image(systemName: "lock.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)

                Text("https://\(currentHost)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer()

                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(l10n.t(en: "Loading sign-in page", zhHans: "正在加载登录页面", zhHant: "正在載入登入頁面", ja: "ログインページを読み込み中"))
                } else {
                    Button {
                        pageError = nil
                        statusMessage = nil
                        reloadToken &+= 1
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption.weight(.semibold))
                    }
                    .accessibilityLabel(l10n.refresh)
                }
            }

            if targetHost == "exhentai.org", detectedSession != nil, !hasValidExHentaiIgneous {
                VStack(alignment: .leading, spacing: 8) {
                    Text(
                        l10n.t(
                            en: "Forum sign-in detected. Tap below to open https://exhentai.org visibly so ExHentai can issue your account's igneous cookie.",
                            zhHans: "已检测到论坛登录状态。请点击下方按钮打开 https://exhentai.org，以便获取当前账号的 igneous Cookie。",
                            zhHant: "已偵測到論壇登入狀態。請點擊下方按鈕開啟 https://exhentai.org，以便取得目前帳號的 igneous Cookie。",
                            ja: "フォーラムのログインを検出しました。下のボタンで https://exhentai.org を開き、igneous Cookie を取得してください。"
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                    Button {
                        statusMessage = nil
                        navigateURL = Self.exHentaiURL
                        navigateToken &+= 1
                    } label: {
                        Label(
                            l10n.t(en: "Continue to ExHentai (Verify Access)", zhHans: "前往 ExHentai 验证访问权限", zhHant: "前往 ExHentai 驗證存取權限", ja: "ExHentai へ進む（権限確認）"),
                            systemImage: "arrow.right.circle.fill"
                        )
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            } else if detectedSession != nil {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                    Text(
                        targetHost == "exhentai.org"
                            ? l10n.t(
                                en: "ExHentai session (igneous) verified. Choose Extract & Sign In to save it to Keychain.",
                                zhHans: "已验证 ExHentai 会话 (igneous)，选择「提取并登录」即可存入钥匙串。",
                                zhHant: "已驗證 ExHentai 連線 (igneous)，選擇「擷取並登入」即可存入鑰匙圈。",
                                ja: "ExHentai セッション (igneous) を確認しました。「取得してサインイン」を選択してください。"
                            )
                            : l10n.t(
                                en: "E-Hentai session detected. Choose Extract & Sign In to save it to Keychain.",
                                zhHans: "已检测到 E-Hentai 登录会话，选择「提取并登录」即可存入钥匙串。",
                                zhHant: "已偵測到 E-Hentai 登入連線，選擇「擷取並登入」即可存入鑰匙圈。",
                                ja: "E-Hentai セッションを検出しました。「取得してサインイン」を選択してください。"
                            )
                    )
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            } else if let statusMessage {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(.orange)
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            } else if let pageError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(LogRedactor.redact(pageError))
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            } else {
                Text(
                    l10n.t(
                        en: "Private non-persistent session. Sign in normally below; no Safari cookies are shared and no automated scripts are injected.",
                        zhHans: "采用独立隐私会话，请在下方正常登录。本页面不共享 Safari Cookie，也不注入任何脚本。",
                        zhHant: "採用獨立隱私連線，請在下方正常登入。本頁面不共享 Safari Cookie，也不注入任何腳本。",
                        ja: "一時的なプライベートセッションです。Safari の Cookie は共有されず、スクリプト注入も行われません。"
                    )
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.comicSecondarySystemBackground)
    }

    // MARK: - Actions

    private func handleSaveTapped() {
        guard !isClosing else { return }
        saveImmediatelyOnNextInspection = true
        inspectCookiesToken &+= 1
    }

    private func commitSession(_ session: DetectedSession) {
        let memberID = session.memberID
        let passHash = session.passHash
        let igneous = session.igneous
        let chosenHost = targetHost
        isClosing = true
        clearTransientState()
        onSignedIn(memberID, passHash, igneous, chosenHost)
        dismiss()
    }

    private func clearTransientState() {
        detectedSession = nil
        saveImmediatelyOnNextInspection = false
    }
}

// MARK: - Non-Persistent WKWebView Wrapper

@MainActor
private struct EphemeralLoginWebView {
    let initialURL: URL
    let targetHost: String
    let reloadToken: Int
    let navigateURL: URL?
    let navigateToken: Int
    let inspectCookiesToken: Int
    let onNavigationStateChanged: @MainActor (_ host: String?, _ isLoading: Bool, _ errorMessage: String?) -> Void
    let onCookiesEvaluated: @MainActor (_ session: AccountWebSignInSheet.DetectedSession?, _ targetHost: String, _ wasManualCheck: Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            targetHost: targetHost,
            onNavigationStateChanged: onNavigationStateChanged,
            onCookiesEvaluated: onCookiesEvaluated
        )
    }

    private func makeWebView(coordinator: Coordinator) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = coordinator
        webView.allowsBackForwardNavigationGestures = true
        configuration.websiteDataStore.httpCookieStore.add(coordinator)

        coordinator.lastReloadToken = reloadToken
        coordinator.lastNavigateToken = navigateToken
        coordinator.lastInspectCookiesToken = inspectCookiesToken

        let request = URLRequest(url: initialURL, cachePolicy: .reloadIgnoringLocalCacheData)
        webView.load(request)
        return webView
    }

    private func updateWebView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.onNavigationStateChanged = onNavigationStateChanged
        coordinator.onCookiesEvaluated = onCookiesEvaluated

        let targetChanged = coordinator.targetHost != targetHost
        coordinator.targetHost = targetHost

        if coordinator.lastNavigateToken != navigateToken, let url = navigateURL {
            coordinator.lastNavigateToken = navigateToken
            webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
        }

        if coordinator.lastReloadToken != reloadToken {
            coordinator.lastReloadToken = reloadToken
            if webView.url != nil {
                webView.reload()
            } else {
                webView.load(URLRequest(url: initialURL, cachePolicy: .reloadIgnoringLocalCacheData))
            }
        }

        let wasManualCheck = coordinator.lastInspectCookiesToken != inspectCookiesToken
        if wasManualCheck || targetChanged {
            coordinator.lastInspectCookiesToken = inspectCookiesToken
            coordinator.inspectCookies(
                in: webView.configuration.websiteDataStore.httpCookieStore,
                wasManualCheck: wasManualCheck
            )
        }
    }

    private static func dismantleWebView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.isDismantled = true
        webView.navigationDelegate = nil
        webView.configuration.websiteDataStore.httpCookieStore.remove(coordinator)
        webView.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKHTTPCookieStoreObserver {
        var onNavigationStateChanged: @MainActor (_ host: String?, _ isLoading: Bool, _ errorMessage: String?) -> Void
        var onCookiesEvaluated: @MainActor (_ session: AccountWebSignInSheet.DetectedSession?, _ targetHost: String, _ wasManualCheck: Bool) -> Void

        var lastReloadToken: Int = 0
        var lastNavigateToken: Int = 0
        var lastInspectCookiesToken: Int = 0
        var targetHost: String
        var isDismantled: Bool = false

        init(
            targetHost: String,
            onNavigationStateChanged: @escaping @MainActor (_ host: String?, _ isLoading: Bool, _ errorMessage: String?) -> Void,
            onCookiesEvaluated: @escaping @MainActor (_ session: AccountWebSignInSheet.DetectedSession?, _ targetHost: String, _ wasManualCheck: Bool) -> Void
        ) {
            self.targetHost = targetHost
            self.onNavigationStateChanged = onNavigationStateChanged
            self.onCookiesEvaluated = onCookiesEvaluated
        }

        // Enforce HTTPS-only main-frame navigation restricted to official E-Hentai / ExHentai domains,
        // while permitting official security-verification subframes (e.g. Cloudflare Turnstile / hCaptcha)
        // so users can complete interactive browser verification normally.
        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction
        ) async -> WKNavigationActionPolicy {
            guard !isDismantled, let url = navigationAction.request.url else {
                return .cancel
            }
            return Self.navigationPolicy(for: url, isMainFrame: navigationAction.targetFrame?.isMainFrame ?? true)
        }

        private static func navigationPolicy(for url: URL, isMainFrame: Bool) -> WKNavigationActionPolicy {
            let scheme = url.scheme?.lowercased() ?? ""
            if scheme == "about" || (!isMainFrame && scheme == "blob") {
                return .allow
            }
            guard scheme == "https", let host = url.host?.lowercased() else {
                return .cancel
            }
            let officialRoots = ["e-hentai.org", "exhentai.org"]
            if officialRoots.contains(where: { host == $0 || host.hasSuffix(".\($0)") }) {
                return .allow
            }
            guard !isMainFrame else {
                return .cancel
            }
            let verificationSubframeRoots = [
                "cloudflare.com",
                "cloudflareinsights.com",
                "hcaptcha.com",
                "recaptcha.net",
                "google.com",
                "gstatic.com"
            ]
            let isVerificationSubframe = verificationSubframeRoots.contains { root in
                host == root || host.hasSuffix(".\(root)")
            }
            return isVerificationSubframe ? .allow : .cancel
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            guard !isDismantled else { return }
            onNavigationStateChanged(webView.url?.host, true, nil)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !isDismantled else { return }
            onNavigationStateChanged(webView.url?.host, false, nil)
            inspectCookies(in: webView.configuration.websiteDataStore.httpCookieStore, wasManualCheck: false)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            handleNavigationError(error, host: webView.url?.host)
        }

        func webView(
            _ webView: WKWebView,
            didFailProvisionalNavigation navigation: WKNavigation!,
            withError error: any Error
        ) {
            handleNavigationError(error, host: webView.url?.host)
        }

        func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
            inspectCookies(in: cookieStore, wasManualCheck: false)
        }

        func inspectCookies(in cookieStore: WKHTTPCookieStore, wasManualCheck: Bool) {
            guard !isDismantled else { return }
            let inspectedHost = targetHost
            cookieStore.getAllCookies { [weak self] cookies in
                guard let self, !self.isDismantled, self.targetHost == inspectedHost else { return }
                let session = Self.extractEHSession(from: cookies, targetHost: inspectedHost)
                self.onCookiesEvaluated(session, inspectedHost, wasManualCheck)
            }
        }

        private func handleNavigationError(_ error: any Error, host: String?) {
            guard !isDismantled else { return }
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
                onNavigationStateChanged(host, false, nil)
                return
            }
            onNavigationStateChanged(host, false, LogRedactor.redact(error.localizedDescription))
        }

        private struct CookieScope: Hashable {
            // Keep the leading dot to distinguish domain cookies from host-only cookies.
            let domain: String
            let path: String

            var host: String { domain.hasPrefix(".") ? String(domain.dropFirst()) : domain }

            func belongs(to root: String) -> Bool {
                host == root || host.hasSuffix(".\(root)")
            }
        }

        private static func extractEHSession(
            from cookies: [HTTPCookie],
            targetHost: String
        ) -> AccountWebSignInSheet.DetectedSession? {
            let targetHost = targetHost.lowercased()
            let now = Date()
            var valuesByScope: [CookieScope: [String: Set<String>]] = [:]

            for cookie in cookies {
                let scope = CookieScope(
                    domain: cookie.domain.lowercased(),
                    path: cookie.path.isEmpty ? "/" : cookie.path
                )
                guard scope.belongs(to: "e-hentai.org") || scope.belongs(to: "exhentai.org"),
                      cookie.expiresDate.map({ $0 > now }) ?? true else { continue }

                let value = cookie.value.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !value.isEmpty, value != "0", value.lowercased() != "deleted" else { continue }
                switch cookie.name {
                case "ipb_member_id", "ipb_pass_hash":
                    break
                case "igneous":
                    guard scope.belongs(to: "exhentai.org"), value.lowercased() != "mystery" else { continue }
                default:
                    continue
                }
                valuesByScope[scope, default: [:]][cookie.name, default: []].insert(value)
            }

            func hostRank(_ scope: CookieScope) -> Int {
                if scope.host == targetHost { return 0 }
                return scope.belongs(to: targetHost) ? 1 : 2
            }

            let scopes = valuesByScope.keys.sorted {
                (hostRank($0), $0.path != "/" ? 1 : 0, $0.domain, $0.path)
                    < (hostRank($1), $1.path != "/" ? 1 : 0, $1.domain, $1.path)
            }

            for scope in scopes {
                let values = valuesByScope[scope] ?? [:]
                guard let ids = values["ipb_member_id"], ids.count == 1, let memberID = ids.first,
                      let hashes = values["ipb_pass_hash"], hashes.count == 1, let passHash = hashes.first else {
                    continue
                }

                let exHentaiScopes = [
                    scope,
                    CookieScope(domain: ".exhentai.org", path: "/"),
                    CookieScope(domain: "exhentai.org", path: "/")
                ]
                let igneous = exHentaiScopes.lazy.compactMap { exScope -> String? in
                    guard exScope.belongs(to: "exhentai.org"),
                          let exValues = valuesByScope[exScope],
                          exValues["ipb_member_id"].map({ $0 == [memberID] }) ?? true,
                          exValues["ipb_pass_hash"].map({ $0 == [passHash] }) ?? true,
                          let tokens = exValues["igneous"], tokens.count == 1 else { return nil }
                    return tokens.first
                }.first

                return AccountWebSignInSheet.DetectedSession(
                    memberID: memberID,
                    passHash: passHash,
                    igneous: igneous
                )
            }
            return nil
        }
    }
}

#if os(iOS)
extension EphemeralLoginWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView {
        makeWebView(coordinator: context.coordinator)
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        updateWebView(webView, coordinator: context.coordinator)
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        dismantleWebView(webView, coordinator: coordinator)
    }
}
#elseif os(macOS)
extension EphemeralLoginWebView: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView {
        makeWebView(coordinator: context.coordinator)
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        updateWebView(webView, coordinator: context.coordinator)
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        dismantleWebView(webView, coordinator: coordinator)
    }
}
#endif

// MARK: - Site Settings (uconfig.php) Ephemeral WebView Sheet

/// User-visible, ephemeral `WKWebView` sheet pre-seeded strictly with the user's Keychain session cookies
/// to configure official E-Hentai / ExHentai site preferences at `https://<activeHost>/uconfig.php`.
public struct SiteSettingsWebSheet: View {
    @Bindable var store: AppStore

    @Environment(\.dismiss) private var dismiss

    @State private var credentials: EHSessionCredentials? = nil
    @State private var hasLoadedCredentials: Bool = false
    @State private var currentHost: String = ""
    @State private var isLoading: Bool = true
    @State private var pageError: String? = nil
    @State private var reloadToken: Int = 0

    private var l10n: L10n { store.l10n }

    public init(store: AppStore) {
        self.store = store
    }

    private var activeHost: String {
        let host = credentials?.host ?? store.activeLiveHost
        return (host == "exhentai.org") ? "exhentai.org" : "e-hentai.org"
    }

    private var targetURL: URL {
        URL(string: "https://\(activeHost)/uconfig.php")!
    }

    public var body: some View {
        sheetContent
            .task {
                guard !store.isAppLocked else { return }
                let loaded = await store.liveService.loadSession()
                guard !Task.isCancelled, !store.isAppLocked else { return }
                credentials = loaded
                currentHost = loaded?.host ?? store.activeLiveHost
                hasLoadedCredentials = true
            }
            .onDisappear {
                let service = store.liveService
                Task { await service.invalidateAuxiliarySessionCookies() }
            }
    }

    private var sheetTitle: String {
        l10n.t(en: "Site Settings", zhHans: "站点设置", zhHant: "站點設定", ja: "サイト設定")
    }

    @ViewBuilder
    private var sheetContent: some View {
        #if os(macOS)
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(sheetTitle)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                reloadButton
                    .buttonStyle(.bordered)
                doneButton
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Color.comicSecondarySystemBackground)
            Divider()
            browserContent
        }
        .comicSheetFrame(minWidth: 720, idealWidth: 900, minHeight: 560, idealHeight: 720)
        #else
        NavigationStack {
            browserContent
                .navigationTitle(sheetTitle)
                .comicInlineNavigationTitle()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        doneButton
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        reloadButton
                    }
                }
        }
        #endif
    }

    private var doneButton: some View {
        Button(l10n.done) { dismiss() }
            .fontWeight(.semibold)
    }

    private var reloadButton: some View {
        Button {
            guard !store.isAppLocked else { return }
            pageError = nil
            reloadToken &+= 1
        } label: {
            Image(systemName: "arrow.clockwise")
        }
        .disabled(!hasLoadedCredentials)
        .accessibilityLabel(l10n.refresh)
    }

    private var browserContent: some View {
        VStack(spacing: 0) {
            headerStrip
            Divider()
            if !hasLoadedCredentials {
                VStack(spacing: 12) {
                    ProgressView()
                    Text(
                        l10n.t(
                            en: "Preparing private session…",
                            zhHans: "正在准备隐私会话…",
                            zhHant: "正在準備隱私連線…",
                            ja: "プライベートセッションを準備中…"
                        )
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                EphemeralSiteSettingsWebView(
                    targetURL: targetURL,
                    host: activeHost,
                    credentials: credentials,
                    reloadToken: reloadToken,
                    onNavigationStateChanged: { host, loading, errorMsg in
                        if let host, !host.isEmpty {
                            currentHost = host
                        }
                        isLoading = loading
                        pageError = errorMsg
                    }
                )
                #if os(iOS)
                .ignoresSafeArea(edges: .bottom)
                #endif
            }
        }
    }

    private var headerStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "lock.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)

                Text("https://\(currentHost.isEmpty ? activeHost : currentHost)/uconfig.php")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer()

                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            if let pageError {
                Label(LogRedactor.redact(pageError), systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(
                    l10n.t(
                        en: "Non-persistent private WebView pre-seeded with your Keychain session cookies. Save changes on the page to apply site-wide.",
                        zhHans: "采用非持久化隐私 WebView 并注入您的钥匙串会话 Cookie。在页面底部点击保存即可同步官方站点偏好设置。",
                        zhHant: "採用非持久化隱私 WebView 並注入您的鑰匙圈連線 Cookie。在頁面底部點擊儲存即可同步官方站點偏好設定。",
                        ja: "Keychain のセッション Cookie を使用した一時的な WebView です。ページ下部で保存するとサイト設定に反映されます。"
                    )
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.comicSecondarySystemBackground)
    }
}

@MainActor
private struct EphemeralSiteSettingsWebView {
    let targetURL: URL
    let host: String
    let credentials: EHSessionCredentials?
    let reloadToken: Int
    let onNavigationStateChanged: @MainActor (_ host: String?, _ isLoading: Bool, _ errorMessage: String?) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onNavigationStateChanged: onNavigationStateChanged)
    }

    private func makeWebView(coordinator: Coordinator) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = coordinator
        webView.allowsBackForwardNavigationGestures = true
        coordinator.lastReloadToken = reloadToken

        let cookies = Self.makeSessionCookies(credentials: credentials, host: host)
        let urlToLoad = targetURL
        let cookieStore = configuration.websiteDataStore.httpCookieStore

        coordinator.initialLoadTask = Task { @MainActor [weak webView, weak coordinator] in
            defer { coordinator?.initialLoadTask = nil }
            for cookie in cookies {
                guard !Task.isCancelled, coordinator?.isDismantled == false else { return }
                await cookieStore.setCookie(cookie)
            }
            guard !Task.isCancelled, coordinator?.isDismantled == false else { return }
            webView?.load(URLRequest(url: urlToLoad, cachePolicy: .reloadIgnoringLocalCacheData))
        }

        return webView
    }

    private func updateWebView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.onNavigationStateChanged = onNavigationStateChanged
        guard coordinator.lastReloadToken != reloadToken else { return }
        coordinator.lastReloadToken = reloadToken
        guard coordinator.initialLoadTask == nil else { return }
        if webView.url != nil {
            webView.reload()
        } else {
            webView.load(URLRequest(url: targetURL, cachePolicy: .reloadIgnoringLocalCacheData))
        }
    }

    private static func dismantleWebView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.isDismantled = true
        coordinator.initialLoadTask?.cancel()
        webView.navigationDelegate = nil
        webView.stopLoading()
    }

    private static func makeSessionCookies(credentials: EHSessionCredentials?, host: String) -> [HTTPCookie] {
        guard let credentials else { return [] }
        let host = host.lowercased()
        let domain = ".\(host)"
        var pairs: [(String, String)] = [
            ("ipb_member_id", credentials.memberID),
            ("ipb_pass_hash", credentials.passHash)
        ]
        if host == "exhentai.org" || host.hasSuffix(".exhentai.org"),
           let igneous = credentials.igneous?.trimmingCharacters(in: .whitespacesAndNewlines),
           !igneous.isEmpty,
           igneous.lowercased() != "mystery" {
            pairs.append(("igneous", igneous))
        }

        return pairs.compactMap { name, value in
            HTTPCookie(properties: [
                .domain: domain,
                .path: "/",
                .name: name,
                .value: value,
                .secure: "TRUE"
            ])
        }
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        var onNavigationStateChanged: @MainActor (_ host: String?, _ isLoading: Bool, _ errorMessage: String?) -> Void
        var lastReloadToken: Int = 0
        var initialLoadTask: Task<Void, Never>?
        var isDismantled: Bool = false

        init(onNavigationStateChanged: @escaping @MainActor (_ host: String?, _ isLoading: Bool, _ errorMessage: String?) -> Void) {
            self.onNavigationStateChanged = onNavigationStateChanged
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction
        ) async -> WKNavigationActionPolicy {
            guard !isDismantled, let url = navigationAction.request.url else {
                return .cancel
            }
            let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
            let scheme = url.scheme?.lowercased() ?? ""
            if scheme == "about" || (!isMainFrame && scheme == "blob") {
                return .allow
            }
            guard scheme == "https", let host = url.host?.lowercased() else {
                return .cancel
            }
            let officialRoots = ["e-hentai.org", "exhentai.org"]
            if officialRoots.contains(where: { host == $0 || host.hasSuffix(".\($0)") }) {
                return .allow
            }
            guard !isMainFrame else {
                return .cancel
            }
            let verificationSubframeRoots = [
                "cloudflare.com",
                "cloudflareinsights.com",
                "hcaptcha.com",
                "recaptcha.net",
                "google.com",
                "gstatic.com"
            ]
            let isVerificationSubframe = verificationSubframeRoots.contains { root in
                host == root || host.hasSuffix(".\(root)")
            }
            return isVerificationSubframe ? .allow : .cancel
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            guard !isDismantled else { return }
            onNavigationStateChanged(webView.url?.host, true, nil)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !isDismantled else { return }
            onNavigationStateChanged(webView.url?.host, false, nil)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            handleError(error, host: webView.url?.host)
        }

        func webView(
            _ webView: WKWebView,
            didFailProvisionalNavigation navigation: WKNavigation!,
            withError error: any Error
        ) {
            handleError(error, host: webView.url?.host)
        }

        private func handleError(_ error: any Error, host: String?) {
            guard !isDismantled else { return }
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
                onNavigationStateChanged(host, false, nil)
                return
            }
            onNavigationStateChanged(host, false, LogRedactor.redact(error.localizedDescription))
        }
    }
}

#if os(iOS)
extension EphemeralSiteSettingsWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView {
        makeWebView(coordinator: context.coordinator)
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        updateWebView(webView, coordinator: context.coordinator)
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        dismantleWebView(webView, coordinator: coordinator)
    }
}
#elseif os(macOS)
extension EphemeralSiteSettingsWebView: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView {
        makeWebView(coordinator: context.coordinator)
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        updateWebView(webView, coordinator: context.coordinator)
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        dismantleWebView(webView, coordinator: coordinator)
    }
}
#endif
