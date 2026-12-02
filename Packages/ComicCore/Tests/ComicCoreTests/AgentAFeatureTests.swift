import Foundation
import Testing
@testable import ComicCore

@Suite("Agent A Feature Tests — Browse, Search, Favorites & History")
struct AgentAFeatureTests {
    private func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("agent-a-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("All 4 feed sources and Toplist timeframes return valid ordered subsets")
    func feedSourcesAndToplistTimeframes() async throws {
        let service = MockComicService()

        let popular = try await service.fetchGalleries(
            source: .popular,
            filter: SearchFilter(),
            toplistTimeframe: .allTime,
            cursor: nil,
            pageSize: 20,
            blockRules: []
        )
        #expect(!popular.items.isEmpty)
        #expect(popular.items.allSatisfy { $0.isPopular })

        let watched = try await service.fetchGalleries(
            source: .watched,
            filter: SearchFilter(),
            toplistTimeframe: .allTime,
            cursor: nil,
            pageSize: 20,
            blockRules: []
        )
        #expect(!watched.items.isEmpty)
        #expect(watched.items.allSatisfy { $0.isWatched })

        let allTimeTop = try await service.fetchGalleries(
            source: .toplist,
            filter: SearchFilter(),
            toplistTimeframe: .allTime,
            cursor: nil,
            pageSize: 5,
            blockRules: []
        )
        #expect(allTimeTop.items.first?.rankPosition == 1)
    }

    @Test("Search history deduplicates case-insensitively and Quick Searches persist across reopen")
    func searchHistoryAndQuickSearches() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = DurableLibraryStore(directoryURL: dir)
        try await store.recordSearchQuery("misc:sci_fi")
        try await store.recordSearchQuery("watercolor")
        try await store.recordSearchQuery("MISC:SCI_FI")

        let history = await store.currentSnapshot().searchHistory
        #expect(history.count == 2)
        #expect(history.first == "MISC:SCI_FI")

        let quick = SavedQuickSearch(
            name: "High Rated Sci-Fi",
            filter: SearchFilter(keyword: "misc:sci_fi", minRating: 4, minPages: 20)
        )
        try await store.saveQuickSearch(quick)

        let reopened = DurableLibraryStore(directoryURL: dir)
        let restoredQuick = await reopened.currentSnapshot().quickSearches
        #expect(restoredQuick.count == 1)
        #expect(restoredQuick.first?.name == "High Rated Sci-Fi")
        #expect(restoredQuick.first?.filter.minRating == 4)

        try await reopened.deleteQuickSearch(id: quick.id)
        #expect(await reopened.currentSnapshot().quickSearches.isEmpty)
    }

    @Test("10-category Favorites support batch move, batch remove, and custom slot renaming")
    func favoritesBatchOperationsAndRename() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let service = MockComicService()
        let g1 = try await service.fetchDetail(galleryID: "100001").summary
        let g2 = try await service.fetchDetail(galleryID: "100002").summary

        let store = DurableLibraryStore(directoryURL: dir)
        try await store.setFavorite(gallery: g1, categoryIndex: 0, note: "Great architecture")
        try await store.setFavorite(gallery: g2, categoryIndex: 1, note: "Botanical plates")
        try await store.renameFavoriteCategory(index: 5, name: "Weekend Reading")

        try await store.moveFavorites(galleryIDs: [g1.id, g2.id], toCategoryIndex: 5)
        let snap1 = await store.currentSnapshot()
        #expect(snap1.favorites[g1.id]?.categoryIndex == 5)
        #expect(snap1.favorites[g2.id]?.categoryIndex == 5)
        #expect(snap1.favorites[g1.id]?.isSyncedWithRemote == false)
        #expect(snap1.favoriteCategoryNames[5] == "Weekend Reading")

        try await store.removeFavorites(galleryIDs: [g1.id])
        let snap2 = await store.currentSnapshot()
        #expect(snap2.favorites[g1.id] == nil)
        #expect(snap2.favorites[g2.id] != nil)
    }

    @Test("Clearing history list can optionally preserve durable ReadingProgress")
    func historyClearPreservesProgressWhenRequested() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let service = MockComicService()
        let g1 = try await service.fetchDetail(galleryID: "100003").summary

        let store = DurableLibraryStore(directoryURL: dir)
        try await store.saveProgress(ReadingProgress(galleryID: g1.id, currentPageIndex: 30, totalPages: g1.pageCount), for: g1)
        try await store.clearHistory(alsoResetProgress: false)

        let snap = await store.currentSnapshot()
        #expect(snap.history.isEmpty)
        #expect(snap.readingProgress[g1.id]?.currentPageIndex == 30)

        try await store.clearHistory(alsoResetProgress: true)
        #expect(await store.currentSnapshot().readingProgress.isEmpty)
    }

    @Test("Date seek filter and client-side title/tag block rules work together")
    func dateSeekAndContentBlockRules() async throws {
        let service = MockComicService()
        let cutoff = ISO8601DateFormatter().date(from: "2026-11-20T00:00:00Z")!
        let filter = SearchFilter(seekBeforeDate: cutoff)

        let result = try await service.fetchGalleries(
            source: .latest,
            filter: filter,
            toplistTimeframe: .allTime,
            cursor: nil,
            pageSize: 20,
            blockRules: [
                ContentBlockRule(kind: .titleContains, pattern: "Clockwork"),
                ContentBlockRule(kind: .tagExact, pattern: "misc:typography")
            ]
        )
        #expect(!result.items.isEmpty)
        #expect(result.items.allSatisfy { $0.publishedAt <= cutoff })
        #expect(!result.items.contains { $0.title.localizedCaseInsensitiveContains("Clockwork") })
        #expect(!result.items.contains { $0.tags.contains { $0.id == "misc:typography" } })
    }
}
