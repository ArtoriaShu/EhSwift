import ComicCore
import Foundation
import SwiftUI

// MARK: - Live In-App Localization (System / 简体中文 / 繁體中文 / English / 日本語)

public struct L10n: Sendable, Equatable {
    public enum ResolvedCode: String, Sendable {
        case zhHans
        case zhHant
        case en
        case ja
    }

    public let code: ResolvedCode

    public init(language: AppLanguage) {
        switch language {
        case .zhHans:
            self.code = .zhHans
        case .zhHant:
            self.code = .zhHant
        case .english:
            self.code = .en
        case .japanese:
            self.code = .ja
        case .system:
            let preferred = Locale.preferredLanguages.first?.lowercased() ?? "en"
            if preferred.hasPrefix("zh-hant") || preferred.hasPrefix("zh-tw") || preferred.hasPrefix("zh-hk") {
                self.code = .zhHant
            } else if preferred.hasPrefix("zh") {
                self.code = .zhHans
            } else if preferred.hasPrefix("ja") {
                self.code = .ja
            } else {
                self.code = .en
            }
        }
    }

    /// SwiftUI Locale matching the selected in-app language (updates DatePicker, relative dates, system buttons, etc.).
    public var locale: Locale {
        switch code {
        case .zhHans: Locale(identifier: "zh-Hans")
        case .zhHant: Locale(identifier: "zh-Hant")
        case .en: Locale(identifier: "en")
        case .ja: Locale(identifier: "ja")
        }
    }

    public func t(en: String, zhHans: String, zhHant: String? = nil, ja: String? = nil) -> String {
        switch code {
        case .en: en
        case .zhHans: zhHans
        case .zhHant: zhHant ?? zhHans
        case .ja: ja ?? en
        }
    }

    // MARK: - Tabs & Destinations
    public func tabTitle(_ dest: RootDestination) -> String {
        switch dest {
        case .browse: t(en: "Browse", zhHans: "浏览", zhHant: "瀏覽", ja: "閲覧")
        case .favorites: t(en: "Favorites", zhHans: "收藏", zhHant: "收藏", ja: "お気に入り")
        case .history: t(en: "History", zhHans: "历史", zhHant: "歷史", ja: "履歴")
        case .downloads: t(en: "Downloads", zhHans: "下载", zhHant: "下載", ja: "ダウンロード")
        case .account: t(en: "Account", zhHans: "账号", zhHant: "帳號", ja: "アカウント")
        case .settings: t(en: "Settings", zhHans: "设置", zhHant: "設定", ja: "設定")
        }
    }

    // MARK: - Feed Sources & Timeframes
    public func feedTitle(_ source: FeedSource) -> String {
        switch source {
        case .latest: t(en: "Latest", zhHans: "最新", zhHant: "最新", ja: "新着")
        case .popular: t(en: "Popular", zhHans: "热门", zhHant: "熱門", ja: "人気")
        case .toplist: t(en: "Toplist", zhHans: "排行", zhHant: "排行", ja: "ランキング")
        case .watched: t(en: "Watched", zhHans: "关注", zhHant: "關注", ja: "ウォッチ")
        }
    }

    public func timeframeTitle(_ tf: ToplistTimeframe) -> String {
        switch tf {
        case .yesterday: t(en: "Yesterday", zhHans: "昨日", zhHant: "昨日", ja: "昨日")
        case .pastMonth: t(en: "Past Month", zhHans: "近一月", zhHant: "近一月", ja: "過去1ヶ月")
        case .pastYear: t(en: "Past Year", zhHans: "近一年", zhHant: "近一年", ja: "過去1年")
        case .allTime: t(en: "All Time", zhHans: "总榜", zhHant: "總榜", ja: "全期間")
        }
    }

