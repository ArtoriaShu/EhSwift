import ComicCore
import SwiftUI

// MARK: - Favorites View (Cloud Favorites via favorites.php + Local 10-Slot Favorites)

public struct FavoritesView: View {
    private enum FavoritesScope: String, CaseIterable, Identifiable {
        case cloud = "Cloud"
        case local = "Local"
        var id: String { rawValue }
    }

    @Bindable var store: AppStore
    let heroNamespace: Namespace.ID
    let isSplitMode: Bool

    @State private var scope: FavoritesScope = .cloud
    @State private var selectedCategoryIndex: Int? = nil // nil = All
    @State private var searchText: String = ""
    @State private var isSelecting = false
    @State private var selectedIDs: Set<String> = []
    @State private var showMoveSheet = false
    @State private var showWebSignIn = false

    public init(store: AppStore, heroNamespace: Namespace.ID, isSplitMode: Bool) {
        self.store = store
        self.heroNamespace = heroNamespace
        self.isSplitMode = isSplitMode
    }

    private var isLiveMode: Bool {
        store.settings.serviceMode == .authorizedProduction
    }

    private var isSignedIn: Bool {
        if case .authorized = store.sessionStatus { return true }
        return false
    }

    private var effectiveScope: FavoritesScope {
        isLiveMode ? scope : .local
    }

    private var activeCategories: [FavoriteCategory] {
        if effectiveScope == .cloud, !store.cloudFavoriteCategories.isEmpty {
            return store.cloudFavoriteCategories
        }
        return store.favoriteCategories
    }

    private var localFavoritesForActiveMode: [FavoriteRecord] {
        store.favorites.values
            .filter { record in
                // Prevent mock fixture IDs from polluting Live Mode Local Favorites
                if isLiveMode && record.gallery.token.hasPrefix("mocktok") {
                    return false
                }
                if !isLiveMode && !record.gallery.token.hasPrefix("mocktok") {
                    return false
                }
                if let slot = selectedCategoryIndex, record.categoryIndex != slot {
                    return false
                }
                let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !q.isEmpty {
                    let matchTitle = record.gallery.title.localizedCaseInsensitiveContains(q)
                    let matchNote = record.note.localizedCaseInsensitiveContains(q)
                    let matchTag = record.gallery.tags.contains { $0.name.localizedCaseInsensitiveContains(q) }
                    return matchTitle || matchNote || matchTag
                }
                return true
            }
            .sorted { $0.favoritedAt > $1.favoritedAt }
    }

