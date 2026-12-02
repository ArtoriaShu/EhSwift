import Foundation
import Testing
@testable import ComicCore

@Suite("ComicCore Core Vertical Slice & Reliability Tests")
struct ComicCoreTests {
    private func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("comic-core-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("MockCatalogFixture loads all 20 synthetic galleries and 10 favorite categories")
    func fixtureLoadsDeterministically() async throws {
        let service = MockComicService()
        let categories = await service.favoriteCategories
        #expect(categories.count == 10)

        let page1 = try await service.fetchGalleries(
            source: .latest,
            filter: SearchFilter(),
            toplistTimeframe: .allTime,
            cursor: nil,
            pageSize: 10,
            blockRules: []
        )
        #expect(page1.items.count == 10)
        #expect(page1.totalCount == 20)
        #expect(page1.nextCursor == "10")
        #expect(page1.sourceMode == .mockSanitized)

        let page2 = try await service.fetchGalleries(
            source: .latest,
            filter: SearchFilter(),
            toplistTimeframe: .allTime,
            cursor: page1.nextCursor,
            pageSize: 10,
            blockRules: []
        )
        #expect(page2.items.count == 10)
        #expect(page2.nextCursor == nil)
        #expect(Set(page1.items.map(\.id)).isDisjoint(with: Set(page2.items.map(\.id))))
    }

    @Test("SearchFilter validation, category bitmask, tag queries, and content block rules")
    func searchFilterAndBlockRules() async throws {
        var invalid = SearchFilter(minPages: 50, maxPages: 10)
        #expect(invalid.validationError() != nil)
        invalid.includedCategories = []
        #expect(invalid.validationError() != nil)

        // Category bitmask matches the 10-bit exclusion mask
        let onlyManga = GalleryCategory.excludedMask(for: [.manga])
        #expect((onlyManga & GalleryCategory.manga.bitMask) == 0)
        #expect((onlyManga & GalleryCategory.doujinshi.bitMask) != 0)

        let service = MockComicService()
        let tagFilter = SearchFilter(keyword: "misc:architecture")
        let result = try await service.fetchGalleries(
            source: .latest,
            filter: tagFilter,
            toplistTimeframe: .allTime,
            cursor: nil,
            pageSize: 20,
            blockRules: []
        )
        #expect(result.items.count >= 2)
        #expect(result.items.allSatisfy { $0.tags.contains { $0.name == "architecture" } })

        // Apply uploader block rule
        let blocked = try await service.fetchGalleries(
            source: .latest,
            filter: tagFilter,
            toplistTimeframe: .allTime,
            cursor: nil,
            pageSize: 20,
            blockRules: [ContentBlockRule(kind: .uploaderExact, pattern: "studio_kurogane")]
        )
        #expect(!blocked.items.contains { $0.uploader == "studio_kurogane" })
    }

    @Test("Durable reading progress survives cache clear and store restart")
    func durableReadingProgressSurvivesCacheEviction() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let service = MockComicService()
        let gallery = try await service.fetchDetail(galleryID: "100001").summary

        let store1 = DurableLibraryStore(directoryURL: dir)
        let progress = ReadingProgress(galleryID: gallery.id, currentPageIndex: 14, totalPages: gallery.pageCount)
        try await store1.saveProgress(progress, for: gallery)

        // Evict entire image cache — reading progress must remain intact
        let cache = BoundedPageCache(maxMemoryBytes: 32_768, maxDiskBytes: 65_536, diskDirectory: dir.appendingPathComponent("cache"))
        _ = try await cache.page(galleryID: gallery.id, pageIndex: 14, totalPages: gallery.pageCount, preloadAhead: 2, service: service)
        await cache.clearAll()

        // Reopen store from disk (simulating app restart)
        let store2 = DurableLibraryStore(directoryURL: dir)
        let restored = await store2.progress(for: gallery.id)
        #expect(restored?.currentPageIndex == 14)
        let history = await store2.currentSnapshot().history
        #expect(history.first?.gallery.id == gallery.id)
    }

    @Test("BoundedPageCache enforces memory cap, handles memory warning, and cancels out-of-window prefetches")
    func boundedPageCacheAndPrefetchCancellation() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let service = MockComicService(faultConfig: MockFaultConfiguration(simulatedLatencyMs: 20))
        // Cap memory to 16 KiB (~4 pages of 4 KiB each)
        let cache = BoundedPageCache(maxMemoryBytes: 16_384, maxDiskBytes: 131_072, diskDirectory: dir.appendingPathComponent("cache"))

        for pageIndex in 0..<8 {
            _ = try await cache.page(galleryID: "100007", pageIndex: pageIndex, totalPages: 120, preloadAhead: 3, service: service)
        }
        let beforePressure = await cache.stats()
        #expect(beforePressure.memoryBytes <= 16_384)