    // MARK: - Gallery Categories, Sort Options & Core Enums
    public func categoryTitle(_ category: GalleryCategory) -> String {
        switch category {
        case .doujinshi: t(en: "Doujinshi", zhHans: "同人志", zhHant: "同人誌", ja: "同人誌")
        case .manga: t(en: "Manga", zhHans: "漫画", zhHant: "漫畫", ja: "漫画")
        case .artistCG: t(en: "Artist CG", zhHans: "画师 CG", zhHant: "畫師 CG", ja: "画師 CG")
        case .gameCG: t(en: "Game CG", zhHans: "游戏 CG", zhHant: "遊戲 CG", ja: "ゲーム CG")
        case .western: t(en: "Western", zhHans: "西方", zhHant: "西方", ja: "欧米")
        case .nonH: t(en: "Non-H", zhHans: "全年龄", zhHant: "全年齡", ja: "非H")
        case .imageSet: t(en: "Image Set", zhHans: "图集", zhHant: "圖集", ja: "画像集")
        case .cosplay: t(en: "Cosplay", zhHans: "Cosplay", zhHant: "Cosplay", ja: "コスプレ")
        case .asianPorn: t(en: "Asian", zhHans: "亚洲", zhHant: "亞洲", ja: "アジア")
        case .misc: t(en: "Misc", zhHans: "杂项", zhHant: "雜項", ja: "その他")
        }
    }

    public func sortOptionTitle(_ option: BrowseSortOption) -> String {
        switch option {
        case .newest: t(en: "Newest", zhHans: "最新", zhHant: "最新", ja: "新着順")
        case .highestRated: t(en: "Highest Rated", zhHans: "评分最高", zhHant: "評分最高", ja: "評価順")
        case .mostPages: t(en: "Most Pages", zhHans: "页数最多", zhHant: "頁數最多", ja: "ページ数順")
        case .titleAscending: t(en: "Title A–Z", zhHans: "标题 A–Z", zhHant: "標題 A–Z", ja: "タイトル昇順")
        }
    }

    public func serviceModeTitle(_ mode: ServiceMode) -> String {
        switch mode {
        case .mockSanitized:
            t(en: "Mock Mode (Offline Fixtures)", zhHans: "模拟模式（离线示例）", zhHant: "模擬模式（離線範例）", ja: "モックモード（オフライン）")
        case .authorizedProduction:
            t(en: "Live E-Hentai (HTTPS)", zhHans: "E-Hentai 实时模式 (HTTPS)", zhHant: "E-Hentai 即時模式 (HTTPS)", ja: "ライブ E-Hentai (HTTPS)")
        }
    }

    public func browseDensityTitle(_ density: BrowseDensity) -> String {
        switch density {
        case .detailedList: t(en: "Detailed List", zhHans: "详细列表", zhHant: "詳細清單", ja: "詳細リスト")
        case .compactGrid: t(en: "Compact Grid", zhHans: "紧凑网格", zhHant: "精簡網格", ja: "コンパクトグリッド")
        case .waterfall: t(en: "Waterfall", zhHans: "瀑布流", zhHant: "瀑布流", ja: "ウォーターフォール")
        }
    }

    public func readerTapZoneTitle(_ preset: ReaderTapZonePreset) -> String {
        switch preset {
        case .standard:
            t(en: "Standard (Left / Menu / Right)", zhHans: "标准（左 / 菜单 / 右）", zhHant: "標準（左 / 選單 / 右）", ja: "標準（左 / メニュー / 右）")
        case .oneHandedRight:
            t(en: "One-Handed Right", zhHans: "右手单手（右侧与底部下一页）", zhHant: "右手單手（右側與底部下一頁）", ja: "右手片手モード")
        case .oneHandedLeft:
            t(en: "One-Handed Left", zhHans: "左手单手（左侧与底部下一页）", zhHant: "左手單手（左側與底部下一頁）", ja: "左手片手モード")
        case .vertical:
            t(en: "Vertical (Top Prev / Bottom Next)", zhHans: "上下点击（上页 / 菜单 / 下页）", zhHant: "上下點擊（上頁 / 選單 / 下頁）", ja: "上下（上:前へ / 下:次へ）")
        }
    }

    public func readerPageFitTitle(_ mode: ReaderPageFitMode) -> String {
        switch mode {
        case .fitScreen: t(en: "Fit Screen", zhHans: "适应屏幕", zhHant: "適應螢幕", ja: "画面に合わせる")
        case .fitWidth: t(en: "Fit Width", zhHans: "适应宽度", zhHant: "適應寬度", ja: "幅に合わせる")
        case .fitHeight: t(en: "Fit Height", zhHans: "适应高度", zhHant: "適應高度", ja: "高さに合わせる")
        }
    }

    public func readerBackdropTitle(_ backdrop: ReaderBackdrop) -> String {
        switch backdrop {
        case .pureBlack: t(en: "Pure Black (OLED)", zhHans: "纯黑 (OLED)", zhHant: "純黑 (OLED)", ja: "ピュアブラック (OLED)")
        case .charcoal: t(en: "Charcoal", zhHans: "炭灰", zhHant: "炭灰", ja: "チャコール")
        case .followSystem: t(en: "Follow System", zhHans: "跟随系统", zhHant: "跟隨系統", ja: "システムに合わせる")
        }
    }

