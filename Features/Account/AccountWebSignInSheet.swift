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

    public let onSignedIn: @MainActor (_ memberID: String, _ passHash: String, _ igneous: String?, _ host: String) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var targetHost: String
    @State private var currentHost: String = "forums.e-hentai.org"
    @State private var isLoading: Bool = true
    @State private var pageError: String?
    @State private var detectedSession: DetectedSession?
    @State private var statusMessage: String?
    @State private var reloadToken: Int = 0
    @State private var navigateURL: URL?
    @State private var navigateToken: Int = 0
    @State private var inspectCookiesToken: Int = 0
    @State private var saveImmediatelyOnNextInspection: Bool = false

    public init(
        initialTargetHost: String = "e-hentai.org",
        onSignedIn: @escaping @MainActor (_ memberID: String, _ passHash: String, _ igneous: String?, _ host: String) -> Void
    ) {
        self._targetHost = State(initialValue: initialTargetHost)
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
        NavigationStack {
            VStack(spacing: 0) {
                addressAndStatusHeader
                Divider()
                EphemeralLoginWebView(
                    initialURL: Self.loginURL,
                    reloadToken: reloadToken,
                    navigateURL: navigateURL,
                    navigateToken: navigateToken,
                    inspectCookiesToken: inspectCookiesToken,
                    onNavigationStateChanged: { host, loading, errorMessage in
                        if let host, !host.isEmpty {
                            currentHost = host
                        }
                        isLoading = loading
                        pageError = errorMessage
                    },
                    onCookiesEvaluated: { session, wasManualCheck in
                        detectedSession = session
                        if let session {
                            if targetHost == "exhentai.org", !hasValidExHentaiIgneous {
                                if saveImmediatelyOnNextInspection {
                                    saveImmediatelyOnNextInspection = false
                                    statusMessage = "ExHentai requires a valid igneous cookie. Tap \"Continue to ExHentai\" above with an authorized account, or switch Target Site to E-Hentai."
                                    ComicHaptics.warning()
                                }
                            } else {
                                statusMessage = nil
                                if saveImmediatelyOnNextInspection {
                                    saveImmediatelyOnNextInspection = false
                                    commitSession(session)
                                }
                            }
                        } else if wasManualCheck {
                            saveImmediatelyOnNextInspection = false
                            statusMessage = "Complete sign-in in the page below first so session cookies are issued."
                            ComicHaptics.warning()
                        }
                    }
                )
                .ignoresSafeArea(edges: .bottom)
            }
            .navigationTitle(targetHost == "exhentai.org" ? "Sign In (ExHentai)" : "Sign In (E-Hentai)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        clearTransientState()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save Session") {
                        handleSaveTapped()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onDisappear {
                clearTransientState()
            }
        }
    }

    // MARK: - Header & Compliance Status Strip

    private var addressAndStatusHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Target Site", selection: $targetHost) {
                Text("E-Hentai (表站)").tag("e-hentai.org")
                Text("ExHentai (里站)").tag("exhentai.org")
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
                        .accessibilityLabel("Loading sign-in page")
                } else {
                    Button {
                        pageError = nil
                        statusMessage = nil
                        reloadToken &+= 1
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption.weight(.semibold))
                    }
                    .accessibilityLabel("Reload sign-in page")
                }
            }

            if targetHost == "exhentai.org", detectedSession != nil, !hasValidExHentaiIgneous {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Forum sign-in detected. Tap below to open https://exhentai.org visibly so ExHentai can issue your account's igneous cookie.")
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)

                    Button {
                        statusMessage = nil
                        navigateURL = Self.exHentaiURL
                        navigateToken &+= 1
                    } label: {
                        Label("Continue to ExHentai (Verify Access)", systemImage: "arrow.right.circle.fill")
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
                    Text(targetHost == "exhentai.org"
                         ? "ExHentai session (igneous) verified. Tap Save Session to store in Keychain."
                         : "E-Hentai session detected. Tap Save Session to store in Keychain.")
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
                Text("Private non-persistent session. Sign in normally below; no Safari cookies are shared and no automated scripts are injected.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(uiColor: .secondarySystemBackground))
    }

    // MARK: - Actions

    private func handleSaveTapped() {
        if let session = detectedSession {
            if targetHost == "exhentai.org", !hasValidExHentaiIgneous {
                saveImmediatelyOnNextInspection = true
                inspectCookiesToken &+= 1
            } else {
                commitSession(session)
            }
        } else {
            saveImmediatelyOnNextInspection = true
            inspectCookiesToken &+= 1
        }
    }

    private func commitSession(_ session: DetectedSession) {
        let memberID = session.memberID
        let passHash = session.passHash
        let igneous = session.igneous
        let chosenHost = targetHost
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

private struct EphemeralLoginWebView: UIViewRepresentable {
    let initialURL: URL
    let reloadToken: Int
    let navigateURL: URL?
    let navigateToken: Int
    let inspectCookiesToken: Int
    let onNavigationStateChanged: @MainActor (_ host: String?, _ isLoading: Bool, _ errorMessage: String?) -> Void
    let onCookiesEvaluated: @MainActor (_ session: AccountWebSignInSheet.DetectedSession?, _ wasManualCheck: Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onNavigationStateChanged: onNavigationStateChanged,
            onCookiesEvaluated: onCookiesEvaluated
        )
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        configuration.websiteDataStore.httpCookieStore.add(context.coordinator)

        context.coordinator.lastReloadToken = reloadToken
        context.coordinator.lastNavigateToken = navigateToken
        context.coordinator.lastInspectCookiesToken = inspectCookiesToken

        let request = URLRequest(url: initialURL, cachePolicy: .reloadIgnoringLocalCacheData)
        webView.load(request)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.onNavigationStateChanged = onNavigationStateChanged
        context.coordinator.onCookiesEvaluated = onCookiesEvaluated

        if context.coordinator.lastNavigateToken != navigateToken, let url = navigateURL {
            context.coordinator.lastNavigateToken = navigateToken
            webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
        }

        if context.coordinator.lastReloadToken != reloadToken {
            context.coordinator.lastReloadToken = reloadToken
            if webView.url != nil {
                webView.reload()
            } else {
                webView.load(URLRequest(url: initialURL, cachePolicy: .reloadIgnoringLocalCacheData))
            }
        }

        if context.coordinator.lastInspectCookiesToken != inspectCookiesToken {
            context.coordinator.lastInspectCookiesToken = inspectCookiesToken
            context.coordinator.inspectCookies(
                in: webView.configuration.websiteDataStore.httpCookieStore,
                wasManualCheck: true
            )
        }
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.navigationDelegate = nil
        webView.configuration.websiteDataStore.httpCookieStore.remove(coordinator)
        webView.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKHTTPCookieStoreObserver {
        var onNavigationStateChanged: @MainActor (_ host: String?, _ isLoading: Bool, _ errorMessage: String?) -> Void
        var onCookiesEvaluated: @MainActor (_ session: AccountWebSignInSheet.DetectedSession?, _ wasManualCheck: Bool) -> Void

        var lastReloadToken: Int = 0
        var lastNavigateToken: Int = 0
        var lastInspectCookiesToken: Int = 0

        init(
            onNavigationStateChanged: @escaping @MainActor (_ host: String?, _ isLoading: Bool, _ errorMessage: String?) -> Void,
            onCookiesEvaluated: @escaping @MainActor (_ session: AccountWebSignInSheet.DetectedSession?, _ wasManualCheck: Bool) -> Void
        ) {
            self.onNavigationStateChanged = onNavigationStateChanged
            self.onCookiesEvaluated = onCookiesEvaluated
        }

        // Enforce HTTPS-only navigation
        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction
        ) async -> WKNavigationActionPolicy {
            guard let url = navigationAction.request.url else {
                return .cancel
            }
            let scheme = url.scheme?.lowercased() ?? ""
            if scheme == "https" || scheme == "about" {
                return .allow
            }
            return .cancel
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            onNavigationStateChanged(webView.url?.host, true, nil)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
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
            cookieStore.getAllCookies { [weak self] cookies in
                let session = Self.extractEHSession(from: cookies)
                Task { @MainActor [weak self] in
                    self?.onCookiesEvaluated(session, wasManualCheck)
                }
            }
        }

        private func handleNavigationError(_ error: any Error, host: String?) {
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
                onNavigationStateChanged(host, false, nil)
                return
            }
            onNavigationStateChanged(host, false, LogRedactor.redact(error.localizedDescription))
        }

        private nonisolated static func extractEHSession(
            from cookies: [HTTPCookie]
        ) -> AccountWebSignInSheet.DetectedSession? {
            var memberID: String?
            var passHash: String?
            var igneous: String?

            for cookie in cookies {
                let domain = cookie.domain.lowercased()
                let isAllowedDomain = domain == "e-hentai.org"
                    || domain.hasSuffix(".e-hentai.org")
                    || domain == "exhentai.org"
                    || domain.hasSuffix(".exhentai.org")
                guard isAllowedDomain else { continue }

                if let expiresDate = cookie.expiresDate, expiresDate <= Date() {
                    continue
                }

                let value = cookie.value.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !value.isEmpty, value != "0", value.lowercased() != "deleted" else {
                    continue
                }

                switch cookie.name {
                case "ipb_member_id":
                    memberID = value
                case "ipb_pass_hash":
                    passHash = value
                case "igneous":
                    if value.lowercased() != "mystery" {
                        igneous = value
                    }
                default:
                    break
                }
            }

            guard let memberID, let passHash else {
                return nil
            }
            return AccountWebSignInSheet.DetectedSession(
                memberID: memberID,
                passHash: passHash,
                igneous: igneous
            )
        }
    }
}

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
        NavigationStack {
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
                    .ignoresSafeArea(edges: .bottom)
                }
            }
            .navigationTitle(
                l10n.t(
                    en: "Site Settings (uconfig.php)",
                    zhHans: "站点设置 (uconfig.php)",
                    zhHant: "站點設定 (uconfig.php)",
                    ja: "サイト設定 (uconfig.php)"
                )
            )
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(l10n.done) {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        pageError = nil
                        reloadToken &+= 1
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(!hasLoadedCredentials)
                    .accessibilityLabel(l10n.refresh)
                }
            }
            .task {
                let loaded = await store.liveService.loadSession()
                self.credentials = loaded
                self.currentHost = loaded?.host ?? store.activeLiveHost
                self.hasLoadedCredentials = true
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
        .background(Color(uiColor: .secondarySystemBackground))
    }
}

