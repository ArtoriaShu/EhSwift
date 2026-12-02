import Foundation
import Testing
@testable import ComicCore

@Suite("Agent B Feature Reliability, Security & Performance Tests")
struct AgentBFeatureTests {
    private func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("agent-b-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: - 1. 509 Quota Exceeded Automatic Safe Pause

    @Test("OfflineDownloadEngine automatically pauses on 509 quotaExceeded and resumes cleanly")
    func offlineDownload509AutoSafePause() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let service = MockComicService(
            faultConfig: MockFaultConfiguration(triggerQuotaExceededAtPage: 3)
        )
        let libraryStore = DurableLibraryStore(directoryURL: dir)
        let engine = OfflineDownloadEngine(
            storageRoot: dir.appendingPathComponent("offline", isDirectory: true),
            libraryStore: libraryStore,
            maxQuotaBytes: 2 * 1024 * 1024
        )

        let gallery = try await service.fetchDetail(galleryID: "100018").summary // 8 pages
        _ = try await engine.enqueueDownload(gallery: gallery, label: "Quota Check", service: service)
        await engine.waitForTaskToSettle(galleryID: gallery.id)

        let pausedTask = await engine.task(for: gallery.id)
        #expect(pausedTask?.status == .paused)
        #expect(pausedTask?.completedPages == Set([0, 1, 2]))
        #expect(pausedTask?.failedPages.isEmpty == true)
        #expect(pausedTask?.lastErrorMessage?.localizedCaseInsensitiveContains("quota") == true)

        // Persisted snapshot must also reflect the safe paused state
        let persistedTask = await libraryStore.currentSnapshot().offlineTasks[gallery.id]
        #expect(persistedTask?.status == .paused)

        // Clear service 509 condition and resume -> remaining 5 pages complete cleanly
        await service.updateFaults(MockFaultConfiguration())
        await engine.resume(galleryID: gallery.id, service: service)
        await engine.waitForTaskToSettle(galleryID: gallery.id)

        let completedTask = await engine.task(for: gallery.id)
        #expect(completedTask?.status == .completed)
        #expect(completedTask?.completedPages.count == gallery.pageCount)
        #expect(completedTask?.lastErrorMessage == nil)

        for pageIndex in 0..<gallery.pageCount {
            let local = await engine.localPageAsset(galleryID: gallery.id, pageIndex: pageIndex)
            #expect(local?.isOfflineLocal == true)
            #expect((local?.byteCount ?? 0) >= 4096)
        }
    }

    // MARK: - 2. Concurrent Pause/Cancel/Resume Transitions, Labels & Zero-Network Offline Lookup

    @Test("OfflineDownloadEngine handles concurrent pause/cancel/resume, label updates, and zero-network offline reads")
    func offlineDownloadTransitionsLabelsAndOfflineReads() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let service = MockComicService(
            faultConfig: MockFaultConfiguration(simulatedLatencyMs: 12)
        )
        let libraryStore = DurableLibraryStore(directoryURL: dir)
        let engine = OfflineDownloadEngine(
            storageRoot: dir.appendingPathComponent("offline", isDirectory: true),
            libraryStore: libraryStore,
            maxQuotaBytes: 4 * 1024 * 1024
        )

        let gallery = try await service.fetchDetail(galleryID: "100001").summary // 24 pages
        _ = try await engine.enqueueDownload(gallery: gallery, label: "Inbox", service: service)

        try await Task.sleep(for: .milliseconds(30))

        // Exercise rapid state transitions and label mutation
        async let pauseOp: Void = engine.pause(galleryID: gallery.id)
        async let labelOp: Void = engine.moveLabel(galleryID: gallery.id, label: "Reading Later")
        _ = await (pauseOp, labelOp)

        let pausedState = await engine.task(for: gallery.id)
        #expect(pausedState?.status == .paused)
        #expect(pausedState?.label == "Reading Later")