    public func downloadLabelTitle(_ raw: String) -> String {
        switch raw {
        case "Default": t(en: "Default", zhHans: "默认", zhHant: "預設", ja: "デフォルト")
        case "Reading List": t(en: "Reading List", zhHans: "待读列表", zhHant: "待讀清單", ja: "リーディングリスト")
        case "Short Reads": t(en: "Short Reads", zhHans: "短篇精选", zhHant: "短篇精選", ja: "短編")
        case "Archive": t(en: "Archive", zhHans: "归档", zhHant: "歸檔", ja: "アーカイブ")
        case "Local CBZ": t(en: "Local CBZ", zhHans: "本地 CBZ", zhHant: "本機 CBZ", ja: "ローカル CBZ")
        default: raw
        }
    }

    public func favoriteCategoryDisplayName(_ category: FavoriteCategory) -> String {
        if category.name == "Favorites \(category.index)" {
            return t(
                en: "Favorites \(category.index)",
                zhHans: "收藏夹 \(category.index)",
                zhHant: "收藏夾 \(category.index)",
                ja: "お気に入り \(category.index)"
            )
        }
        return category.name
    }

    public func filterValidationError(_ filter: SearchFilter) -> String? {
        if let minP = filter.minPages, minP < 1 {
            return t(en: "Minimum pages must be at least 1.", zhHans: "最少页数不能小于 1。", zhHant: "最少頁數不能小於 1。", ja: "最小ページ数は1以上にしてください。")
        }
        if let maxP = filter.maxPages, maxP < 1 {
            return t(en: "Maximum pages must be at least 1.", zhHans: "最多页数不能小于 1。", zhHant: "最多頁數不能小於 1。", ja: "最大ページ数は1以上にしてください。")
        }
        if let minP = filter.minPages, let maxP = filter.maxPages, minP > maxP {
            return t(
                en: "Minimum pages (\(minP)) cannot exceed maximum pages (\(maxP)).",
                zhHans: "最少页数 (\(minP)) 不能大于最多页数 (\(maxP))。",
                zhHant: "最少頁數 (\(minP)) 不能大於最多頁數 (\(maxP))。",
                ja: "最小ページ数 (\(minP)) は最大ページ数 (\(maxP)) 以下にしてください。"
            )
        }
        if filter.includedCategories.isEmpty {
            return t(en: "Select at least one category.", zhHans: "请至少选择一个分类。", zhHant: "請至少選擇一個分類。", ja: "カテゴリを1つ以上選択してください。")
        }
        return nil
    }