    public var body: some View {
        VStack(spacing: 0) {
            if isLiveMode {
                Picker("Favorites Source", selection: $scope) {
                    Text(store.l10n.cloudScope).tag(FavoritesScope.cloud)
                    Text(store.l10n.localScope).tag(FavoritesScope.local)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 4)
            }

            categoryFilterBar

            if effectiveScope == .cloud {
                cloudFavoritesContent
            } else {
                localFavoritesContent
            }

            if isSelecting && !selectedIDs.isEmpty {
                batchActionBar
            }
        }
        .navigationTitle(store.l10n.tabTitle(.favorites))
        .searchable(text: $searchText, prompt: effectiveScope == .cloud ? "Search cloud favorites" : "Filter local favorites or notes")
        .onSubmit(of: .search) {
            if effectiveScope == .cloud {
                Task { await store.loadCloudFavorites(categoryIndex: selectedCategoryIndex, query: searchText, reset: true) }
            }
        }
        .onChange(of: searchText) { _, newValue in
            if newValue.isEmpty && effectiveScope == .cloud && isSignedIn {
                Task { await store.loadCloudFavorites(categoryIndex: selectedCategoryIndex, query: "", reset: true) }
            }
        }
        .onChange(of: selectedCategoryIndex) { _, newSlot in
            if effectiveScope == .cloud && isSignedIn {
                Task { await store.loadCloudFavorites(categoryIndex: newSlot, query: searchText, reset: true) }
            }
        }
        .onChange(of: scope) { _, newScope in
            isSelecting = false
            selectedIDs.removeAll()
            if newScope == .cloud && isLiveMode && isSignedIn {
                Task { await store.loadCloudFavorites(categoryIndex: selectedCategoryIndex, query: searchText, reset: true) }
            }
        }
        .onChange(of: store.settings.serviceMode) { _, _ in
            selectedCategoryIndex = nil
            if isLiveMode && isSignedIn && scope == .cloud {
                Task { await store.loadCloudFavorites(categoryIndex: nil, query: searchText, reset: true) }
            }
        }
        .task {
            if isLiveMode && isSignedIn && scope == .cloud {
                if case .idle = store.cloudFavoritesState {
                    await store.loadCloudFavorites(categoryIndex: selectedCategoryIndex, query: searchText, reset: true)
                }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if effectiveScope == .cloud {
                    Menu {
                        Picker(
                            store.l10n.t(en: "Cloud Sort Order", zhHans: "云端排序方式", zhHant: "雲端排序方式", ja: "並び替え"),
                            selection: Binding(
                                get: { store.cloudFavoriteSortOrder },
                                set: { newOrder in
                                    store.cloudFavoriteSortOrder = newOrder
                                    Task { await store.loadCloudFavorites(categoryIndex: selectedCategoryIndex, query: searchText, reset: true) }
                                }
                            )
                        ) {
                            Text(store.l10n.t(en: "Favorited Time", zhHans: "按收藏时间", zhHant: "按收藏時間", ja: "お気に入り日時")).tag(CloudFavoriteSortOrder.favoritedTime)
                            Text(store.l10n.t(en: "Published Time", zhHans: "按发布时间", zhHant: "按發布時間", ja: "投稿日時")).tag(CloudFavoriteSortOrder.publishedTime)
                        }
                        Button {
                            Task { await store.loadCloudFavorites(categoryIndex: selectedCategoryIndex, query: searchText, reset: true) }
                        } label: {
                            Label(store.l10n.refresh, systemImage: "arrow.clockwise")
                        }
                    } label: {
                        Label("Sort & Refresh", systemImage: "arrow.up.arrow.down.circle")
                    }
                    .disabled(!isSignedIn)

                    Button(isSelecting ? store.l10n.done : store.l10n.t(en: "Select", zhHans: "多选", zhHant: "多選", ja: "選択")) {
                        isSelecting.toggle()
                        if !isSelecting { selectedIDs.removeAll() }
                    }
                    .disabled(!isSignedIn)
                } else {
                    Button(isSelecting ? store.l10n.done : store.l10n.t(en: "Select", zhHans: "多选", zhHant: "多選", ja: "選択")) {
                        isSelecting.toggle()
                        if !isSelecting { selectedIDs.removeAll() }
                    }
                    .disabled(localFavoritesForActiveMode.isEmpty && !isSelecting)
                }
            }
        }
        .sheet(isPresented: $showWebSignIn) {
            AccountWebSignInSheet(initialTargetHost: store.activeLiveHost) { memberID, passHash, igneous, chosenHost in
                Task {
                    _ = await store.saveLiveEHSession(
                        memberID: memberID,
                        passHash: passHash,
                        igneous: igneous,
                        username: "Member \(memberID)",
                        host: chosenHost
                    )
                    await store.loadCloudFavorites(categoryIndex: selectedCategoryIndex, query: searchText, reset: true)
                }
            }
        }
        .confirmationDialog("Move \(selectedIDs.count) Favorite(s)", isPresented: $showMoveSheet) {
            ForEach(activeCategories) { cat in
                Button(cat.name) {
                    let ids = selectedIDs
                    let isCloud = effectiveScope == .cloud
                    selectedIDs.removeAll()
                    isSelecting = false
                    Task {
                        if isCloud {
                            _ = await store.batchModifyCloudFavorites(ids: ids, action: "fav\(cat.index)")
                            await store.loadCloudFavorites(categoryIndex: selectedCategoryIndex, query: searchText, reset: true)
                        } else {
                            await store.moveFavorites(ids: ids, toCategory: cat.index)
                        }
                    }
                }
            }
            Button(store.l10n.cancel, role: .cancel) {}
        }
    }

    // MARK: - Cloud Favorites View