        await engine.cancel(galleryID: gallery.id)
        let cancelledState = await engine.task(for: gallery.id)
        #expect(cancelledState?.status == .cancelled)
        #expect(cancelledState?.label == "Reading Later")

        // Resume with zero latency and verify full completion
        await service.updateFaults(MockFaultConfiguration())
        await engine.resume(galleryID: gallery.id, service: service)
        await engine.waitForTaskToSettle(galleryID: gallery.id)

        let finished = await engine.task(for: gallery.id)
        #expect(finished?.status == .completed)
        #expect(finished?.label == "Reading Later")
        #expect(finished?.completedPages.count == gallery.pageCount)
        #expect(await engine.totalStoredBytes() >= Int64(gallery.pageCount * 4096))

        // Verify label persisted across DurableLibraryStore reload
        let reloadedStore = DurableLibraryStore(directoryURL: dir)
        #expect(await reloadedStore.currentSnapshot().offlineTasks[gallery.id]?.label == "Reading Later")

        // Verify BoundedPageCache serves offline downloaded gallery with ZERO service fetches
        let metricsBefore = await service.metricsSnapshot().pageFetches
        let cache = BoundedPageCache(
            maxMemoryBytes: 64 * 1024,
            maxDiskBytes: 128 * 1024,
            diskDirectory: dir.appendingPathComponent("cache", isDirectory: true)
        )
        let offlineAsset = try await cache.page(
            galleryID: gallery.id,
            pageIndex: 0,
            totalPages: gallery.pageCount,
            preloadAhead: 2,
            service: service,
            offlineLookup: { gID, pIdx in
                await engine.localPageAsset(galleryID: gID, pageIndex: pIdx)
            }
        )
        let metricsAfter = await service.metricsSnapshot().pageFetches
        #expect(offlineAsset.isOfflineLocal == true)
        #expect(metricsAfter == metricsBefore)
    }

    // MARK: - 3. BoundedPageCache Disk Hit, Invalidation + Reload & 120-Page Rapid Scrub Stress

    @Test("BoundedPageCache serves disk hit after memory eviction, reloads on invalidation, and caps memory across 120-page scrub")
    func boundedPageCacheDiskHitInvalidationAndScrubStress() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let service = MockComicService()
        let cache = BoundedPageCache(
            maxMemoryBytes: 32_768, // ~8 pages of 4 KiB
            maxDiskBytes: 1024 * 1024,
            diskDirectory: dir.appendingPathComponent("page-cache", isDirectory: true)
        )

        // 1. Initial load populates memory + disk (1 network fetch)
        let initial = try await cache.page(
            galleryID: "100007",
            pageIndex: 0,
            totalPages: 120,
            preloadAhead: 0,
            service: service
        )
        #expect(initial.pageIndex == 0)
        #expect(await service.metricsSnapshot().pageFetches == 1)

        // 2. Evict memory via memory warning -> disk copy remains intact
        await cache.handleMemoryPressure()
        let afterEvict = await cache.stats()
        #expect(afterEvict.memoryEntryCount == 0)
        #expect(afterEvict.memoryBytes == 0)
        #expect(afterEvict.diskBytes >= 4096)

        // 3. Re-request page 0 -> served from disk cache (0 additional service fetches!)
        let diskHit = try await cache.page(
            galleryID: "100007",
            pageIndex: 0,
            totalPages: 120,
            preloadAhead: 0,
            service: service
        )
        #expect(diskHit.data == initial.data)
        #expect(await service.metricsSnapshot().pageFetches == 1)

        // 4. Single-page invalidation removes both memory + disk -> next fetch hits service
        await cache.invalidatePage(galleryID: "100007", pageIndex: 0)
        let reloaded = try await cache.page(
            galleryID: "100007",
            pageIndex: 0,
            totalPages: 120,
            preloadAhead: 0,
            service: service
        )
        #expect(reloaded.pageIndex == 0)
        #expect(await service.metricsSnapshot().pageFetches == 2)

        // 5. 120-page rapid scrub stress test (forward, jump, backward) strictly respects memory cap
        let scrubSequence = Array(0..<120) + [95, 12, 119, 44, 0, 77, 63, 18, 108, 3]
        for (step, pageIndex) in scrubSequence.enumerated() {
            let asset = try await cache.page(
                galleryID: "100007",
                pageIndex: pageIndex,
                totalPages: 120,
                preloadAhead: 3,
                service: service
            )
            #expect(asset.pageIndex == pageIndex)
            if step % 15 == 0 {
                let stats = await cache.stats()
                #expect(stats.memoryBytes <= 32_768)
            }
        }

        await cache.cancelAllPrefetches(forGallery: "100007")
        let finalStats = await cache.stats()
        #expect(finalStats.memoryBytes <= 32_768)
        #expect(finalStats.activePrefetchCount == 0)
    }

    // MARK: - 4. AuthorizedProductionServiceBoundary Lifecycle & LogRedactor Edge Cases

    @Test("AuthorizedProductionServiceBoundary enforces credential lifecycle and LogRedactor strips all secret edge cases")
    func productionBoundaryLifecycleAndLogRedactor() async throws {
        let credStore = InMemoryCredentialStore()
        let boundary = AuthorizedProductionServiceBoundary(credentialStore: credStore)

        // Initially signed out
        #expect(await boundary.currentSessionStatus() == .signedOut)

        // Reject HTTP scheme
        #expect(throws: ComicServiceError.self) {
            _ = try AuthorizedEndpointConfiguration(
                baseURL: URL(string: "http://insecure.example.org")!,
                username: "reader_b"
            )
        }

        // Save token & configure HTTPS endpoint -> authorized status
        let config = try AuthorizedEndpointConfiguration(
            baseURL: URL(string: "https://comics.example.org")!,
            username: "reader_b"
        )
        try await credStore.saveToken("tok_valid_secret_987", forAccount: "reader_b")
        await boundary.configure(config)

        #expect(
            await boundary.currentSessionStatus()
                == .authorized(username: "reader_b", endpointHost: "comics.example.org", expiresAt: nil)
        )

        // Authorized boundary still gates live calls cleanly without faking success
        do {
            _ = try await boundary.fetchDetail(galleryID: "100001")
            Issue.record("Expected notConfiguredForProduction error on gated live detail call")
        } catch let error as ComicServiceError {
            if case .notConfiguredForProduction = error {
                // Expected
            } else {
                Issue.record("Unexpected ComicServiceError: \(error)")
            }
        }

        // Sign out (delete credentials) while config remains -> signedOut & throws .unauthorized
        try await credStore.deleteAllTokens()
        #expect(await boundary.currentSessionStatus() == .signedOut)

        do {
            _ = try await boundary.fetchPageAsset(galleryID: "100001", pageIndex: 0)
            Issue.record("Expected unauthorized error after credential deletion")
        } catch let error as ComicServiceError {
            #expect(error == .unauthorized)
        }

        // Clearing configuration returns to notConfiguredForProduction
        await boundary.configure(nil)
        do {
            _ = try await boundary.fetchGalleries(
                source: .latest,
                filter: SearchFilter(),
                toplistTimeframe: .allTime,
                cursor: nil,
                pageSize: 10,
                blockRules: []
            )
            Issue.record("Expected notConfiguredForProduction after clearing config")
        } catch let error as ComicServiceError {
            if case .notConfiguredForProduction = error {
                // Expected
            } else {
                Issue.record("Unexpected ComicServiceError: \(error)")
            }
        }

        // LogRedactor edge cases: Authorization header, standalone Bearer JWT, multi-cookie header, passwords, tokens, emails
        let rawLog = """
        GET /gallery/100007 page=12 status=200 \
        Authorization=Basic_dXNlcjpwYXNz \
        Bearer eyJhbGciOiJIUzI1NiJ9.payload_123.sig_XYZ \
        cookie: ipb_member_id=774411; ipb_pass_hash=deadbeef00112233; igneous=ign_secret_99; cf_clearance=cf_token_abc \
        password=SuperSecret!42 passwd:hunter2 token=tok_live_888 secret=my_key_777 sk=sk_val star=star_val \
        user=reader.one+test@example.org
        """
        let redacted = LogRedactor.redact(rawLog)

        #expect(redacted.contains("GET /gallery/100007 page=12 status=200"))
        #expect(redacted.contains("[REDACTED]"))
        #expect(!redacted.contains("Basic_dXNlcjpwYXNz"))
        #expect(!redacted.contains("eyJhbGciOiJIUzI1NiJ9"))
        #expect(!redacted.contains("payload_123"))
        #expect(!redacted.contains("774411"))
        #expect(!redacted.contains("deadbeef00112233"))
        #expect(!redacted.contains("ign_secret_99"))
        #expect(!redacted.contains("cf_token_abc"))
        #expect(!redacted.contains("SuperSecret!42"))
        #expect(!redacted.contains("hunter2"))
        #expect(!redacted.contains("tok_live_888"))
        #expect(!redacted.contains("my_key_777"))
        #expect(!redacted.contains("sk_val"))
        #expect(!redacted.contains("star_val"))
        #expect(!redacted.contains("reader.one+test@example.org"))
    }

    // MARK: - 5. Performance Benchmark (120-Page Load + 20-Gallery Search/Filter)

    @Test("Performance benchmark: 120-page mock gallery load + 20-gallery search/filter runs within fast budget")
    func performanceBenchmark120PagesAndCatalogQueries() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let service = MockComicService()
        let cache = BoundedPageCache(
            maxMemoryBytes: 512 * 1024,
            maxDiskBytes: 2 * 1024 * 1024,
            diskDirectory: dir.appendingPathComponent("perf-cache", isDirectory: true)
        )

        let clock = ContinuousClock()
        let elapsed = try await clock.measure {
            // Load all 120 pages of gallery 100007
            for pageIndex in 0..<120 {
                let page = try await cache.page(
                    galleryID: "100007",
                    pageIndex: pageIndex,
                    totalPages: 120,
                    preloadAhead: 2,
                    service: service
                )
                #expect(page.byteCount >= 4096)
            }

            // Run catalog search, category/rating filtering, sorting, and block rule queries across all 20 galleries
            let latestAll = try await service.fetchGalleries(
                source: .latest,
                filter: SearchFilter(sortOption: .highestRated),
                toplistTimeframe: .allTime,
                cursor: nil,
                pageSize: 20,
                blockRules: []
            )
            #expect(latestAll.totalCount == 20)

            let tagFiltered = try await service.fetchGalleries(
                source: .latest,
                filter: SearchFilter(keyword: "misc:architecture", minRating: 4),
                toplistTimeframe: .allTime,
                cursor: nil,
                pageSize: 20,
                blockRules: [ContentBlockRule(kind: .uploaderExact, pattern: "studio_kurogane")]
            )
            #expect(tagFiltered.items.allSatisfy { $0.uploader != "studio_kurogane" && $0.rating >= 4.0 })

            let popular = try await service.fetchGalleries(
                source: .popular,
                filter: SearchFilter(sortOption: .mostPages),
                toplistTimeframe: .allTime,
                cursor: nil,
                pageSize: 20,
                blockRules: []
            )
            #expect(!popular.items.isEmpty)

            let toplist = try await service.fetchGalleries(
                source: .toplist,
                filter: SearchFilter(),
                toplistTimeframe: .yesterday,
                cursor: nil,
                pageSize: 20,
                blockRules: []
            )
            #expect(!toplist.items.isEmpty)
        }

        await cache.cancelAllPrefetches(forGallery: "100007")
        #expect(elapsed < .seconds(2))
    }
}