        // Jump far ahead (page 80) so previous window prefetches cancel
        _ = try await cache.page(galleryID: "100007", pageIndex: 80, totalPages: 120, preloadAhead: 3, service: service)
        await cache.handleMemoryPressure()
        let afterPressure = await cache.stats()
        #expect(afterPressure.memoryBytes == 0)
        #expect(afterPressure.memoryEntryCount == 0)
        #expect(afterPressure.activePrefetchCount == 0)
    }

    @Test("OfflineDownloadEngine supports download, pause, restart recovery, retry, quota guard, and cleanup")
    func offlineDownloadLifecycleAndRecovery() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let service = MockComicService(faultConfig: MockFaultConfiguration(failingPageIndices: [2]))
        let store = DurableLibraryStore(directoryURL: dir)
        let engine = OfflineDownloadEngine(
            storageRoot: dir.appendingPathComponent("offline"),
            libraryStore: store,
            maxQuotaBytes: 512_000
        )

        let gallery = try await service.fetchDetail(galleryID: "100018").summary // 8 pages
        _ = try await engine.enqueueDownload(gallery: gallery, label: "Short Reads", service: service)
        await engine.waitForTaskToSettle(galleryID: gallery.id)

        // Page 2 failed intentionally -> task should be .failed with 7 completed, 1 failed
        let failedTask = await engine.task(for: gallery.id)
        #expect(failedTask?.status == .failed)
        #expect(failedTask?.failedPages == [2])
        #expect(failedTask?.completedPages.count == 7)

        // Fix fault and retry (resume) -> should finish cleanly
        await service.updateFaults(MockFaultConfiguration())
        await engine.resume(galleryID: gallery.id, service: service)
        await engine.waitForTaskToSettle(galleryID: gallery.id)

        let completedTask = await engine.task(for: gallery.id)
        #expect(completedTask?.status == .completed)
        #expect(completedTask?.completedPages.count == 8)
        let localPage = await engine.localPageAsset(galleryID: gallery.id, pageIndex: 2)
        #expect(localPage?.isOfflineLocal == true)

        // Simulate app restart with a previously downloading task -> must restore as .paused (never auto-crawl!)
        var syntheticInFlight = OfflineDownloadTask(gallery: gallery, status: .downloading)
        syntheticInFlight.completedPages = [0, 1]
        try await store.saveOfflineTask(syntheticInFlight)
        let restartedEngine = OfflineDownloadEngine(
            storageRoot: dir.appendingPathComponent("offline"),
            libraryStore: store,
            maxQuotaBytes: 512_000
        )
        await restartedEngine.restorePersistedTasks()
        let restored = await restartedEngine.task(for: gallery.id)
        #expect(restored?.status == .paused)

        // Quota guard check
        let tinyEngine = OfflineDownloadEngine(
            storageRoot: dir.appendingPathComponent("tiny"),
            libraryStore: store,
            maxQuotaBytes: 16_384
        )
        let hugeGallery = try await service.fetchDetail(galleryID: "100007").summary // 120 pages
        await #expect(throws: ComicServiceError.self) {
            _ = try await tinyEngine.enqueueDownload(gallery: hugeGallery, service: service)
        }

        // Cleanup reclaims storage
        await engine.deleteDownload(galleryID: gallery.id, removeFiles: true)
        #expect(await engine.task(for: gallery.id) == nil)
        #expect(await engine.localPageAsset(galleryID: gallery.id, pageIndex: 2) == nil)
    }

    @Test("Security: LogRedactor strips secrets and ProductionServiceBoundary rejects HTTP or unconfigured calls")
    func securityRedactionAndProductionBoundary() async throws {
        let raw = "GET /api Authorization: Bearer eyJhbGciOi.payload.sig Authorization: Basic dXNlcjpwYXNz ipb_pass_hash=deadbeef123456 cookie=igneous=xyz999 user@example.com"
        let redacted = LogRedactor.redact(raw)
        #expect(!redacted.contains("deadbeef123456"))
        #expect(!redacted.contains("xyz999"))
        #expect(!redacted.contains("eyJhbGciOi"))
        #expect(!redacted.contains("payload.sig"))
        #expect(!redacted.contains("dXNlcjpwYXNz"))
        #expect(!redacted.contains("user@example.com"))
        #expect(redacted.contains("[REDACTED]"))

        // Reject insecure HTTP endpoint
        #expect(throws: ComicServiceError.self) {
            _ = try AuthorizedEndpointConfiguration(baseURL: URL(string: "http://example.com")!, username: "reader")
        }

        // Production boundary refuses unconfigured calls without faking success
        let credStore = InMemoryCredentialStore()
        let prod = AuthorizedProductionServiceBoundary(credentialStore: credStore)
        #expect(await prod.currentSessionStatus() == .signedOut)
        await #expect(throws: ComicServiceError.self) {
            _ = try await prod.fetchGalleries(
                source: .latest,
                filter: SearchFilter(),
                toplistTimeframe: .allTime,
                cursor: nil,
                pageSize: 10,
                blockRules: []
            )
        }
    }

    @Test("ScrollHysteresisTracker avoids micro-scroll jitter and restores chrome near top")
    func scrollHysteresisAntiJitter() {
        var tracker = ScrollHysteresisTracker(topRestZone: 44, hideDeltaThreshold: 28, showDeltaThreshold: 18)
        #expect(tracker.update(offsetY: 10) == true)
        #expect(tracker.update(offsetY: 40) == true)
        // Small downward scroll (< 28pt beyond 44) stays visible
        #expect(tracker.update(offsetY: 60) == true)
        // Crosses 28pt hide threshold -> hides
        #expect(tracker.update(offsetY: 95) == false)
        // Tiny upward jitter (8pt < 18pt) stays hidden
        #expect(tracker.update(offsetY: 87) == false)
        // Deliberate upward scroll (> 18pt) shows again
        #expect(tracker.update(offsetY: 65) == true)
        // Returning to top always shows
        #expect(tracker.update(offsetY: 120) == false)
        #expect(tracker.update(offsetY: 20) == true)
    }
}