private struct EphemeralSiteSettingsWebView: UIViewRepresentable {
    let targetURL: URL
    let host: String
    let credentials: EHSessionCredentials?
    let reloadToken: Int
    let onNavigationStateChanged: @MainActor (_ host: String?, _ isLoading: Bool, _ errorMessage: String?) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onNavigationStateChanged: onNavigationStateChanged)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        context.coordinator.lastReloadToken = reloadToken

        let cookies = Self.makeSessionCookies(credentials: credentials, host: host)
        let urlToLoad = targetURL
        let cookieStore = configuration.websiteDataStore.httpCookieStore

        Task { @MainActor in
            for cookie in cookies {
                await cookieStore.setCookie(cookie)
            }
            webView.load(URLRequest(url: urlToLoad, cachePolicy: .reloadIgnoringLocalCacheData))
        }

        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.onNavigationStateChanged = onNavigationStateChanged
        if context.coordinator.lastReloadToken != reloadToken {
            context.coordinator.lastReloadToken = reloadToken
            if webView.url != nil {
                webView.reload()
            } else {
                webView.load(URLRequest(url: targetURL, cachePolicy: .reloadIgnoringLocalCacheData))
            }
        }
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.navigationDelegate = nil
        webView.stopLoading()
    }

    private static func makeSessionCookies(credentials: EHSessionCredentials?, host: String) -> [HTTPCookie] {
        guard let credentials else { return [] }
        let domain = ".\(host)"
        var pairs: [(String, String)] = [
            ("ipb_member_id", credentials.memberID),
            ("ipb_pass_hash", credentials.passHash)
        ]
        if let igneous = credentials.igneous?.trimmingCharacters(in: .whitespacesAndNewlines),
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

        init(onNavigationStateChanged: @escaping @MainActor (_ host: String?, _ isLoading: Bool, _ errorMessage: String?) -> Void) {
            self.onNavigationStateChanged = onNavigationStateChanged
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction
        ) async -> WKNavigationActionPolicy {
            guard let url = navigationAction.request.url else {
                return .cancel
            }
            let scheme = url.scheme?.lowercased() ?? ""
            if scheme == "about" {
                return .allow
            }
            guard scheme == "https", let host = url.host?.lowercased() else {
                return .cancel
            }
            let allowed = host == "e-hentai.org"
                || host.hasSuffix(".e-hentai.org")
                || host == "exhentai.org"
                || host.hasSuffix(".exhentai.org")
            return allowed ? .allow : .cancel
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            onNavigationStateChanged(webView.url?.host, true, nil)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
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
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
                onNavigationStateChanged(host, false, nil)
                return
            }
            onNavigationStateChanged(host, false, LogRedactor.redact(error.localizedDescription))
        }
    }
}