    @ViewBuilder
    private var cloudFavoritesContent: some View {
        if !isSignedIn {
            ContentUnavailableView {
                Label("Sign In for Cloud Favorites", systemImage: "person.crop.circle.badge.exclamationmark")
            } description: {
                Text("Sign in with your account to load your 10 cloud favorite categories from favorites.php, or switch to Local Favorites above.")
            } actions: {
                Button("Sign In via Web") {
                    showWebSignIn = true
                }
                .buttonStyle(.borderedProminent)

                Button("View Local Favorites") {
                    scope = .local
                }
                .buttonStyle(.bordered)
            }
        } else {
            switch store.cloudFavoritesState {
            case .idle, .loading:
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Loading cloud favorites…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            case .empty(let message):
                ContentUnavailableView {
                    Label("No Cloud Favorites", systemImage: "heart")
                } description: {
                    Text(message)
                } actions: {
                    Button("Refresh") {
                        Task { await store.loadCloudFavorites(categoryIndex: selectedCategoryIndex, query: searchText, reset: true) }
                    }
                    .buttonStyle(.bordered)
                }

            case .failed(let error):
                ContentUnavailableView {
                    Label("Could Not Load Cloud Favorites", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error.localizedDescription)
                } actions: {
                    Button("Retry") {
                        Task { await store.loadCloudFavorites(categoryIndex: selectedCategoryIndex, query: searchText, reset: true) }
                    }
                    .buttonStyle(.borderedProminent)

                    if error == .unauthorized || error == .sessionExpired {
                        Button("Sign In Again") {
                            showWebSignIn = true
                        }
                        .buttonStyle(.bordered)
                    }
                }

            case .loaded(let items):
                List {
                    Section {
                        ForEach(items) { gallery in
                            cloudGalleryRow(gallery)
                        }
                    }

                    if store.cloudFavoritesNextCursor != nil {
                        Section {
                            HStack {
                                Spacer()
                                if store.isLoadingMoreCloudFavorites {
                                    ProgressView("Loading more…")
                                } else {
                                    Button("Load More") {
                                        Task { await store.loadCloudFavorites(categoryIndex: selectedCategoryIndex, query: searchText, reset: false) }
                                    }
                                }
                                Spacer()
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .refreshable {
                    await store.loadCloudFavorites(categoryIndex: selectedCategoryIndex, query: searchText, reset: true)
                }
            }
        }
    }

    @ViewBuilder
    private func cloudGalleryRow(_ gallery: GallerySummary) -> some View {
        let rowBody = HStack(spacing: 12) {
            if isSelecting {
                Image(systemName: selectedIDs.contains(gallery.id) ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selectedIDs.contains(gallery.id) ? Color.accentColor : .secondary)
                    .font(.title3)
            }

            Color.clear
                .frame(width: 58, height: 82)
                .overlay {
                    SyntheticCoverArtwork(gallery: gallery)
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 5) {
                Text(gallery.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)

                HStack(spacing: 8) {
                    Text(gallery.category.displayName)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .foregroundStyle(Color.categoryAccent(for: gallery.category))
                        .background(Color.categoryAccent(for: gallery.category).opacity(0.14), in: Capsule())

                    Text("\(gallery.pageCount) P")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)

                    Label(String(format: "%.1f", gallery.rating), systemImage: "star.fill")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.orange)
                }

                Text(gallery.uploader)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }

        if isSelecting {
            Button {
                if selectedIDs.contains(gallery.id) {
                    selectedIDs.remove(gallery.id)
                } else {
                    selectedIDs.insert(gallery.id)
                }
            } label: {
                rowBody
            }
            .buttonStyle(.plain)
        } else if isSplitMode {
            Button {
                store.selectedGallery = gallery
            } label: {
                rowBody
            }
            .buttonStyle(.plain)
        } else {
            NavigationLink(value: gallery) {
                rowBody
            }
        }
    }

    // MARK: - Local Favorites View

    @ViewBuilder
    private var localFavoritesContent: some View {
        if localFavoritesForActiveMode.isEmpty {
            ContentUnavailableView(
                "No Local Favorites",
                systemImage: "heart",
                description: Text(selectedCategoryIndex == nil
                    ? "Tap the heart button on any gallery to save it locally on this device."
                    : "No local galleries saved in \(store.favoriteCategoryName(for: selectedCategoryIndex ?? 0)).")
            )
        } else {
            List {
                Section {
                    ForEach(localFavoritesForActiveMode) { record in
                        localFavoriteRow(record)
                    }
                } footer: {
                    Text(isLiveMode
                        ? "Stored locally on this device. Switch to Cloud above to view your synced server favorites."
                        : "Mock Mode: Favorites are persisted durably on device.")
                }
            }
            .listStyle(.insetGrouped)
        }
    }

    private var categoryFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                let allCount: Int = if effectiveScope == .cloud {
                    store.cloudFavoriteCounts.values.reduce(0, +)
                } else {
                    store.favorites.values.filter { isLiveMode ? !$0.gallery.token.hasPrefix("mocktok") : $0.gallery.token.hasPrefix("mocktok") }.count
                }

                categoryChip(
                    title: allCount > 0 ? "All (\(allCount))" : "All",
                    color: .accentColor,
                    isSelected: selectedCategoryIndex == nil
                ) {
                    selectedCategoryIndex = nil
                }

                ForEach(activeCategories) { cat in
                    let count: Int = if effectiveScope == .cloud {
                        store.cloudFavoriteCounts[cat.index] ?? 0
                    } else {
                        store.favorites.values.filter {
                            $0.categoryIndex == cat.index &&
                            (isLiveMode ? !$0.gallery.token.hasPrefix("mocktok") : $0.gallery.token.hasPrefix("mocktok"))
                        }.count
                    }
                    categoryChip(
                        title: "\(cat.name) (\(count))",
                        color: Color.favoriteSlotColor(cat.colorToken),
                        isSelected: selectedCategoryIndex == cat.index
                    ) {
                        selectedCategoryIndex = cat.index
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    private func categoryChip(title: String, color: Color, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            ComicHaptics.selection()
            action()
        } label: {
            Text(title)
                .font(.caption.weight(isSelected ? .semibold : .regular))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .foregroundStyle(isSelected ? .white : .primary)
                .background(isSelected ? color : Color(uiColor: .secondarySystemFill), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func localFavoriteRow(_ record: FavoriteRecord) -> some View {
        let rowBody = HStack(spacing: 12) {
            if isSelecting {
                Image(systemName: selectedIDs.contains(record.id) ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selectedIDs.contains(record.id) ? Color.accentColor : .secondary)
                    .font(.title3)
            }

            Color.clear
                .frame(width: 58, height: 82)
                .overlay {
                    SyntheticCoverArtwork(gallery: record.gallery)
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(record.gallery.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)

                HStack(spacing: 6) {
                    Text(store.favoriteCategoryName(for: record.categoryIndex))
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.pink.opacity(0.14), in: Capsule())
                        .foregroundStyle(.pink)
                    Text("\(record.gallery.pageCount) P")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                if !record.note.isEmpty {
                    Text(record.note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }

        if isSelecting {
            Button {
                if selectedIDs.contains(record.id) {
                    selectedIDs.remove(record.id)
                } else {
                    selectedIDs.insert(record.id)
                }
            } label: {
                rowBody
            }
            .buttonStyle(.plain)
        } else if isSplitMode {
            Button {
                store.selectedGallery = record.gallery
            } label: {
                rowBody
            }
            .buttonStyle(.plain)
            .swipeActions {
                Button(role: .destructive) {
                    Task { await store.toggleFavorite(gallery: record.gallery) }
                } label: {
                    Label("Remove", systemImage: "heart.slash")
                }
            }
        } else {
            NavigationLink(value: record.gallery) {
                rowBody
            }
            .swipeActions {
                Button(role: .destructive) {
                    Task { await store.toggleFavorite(gallery: record.gallery) }
                } label: {
                    Label("Remove", systemImage: "heart.slash")
                }
            }
        }
    }

    private var batchActionBar: some View {
        HStack {
            Button("Move (\(selectedIDs.count))") {
                showMoveSheet = true
            }
            .buttonStyle(.borderedProminent)

            Spacer()

            Button("Remove (\(selectedIDs.count))", role: .destructive) {
                let ids = selectedIDs
                let isCloud = effectiveScope == .cloud
                selectedIDs.removeAll()
                isSelecting = false
                Task {
                    if isCloud {
                        _ = await store.batchModifyCloudFavorites(ids: ids, action: "delete")
                        await store.loadCloudFavorites(categoryIndex: selectedCategoryIndex, query: searchText, reset: true)
                    } else {
                        await store.removeFavorites(ids: ids)
                    }
                }
            }
            .buttonStyle(.bordered)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }
}
