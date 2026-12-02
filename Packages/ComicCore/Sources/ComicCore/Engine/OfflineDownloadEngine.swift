import Foundation

// MARK: - User-Initiated Offline Download Engine (Pause / Cancel / Retry / Quota / Restart Recovery)

public actor OfflineDownloadEngine {
    private let storageRoot: URL
    private let libraryStore: DurableLibraryStore
    private var maxQuotaBytes: Int64
    private var maxConcurrentPages: Int
    private var requestDelayMs: Int
    private var lastRequestSlotAt: Date = .distantPast
    private var quotaCircuitTripped: Bool = false
    private var tasks: [String: OfflineDownloadTask] = [:]
    private var activeRunners: [String: Task<Void, Never>] = [:]

    public init(
        storageRoot: URL,
        libraryStore: DurableLibraryStore,
        maxQuotaBytes: Int64 = 2 * 1024 * 1024 * 1024,
        maxConcurrentPages: Int = 3,
        requestDelayMs: Int = 1000
    ) {
        self.storageRoot = storageRoot
        self.libraryStore = libraryStore
        self.maxQuotaBytes = max(16 * 1024, maxQuotaBytes)
        self.maxConcurrentPages = max(1, min(maxConcurrentPages, 6))
        self.requestDelayMs = max(0, min(requestDelayMs, 5000))
        try? FileManager.default.createDirectory(at: storageRoot, withIntermediateDirectories: true)
    }

    public func updateQuotaBytes(_ newQuota: Int64) {
        maxQuotaBytes = max(16 * 1024, newQuota)
    }

    public func updateRateLimit(concurrency: Int, delayMs: Int) {
        self.maxConcurrentPages = max(1, min(concurrency, 6))
        self.requestDelayMs = max(0, min(delayMs, 5000))
    }

    public func currentRateLimit() -> (concurrency: Int, delayMs: Int) {
        (maxConcurrentPages, requestDelayMs)
    }

    public func isQuotaCircuitTripped() -> Bool {
        quotaCircuitTripped
    }

    public func clearQuotaCircuitFlag() {
        quotaCircuitTripped = false
    }

    /// Rehydrates persisted tasks on launch. Any previously `.downloading` task transitions cleanly
    /// to `.paused` so the app NEVER performs unprompted background crawling on launch!
    public func restorePersistedTasks() async {
        let persisted = await libraryStore.currentSnapshot().offlineTasks
        var restored: [String: OfflineDownloadTask] = [:]
        for (id, var task) in persisted {
            if task.status == .downloading {
                task.status = .paused
                task.updatedAt = Date()
                try? await libraryStore.saveOfflineTask(task)
            }
            restored[id] = task
        }
        self.tasks = restored
    }

    public func allTasks() -> [OfflineDownloadTask] {
        tasks.values.sorted { $0.createdAt > $1.createdAt }
    }

    public func task(for galleryID: String) -> OfflineDownloadTask? {
        tasks[galleryID]
    }

    public func totalStoredBytes() -> Int64 {
        tasks.values.reduce(0) { $0 + $1.bytesStored }
    }

    public func localPageAsset(galleryID: String, pageIndex: Int) -> ComicPageAsset? {
        let url = pageFileURL(galleryID: galleryID, pageIndex: pageIndex)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return ComicPageAsset(
            galleryID: galleryID,
            pageIndex: pageIndex,
            data: data,
            pixelWidth: 1200,
            pixelHeight: 1700,
            isOfflineLocal: true
        )
    }

    @discardableResult
    public func enqueueDownload(
        gallery: GallerySummary,
        label: String = "Default",
        service: any ComicServiceProtocol
    ) async throws -> OfflineDownloadTask {
        let available = max(0, maxQuotaBytes - totalStoredBytes())
        // Check quota using conservative per-page estimate when starting a fresh download
        let minimumExpected = Int64(gallery.pageCount) * 4096
        if minimumExpected > available {
            throw ComicServiceError.storageQuotaExceeded(requiredBytes: minimumExpected, availableBytes: available)
        }

        var existing = tasks[gallery.id] ?? OfflineDownloadTask(gallery: gallery, status: .queued, label: label)
        existing.label = label
        existing.status = .downloading
        existing.lastErrorMessage = nil
        existing.failedPages.removeAll()
        existing.updatedAt = Date()
        tasks[gallery.id] = existing
        quotaCircuitTripped = false
        try await libraryStore.saveOfflineTask(existing)

        startRunner(for: gallery.id, service: service)
        return existing
    }

    public func pause(galleryID: String) async {
        activeRunners[galleryID]?.cancel()
        activeRunners.removeValue(forKey: galleryID)
        guard var task = tasks[galleryID], task.status == .downloading || task.status == .queued else { return }
        task.status = .paused
        task.updatedAt = Date()
        tasks[galleryID] = task
        try? await libraryStore.saveOfflineTask(task)
    }

    public func resume(galleryID: String, service: any ComicServiceProtocol) async {
        guard var task = tasks[galleryID],
              task.status == .paused || task.status == .failed || task.status == .cancelled else { return }
        task.status = .downloading
        task.lastErrorMessage = nil
        task.failedPages.removeAll()
        task.updatedAt = Date()
        tasks[galleryID] = task
        quotaCircuitTripped = false
        try? await libraryStore.saveOfflineTask(task)
        startRunner(for: galleryID, service: service)
    }

    public func cancel(galleryID: String) async {
        activeRunners[galleryID]?.cancel()
        activeRunners.removeValue(forKey: galleryID)
        guard var task = tasks[galleryID] else { return }
        task.status = .cancelled
        task.updatedAt = Date()
        tasks[galleryID] = task
        try? await libraryStore.saveOfflineTask(task)
    }

    public func deleteDownload(galleryID: String, removeFiles: Bool = true) async {
        activeRunners[galleryID]?.cancel()
        activeRunners.removeValue(forKey: galleryID)
        tasks.removeValue(forKey: galleryID)
        try? await libraryStore.removeOfflineTask(galleryID: galleryID)
        if removeFiles {
            let dir = galleryDirectory(galleryID: galleryID)
            try? FileManager.default.removeItem(at: dir)
        }
    }

    public func moveLabel(galleryID: String, label: String) async {
        guard var task = tasks[galleryID] else { return }
        task.label = label
        task.updatedAt = Date()
        tasks[galleryID] = task
        try? await libraryStore.saveOfflineTask(task)
    }

    public func waitForTaskToSettle(galleryID: String) async {
        await activeRunners[galleryID]?.value
    }

    public func clearAllDownloads() async {
        for (_, runner) in activeRunners {
            runner.cancel()
        }
        activeRunners.removeAll()
        for id in Array(tasks.keys) {
            try? await libraryStore.removeOfflineTask(galleryID: id)
            try? FileManager.default.removeItem(at: galleryDirectory(galleryID: id))
        }
        tasks.removeAll()
    }

    /// Imports an extracted `.zip` / `.cbz` archive (from E-Hentai archiver or local iOS Files) directly
    /// into offline storage as a completed, zero-network readable gallery.
    @discardableResult
    public func importExtractedPages(
        gallery: GallerySummary,
        pages: [(filename: String, data: Data)],
        label: String = "Archive"
    ) async throws -> OfflineDownloadTask {
        let totalSize = pages.reduce(Int64(0)) { $0 + Int64($1.data.count) }
        let available = max(0, maxQuotaBytes - totalStoredBytes())
        if totalSize > available {
            throw ComicServiceError.storageQuotaExceeded(requiredBytes: totalSize, availableBytes: available)
        }

        let dir = galleryDirectory(galleryID: gallery.id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var completed: Set<Int> = []
        for (idx, page) in pages.enumerated() {
            let dest = pageFileURL(galleryID: gallery.id, pageIndex: idx)
            try page.data.write(to: dest, options: [.atomic])
            completed.insert(idx)
        }

        let hydratedGallery = GallerySummary(
            id: gallery.id,
            token: gallery.token,
            title: gallery.title,
            subtitle: gallery.subtitle,
            category: gallery.category,
            uploader: gallery.uploader,
            publishedAt: gallery.publishedAt,
            pageCount: max(1, pages.count),
            fileSizeBytes: totalSize,
            language: gallery.language,
            rating: gallery.rating,
            ratingCount: gallery.ratingCount,
            coverAspectRatio: gallery.coverAspectRatio,
            coverPalette: gallery.coverPalette,
            coverStyle: gallery.coverStyle,
            coverURL: gallery.coverURL,
            isPopular: gallery.isPopular,
            rankPosition: gallery.rankPosition,
            isWatched: gallery.isWatched,
            initialFavoriteCategory: gallery.initialFavoriteCategory,
            tags: gallery.tags,
            comments: gallery.comments
        )

        let task = OfflineDownloadTask(
            gallery: hydratedGallery,
            status: .completed,
            completedPages: completed,
            failedPages: [],
            label: label,
            bytesStored: totalSize,
            lastErrorMessage: nil,
            createdAt: Date(),
            updatedAt: Date()
        )
        tasks[gallery.id] = task
        try await libraryStore.saveOfflineTask(task)
        return task
    }

    /// Exports an offline gallery into a standard `.cbz` file in temporary directory for iOS Share / Files.
    public func exportCBZArchive(galleryID: String) throws -> URL {
        guard let task = tasks[galleryID] else {
            throw ComicServiceError.notFound(galleryID)
        }
        var entries: [(filename: String, data: Data)] = []
        for idx in task.completedPages.sorted() {
            let fileURL = pageFileURL(galleryID: galleryID, pageIndex: idx)
            guard let data = try? Data(contentsOf: fileURL), !data.isEmpty else { continue }
            let ext = Self.detectImageExtension(data)
            entries.append((filename: String(format: "%04d.%@", idx + 1, ext), data: data))
        }
        guard !entries.isEmpty else {
            throw LocalArchiveError.noImagesFound
        }
        let cbzData = LocalArchiveManager.createCBZArchive(pages: entries)
        let safeTitle = task.gallery.title
            .replacingOccurrences(of: #"[/\\:*?"<>|]"#, with: "_", options: .regularExpression)
            .prefix(64)
        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(safeTitle.isEmpty ? galleryID : String(safeTitle)).cbz")
        try cbzData.write(to: outURL, options: [.atomic])
        return outURL
    }

    private static func detectImageExtension(_ data: Data) -> String {
        let header = [UInt8](data.prefix(12))
        if header.count >= 3, header[0] == 0xFF, header[1] == 0xD8, header[2] == 0xFF { return "jpg" }
        if header.count >= 4, header[0] == 0x89, header[1] == 0x50, header[2] == 0x4E, header[3] == 0x47 { return "png" }
        if header.count >= 12, header[0] == 0x52, header[1] == 0x49, header[8] == 0x57, header[9] == 0x45 { return "webp" }
        if header.count >= 3, header[0] == 0x47, header[1] == 0x49, header[2] == 0x46 { return "gif" }
        return "jpg"
    }

    // MARK: - Execution Worker (Configurable Concurrency + Delay Pacing + Global 509 Circuit Breaker)

    private func startRunner(for galleryID: String, service: any ComicServiceProtocol) {
        activeRunners[galleryID]?.cancel()
        let runner = Task {
            await self.runDownloadLoop(galleryID: galleryID, service: service)
        }
        activeRunners[galleryID] = runner
    }

    /// Actor-serialized pacing slot for configurable download rate limiting.
    private func reserveRequestSlot() async throws {
        // Skip pacing in offline Mock Mode so local tests & mock saves remain instantaneous
        let delayMs = requestDelayMs
        guard delayMs > 0 else { return }
        let now = Date()
        let nextAllowed = lastRequestSlotAt.addingTimeInterval(Double(delayMs) / 1000.0)
        if nextAllowed > now {
            lastRequestSlotAt = nextAllowed
            let sleepSeconds = nextAllowed.timeIntervalSince(now)
            let sleepNs = UInt64((sleepSeconds * 1_000_000_000).rounded())
            try await Task.sleep(nanoseconds: sleepNs)
        } else {
            lastRequestSlotAt = now
        }
    }

    private enum PageFetchOutcome: Sendable {
        case downloaded(pageIndex: Int, asset: ComicPageAsset)
        case quotaExceeded(ComicServiceError)
        case cancelled
        case failed(pageIndex: Int, message: String)
    }

    private func runDownloadLoop(galleryID: String, service: any ComicServiceProtocol) async {
        defer { activeRunners.removeValue(forKey: galleryID) }

        guard let initial = tasks[galleryID] else { return }
        let dir = galleryDirectory(galleryID: galleryID)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let pendingPages = (0..<initial.gallery.pageCount).filter { !initial.completedPages.contains($0) }
        let concurrency = max(1, min(maxConcurrentPages, 6))
        let applyDelay = service.mode != .mockSanitized

        var nextIndex = 0

        await withTaskGroup(of: PageFetchOutcome.self) { group in
            func enqueueNextIfPossible() {
                guard nextIndex < pendingPages.count else { return }
                let pageIndex = pendingPages[nextIndex]
                nextIndex += 1
                group.addTask {
                    do {
                        if applyDelay {
                            try await self.reserveRequestSlot()
                        }
                        if Task.isCancelled { return .cancelled }
                        let asset = try await service.fetchPageAsset(galleryID: galleryID, pageIndex: pageIndex)
                        return .downloaded(pageIndex: pageIndex, asset: asset)
                    } catch let error as ComicServiceError where error == .quotaExceeded {
                        return .quotaExceeded(error)
                    } catch is CancellationError {
                        return .cancelled
                    } catch let error as ComicServiceError where error == .cancelled {
                        return .cancelled
                    } catch {
                        return .failed(pageIndex: pageIndex, message: error.localizedDescription)
                    }
                }
            }

            for _ in 0..<min(concurrency, pendingPages.count) {
                enqueueNextIfPossible()
            }

            while let outcome = await group.next() {
                if Task.isCancelled {
                    group.cancelAll()
                    return
                }
                guard let current = tasks[galleryID], current.status == .downloading else {
                    group.cancelAll()
                    return
                }

                switch outcome {
                case .downloaded(let pageIndex, let asset):
                    if totalStoredBytes() + Int64(asset.byteCount) > maxQuotaBytes {
                        var stopped = current
                        stopped.status = .failed
                        stopped.lastErrorMessage = ComicServiceError.storageQuotaExceeded(
                            requiredBytes: Int64(asset.byteCount),
                            availableBytes: max(0, maxQuotaBytes - totalStoredBytes())
                        ).localizedDescription
                        stopped.updatedAt = Date()
                        tasks[galleryID] = stopped
                        try? await libraryStore.saveOfflineTask(stopped)
                        group.cancelAll()
                        return
                    }

                    let destURL = pageFileURL(galleryID: galleryID, pageIndex: pageIndex)
                    do {
                        try asset.data.write(to: destURL, options: [.atomic])
                        var updated = current
                        updated.completedPages.insert(pageIndex)
                        updated.failedPages.remove(pageIndex)
                        updated.bytesStored += Int64(asset.byteCount)
                        updated.updatedAt = Date()
                        tasks[galleryID] = updated
                        try? await libraryStore.saveOfflineTask(updated)
                    } catch {
                        var updated = current
                        updated.failedPages.insert(pageIndex)
                        updated.lastErrorMessage = error.localizedDescription
                        updated.updatedAt = Date()
                        tasks[galleryID] = updated
                        try? await libraryStore.saveOfflineTask(updated)
                    }
                    enqueueNextIfPossible()

                case .quotaExceeded(let error):
                    // Global 509 Circuit Breaker: immediately cancel & pause ALL active downloads
                    group.cancelAll()
                    await tripQuotaCircuitBreaker(error: error)
                    return

                case .cancelled:
                    continue

                case .failed(let pageIndex, let message):
                    var updated = current
                    updated.failedPages.insert(pageIndex)
                    updated.lastErrorMessage = message
                    updated.updatedAt = Date()
                    tasks[galleryID] = updated
                    try? await libraryStore.saveOfflineTask(updated)
                    enqueueNextIfPossible()
                }
            }
        }

        guard var finished = tasks[galleryID], finished.status == .downloading else { return }
        if finished.failedPages.isEmpty && finished.completedPages.count == finished.gallery.pageCount {
            finished.status = .completed
            finished.lastErrorMessage = nil
        } else {
            finished.status = .failed
        }
        finished.updatedAt = Date()
        tasks[galleryID] = finished
        try? await libraryStore.saveOfflineTask(finished)
    }

    /// Global 509 Image Quota Circuit Breaker.
    /// Immediately cancels all active runners and pauses every downloading/queued task.
    private func tripQuotaCircuitBreaker(error: ComicServiceError) async {
        quotaCircuitTripped = true
        for (_, runner) in activeRunners {
            runner.cancel()
        }
        activeRunners.removeAll()
        let now = Date()
        for (id, var task) in tasks where task.status == .downloading || task.status == .queued {
            task.status = .paused
            task.lastErrorMessage = error.localizedDescription
            task.updatedAt = now
            tasks[id] = task
            try? await libraryStore.saveOfflineTask(task)
        }
    }

    private func galleryDirectory(galleryID: String) -> URL {
        let safeID = galleryID.replacingOccurrences(of: "/", with: "_")
        return storageRoot.appendingPathComponent(safeID, isDirectory: true)
    }

    private func pageFileURL(galleryID: String, pageIndex: Int) -> URL {
        galleryDirectory(galleryID: galleryID)
            .appendingPathComponent(String(format: "%06d.page", pageIndex + 1))
    }
}