    public func serviceErrorMessage(_ error: ComicServiceError) -> String {
        switch error {
        case .networkUnavailable:
            return t(
                en: "Network connection is unavailable. Offline downloads remain readable.",
                zhHans: "当前网络不可用，已下载的离线内容仍可正常阅读。",
                zhHant: "目前網路無法連線，已下載的離線內容仍可正常閱讀。",
                ja: "ネットワークに接続できません。オフライン保存済み作品は引き続き閲覧できます。"
            )
        case .timeout:
            return t(
                en: "The request timed out. Please try again.",
                zhHans: "请求超时，请重试。",
                zhHant: "請求逾時，請重試。",
                ja: "リクエストがタイムアウトしました。もう一度お試しください。"
            )
        case .unauthorized:
            return t(
                en: "Authorization required. Please sign in under Settings → Account.",
                zhHans: "需要登录授权。请前往「设置 → 账号」登录。",
                zhHant: "需要登入授權。請前往「設定 → 帳號」登入。",
                ja: "認証が必要です。「設定 → アカウント」からサインインしてください。"
            )
        case .sessionExpired:
            return t(
                en: "Your session has expired. Please sign in again.",
                zhHans: "登录会话已过期，请重新登录。",
                zhHant: "登入連線已過期，請重新登入。",
                ja: "セッションの有効期限が切れました。再度サインインしてください。"
            )
        case .quotaExceeded:
            return t(
                en: "Image viewing limit (509) reached. Active downloads have been paused.",
                zhHans: "已触发图片浏览配额上限 (509)，进行中的下载已自动暂停。",
                zhHant: "已觸發圖片瀏覽配額上限 (509)，進行中的下載已自動暫停。",
                ja: "画像閲覧上限 (509) に達しました。ダウンロードを一時停止しました。"
            )
        case .rateLimited(let seconds):
            if let seconds {
                return t(
                    en: "Rate limited by server. Please wait \(seconds)s before retrying.",
                    zhHans: "请求过于频繁，请等待 \(seconds) 秒后重试。",
                    zhHant: "請求過於頻繁，請等待 \(seconds) 秒後重試。",
                    ja: "レート制限に達しました。\(seconds) 秒後に再試行してください。"
                )
            }
            return t(
                en: "Rate limited by server. Please retry shortly.",
                zhHans: "请求过于频繁，请稍后重试。",
                zhHant: "請求過於頻繁，請稍後重試。",
                ja: "レート制限に達しました。しばらくしてから再試行してください。"
            )
        case .storageQuotaExceeded(let req, let avail):
            return t(
                en: "Insufficient offline storage quota (needed \(req / 1_048_576) MB, available \(avail / 1_048_576) MB).",
                zhHans: "离线存储空间不足（需要 \(req / 1_048_576) MB，剩余 \(avail / 1_048_576) MB）。",
                zhHant: "離線儲存空間不足（需要 \(req / 1_048_576) MB，剩餘 \(avail / 1_048_576) MB）。",
                ja: "オフライン容量が不足しています（必要 \(req / 1_048_576) MB、空き \(avail / 1_048_576) MB）。"
            )
        case .contentWarningRequired:
            return t(
                en: "This gallery requires an explicit content-warning acknowledgement on the site.",
                zhHans: "该画廊在站点上设置了内容警告，本应用不会静默绕过。",
                zhHant: "該畫廊在站點上設有內容警告，本應用程式不會靜默繞過。",
                ja: "このギャラリーにはサイト側でコンテンツ警告が設定されています。"
            )
        case .serviceBlocked(let reason):
            return t(
                en: "Service access blocked: \(reason)",
                zhHans: "服务访问受限：\(reason)",
                zhHant: "服務存取受限：\(reason)",
                ja: "アクセスが制限されました: \(reason)"
            )
        case .notFound(let detail):
            return t(
                en: "Requested content was not found (\(detail)).",
                zhHans: "未找到请求的内容 (\(detail))。",
                zhHant: "找不到請求的內容 (\(detail))。",
                ja: "要求されたコンテンツが見つかりません (\(detail))。"
            )
        case .corruptImage(let pageIndex):
            return t(
                en: "Page \(pageIndex + 1) image data could not be decoded.",
                zhHans: "第 \(pageIndex + 1) 页图片解码失败。",
                zhHant: "第 \(pageIndex + 1) 頁圖片解碼失敗。",
                ja: "\(pageIndex + 1) ページ目の画像をデコードできませんでした。"
            )
        case .invalidFilter(let msg):
            return msg
        case .notConfiguredForProduction(let reason):
            return reason
        case .cancelled:
            return t(en: "Request cancelled.", zhHans: "请求已取消。", zhHant: "請求已取消。", ja: "リクエストはキャンセルされました。")
        case .unknown(let msg):
            return msg.isEmpty
                ? t(en: "An unexpected error occurred.", zhHans: "发生未知错误。", zhHant: "發生未知錯誤。", ja: "予期しないエラーが発生しました。")
                : msg
        }
    }

