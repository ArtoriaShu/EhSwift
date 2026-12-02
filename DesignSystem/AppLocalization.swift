import ComicCore
import Foundation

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

    // MARK: - Common Actions & Sections
    public var searchPrompt: String { t(en: "Search title, artist, or tag:name", zhHans: "搜索标题、画师或 tag:标签", zhHant: "搜尋標題、畫師或 tag:標籤", ja: "タイトル・作者・tag:タグで検索") }
    public var loadMore: String { t(en: "Load More", zhHans: "加载更多", zhHant: "載入更多", ja: "もっと読み込む") }
    public var retry: String { t(en: "Retry", zhHans: "重试", zhHant: "重試", ja: "再試行") }
    public var cancel: String { t(en: "Cancel", zhHans: "取消", zhHant: "取消", ja: "キャンセル") }
    public var done: String { t(en: "Done", zhHans: "完成", zhHant: "完成", ja: "完了") }
    public var refresh: String { t(en: "Refresh", zhHans: "刷新", zhHant: "重新整理", ja: "更新") }
    public var clearFilters: String { t(en: "Clear Filters", zhHans: "清除筛选", zhHant: "清除篩選", ja: "フィルター解除") }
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
        case "japanese": t(en: "Japanese", zhHans: "日语", zhHant: "日語", ja: "日本語")
        case "chinese": t(en: "Chinese", zhHans: "中文", zhHant: "中文", ja: "中国語")
        case "english": t(en: "English", zhHans: "英语", zhHant: "英語", ja: "英語")
        case "korean": t(en: "Korean", zhHans: "韩语", zhHant: "韓語", ja: "韓国語")
        case "french": t(en: "French", zhHans: "法语", zhHant: "法語", ja: "フランス語")
        case "german": t(en: "German", zhHans: "德语", zhHant: "德語", ja: "ドイツ語")
        case "spanish": t(en: "Spanish", zhHans: "西班牙语", zhHant: "西班牙語", ja: "スペイン語")
        case "russian": t(en: "Russian", zhHans: "俄语", zhHant: "俄語", ja: "ロシア語")
        case "speechless": t(en: "Speechless", zhHans: "无字", zhHant: "無字", ja: "セリフなし")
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