    public func localArchiveErrorMessage(_ error: LocalArchiveError) -> String {
        switch error {
        case .invalidZipFormat:
            return t(
                en: "The file is not a valid ZIP / CBZ archive.",
                zhHans: "该文件不是有效的 ZIP / CBZ 归档。",
                zhHant: "該檔案不是有效的 ZIP / CBZ 歸檔。",
                ja: "有効な ZIP / CBZ アーカイブではありません。"
            )
        case .unsupportedCompression(let method):
            return t(
                en: "Unsupported ZIP compression method (\(method)).",
                zhHans: "不支持的 ZIP 压缩算法（\(method)）。",
                zhHant: "不支援的 ZIP 壓縮演算法（\(method)）。",
                ja: "未対応の ZIP 圧縮方式です（\(method)）。"
            )
        case .decompressionFailed:
            return t(
                en: "Failed to decompress or decode an image entry inside the archive.",
                zhHans: "归档内图片条目解压或解码失败。",
                zhHant: "歸檔內圖片項目解壓或解碼失敗。",
                ja: "アーカイブ内の画像の展開またはデコードに失敗しました。"
            )
        case .checksumMismatch:
            return t(
                en: "Archive entry failed integrity (CRC-32 / size) verification.",
                zhHans: "归档文件未通过完整性校验（CRC-32 或大小不匹配）。",
                zhHant: "歸檔檔案未通過完整性驗證（CRC-32 或大小不符）。",
                ja: "アーカイブの整合性チェック（CRC-32 / サイズ）に失敗しました。"
            )
        case .archiveTooLarge:
            return t(
                en: "Archive exceeds safe memory, storage quota, or ZIP32 size limits.",
                zhHans: "归档体积超出安全内存、存储配额或 ZIP32 大小上限。",
                zhHant: "歸檔體積超出安全記憶體、儲存配額或 ZIP32 大小上限。",
                ja: "アーカイブが安全なメモリ・容量上限または ZIP32 制限を超えています。"
            )
        case .noImagesFound:
            return t(
                en: "No supported comic image pages were found inside the archive.",
                zhHans: "归档内未找到受支持的漫画图片页面。",
                zhHant: "歸檔內未找到受支援的漫畫圖片頁面。",
                ja: "アーカイブ内にサポートされている画像ページが見つかりませんでした。"
            )
        }
    }

    public func localizedErrorMessage(_ error: Error) -> String {
        if let serviceErr = error as? ComicServiceError {
            return serviceErrorMessage(serviceErr)
        }
        if let archiveErr = error as? LocalArchiveError {
            return localArchiveErrorMessage(archiveErr)
        }
        return LogRedactor.redact(error.localizedDescription)
    }

    // MARK: - Common Actions & Sections
    public var searchPrompt: String { t(en: "Search title, artist, or tag:name", zhHans: "搜索标题、画师或 tag:标签", zhHant: "搜尋標題、畫師或 tag:標籤", ja: "タイトル・作者・tag:タグで検索") }
    public var loadMore: String { t(en: "Load More", zhHans: "加载更多", zhHant: "載入更多", ja: "もっと読み込む") }
    public var retry: String { t(en: "Retry", zhHans: "重试", zhHant: "重試", ja: "再試行") }
    public var cancel: String { t(en: "Cancel", zhHans: "取消", zhHant: "取消", ja: "キャンセル") }
    public var done: String { t(en: "Done", zhHans: "完成", zhHant: "完成", ja: "完了") }
    public var save: String { t(en: "Save", zhHans: "保存", zhHant: "儲存", ja: "保存") }
    public var apply: String { t(en: "Apply", zhHans: "应用", zhHant: "套用", ja: "適用") }
    public var delete: String { t(en: "Delete", zhHans: "删除", zhHant: "刪除", ja: "削除") }
    public var clear: String { t(en: "Clear", zhHans: "清空", zhHant: "清空", ja: "消去") }
    public var refresh: String { t(en: "Refresh", zhHans: "刷新", zhHant: "重新整理", ja: "更新") }
    public var clearFilters: String { t(en: "Clear Filters", zhHans: "清除筛选", zhHant: "清除篩選", ja: "フィルター解除") }
    public var resetFilters: String { t(en: "Reset Filters", zhHans: "重置筛选", zhHant: "重設篩選", ja: "フィルターをリセット") }
    public var startReading: String { t(en: "Start Reading", zhHans: "开始阅读", zhHant: "開始閱讀", ja: "読み始める") }
    public func resumePage(_ page: Int) -> String {
        t(en: "Resume Page \(page)", zhHans: "继续第 \(page) 页", zhHant: "繼續第 \(page) 頁", ja: "\(page)ページから再開")
    }
    public var tagsTitle: String { t(en: "Tags", zhHans: "标签", zhHant: "標籤", ja: "タグ") }
    public var commentsTitle: String { t(en: "Comments", zhHans: "评论", zhHant: "評論", ja: "コメント") }
    public var previewsTitle: String { t(en: "Previews", zhHans: "预览图", zhHant: "預覽圖", ja: "プレビュー") }
    public var archiveDownload: String { t(en: "Archive Download", zhHans: "归档下载", zhHant: "歸檔下載", ja: "アーカイブDL") }
    public var loadAllComments: String { t(en: "Load All Comments", zhHans: "加载全部评论", zhHant: "載入全部評論", ja: "全コメントを読み込む") }
    public var postComment: String { t(en: "Post Comment", zhHans: "发表评论", zhHant: "發表評論", ja: "コメント投稿") }
    public var cloudScope: String { t(en: "Cloud", zhHans: "云端收藏", zhHant: "雲端收藏", ja: "クラウド") }
    public var localScope: String { t(en: "Local", zhHans: "本地收藏", zhHant: "本地收藏", ja: "ローカル") }
    public var languageLabel: String { t(en: "App Language", zhHans: "应用语言", zhHant: "應用程式語言", ja: "アプリ言語") }
    public var imageLimitsTitle: String { t(en: "Image Viewing Limits", zhHans: "图片配额 (Image Limits)", zhHant: "圖片配額 (Image Limits)", ja: "画像閲覧上限 (Image Limits)") }

    public func galleryLanguageTitle(_ raw: String) -> String {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "any", "": t(en: "Any", zhHans: "不限", zhHant: "不限", ja: "すべて")
        case "japanese": t(en: "Japanese", zhHans: "日语", zhHant: "日語", ja: "日本語")
        case "chinese": t(en: "Chinese", zhHans: "中文", zhHant: "中文", ja: "中国語")
        case "english": t(en: "English", zhHans: "英语", zhHant: "英語", ja: "英語")
        case "korean": t(en: "Korean", zhHans: "韩语", zhHant: "韓語", ja: "韓国語")
        case "french": t(en: "French", zhHans: "法语", zhHant: "法語", ja: "フランス語")
        case "german": t(en: "German", zhHans: "德语", zhHant: "德語", ja: "ドイツ語")
        case "spanish": t(en: "Spanish", zhHans: "西班牙语", zhHant: "西班牙語", ja: "スペイン語")
        case "russian": t(en: "Russian", zhHans: "俄语", zhHant: "俄語", ja: "ロシア語")
        case "speechless": t(en: "Speechless", zhHans: "无字", zhHant: "無字", ja: "セリフなし")
        case "local": t(en: "Local", zhHans: "本地", zhHant: "本機", ja: "ローカル")
        default: raw
        }
    }

    public func readingDirectionTitle(_ dir: ReadingDirection) -> String {
        switch dir {
        case .leftToRight: t(en: "Left to Right", zhHans: "从左到右", zhHant: "從左到右", ja: "左から右")
        case .rightToLeft: t(en: "Right to Left", zhHans: "从右到左", zhHant: "從右到左", ja: "右から左")
        case .verticalWebtoon: t(en: "Vertical Webtoon", zhHans: "纵向条漫", zhHant: "縱向條漫", ja: "縦スクロール")
        case .dualPageLTR: t(en: "Dual Page (LTR)", zhHans: "双页（左到右）", zhHant: "雙頁（左到右）", ja: "見開き（左→右）")
        case .dualPageRTL: t(en: "Dual Page (RTL)", zhHans: "双页（右到左）", zhHant: "雙頁（右到左）", ja: "見開き（右→左）")
        }
    }

    public func favoritesLayoutTitle(_ layout: FavoritesLayout) -> String {
        switch layout {
        case .grid2: t(en: "2-Column Grid", zhHans: "双列网格", zhHant: "雙欄網格", ja: "2列グリッド")
        case .grid3: t(en: "3-Column Compact", zhHans: "三列紧凑", zhHant: "三欄緊湊", ja: "3列コンパクト")
        case .detailedList: t(en: "Detailed List", zhHans: "详细列表", zhHant: "詳細列表", ja: "詳細リスト")
        }
    }

    public func favoritesViewStyleTitle(_ style: FavoritesViewStyle) -> String {
        switch style {
        case .folderDrawer: t(en: "Direct Grid + Folder Picker", zhHans: "分组抽屉直出", zhHant: "分組抽屜直出", ja: "フォルダー切替＋直表示")
        case .albumBookshelf: t(en: "Folder Bookshelf", zhHans: "相簿文件夹书架", zhHant: "相簿資料夾書架", ja: "アルバム風フォルダー")
        }
    }
}

// MARK: - SwiftUI Environment Key for Automatic L10n Propagation

private struct AppL10nEnvironmentKey: EnvironmentKey {
    static let defaultValue: L10n = L10n(language: .system)
}

public extension EnvironmentValues {
    var appL10n: L10n {
        get { self[AppL10nEnvironmentKey.self] }
        set { self[AppL10nEnvironmentKey.self] = newValue }
    }
}
