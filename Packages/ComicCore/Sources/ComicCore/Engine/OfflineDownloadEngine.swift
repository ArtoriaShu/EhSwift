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
    private var runnerGenerations: [String: UUID] = [:]

    // Global cross-gallery concurrency semaphore
    private var activeGlobalPageDownloads: Int = 0
    private var globalSlotWaiters: [CheckedContinuation<Void, Never>] = []

    /// Strict gallery identifier validation preventing path traversal (`..`, `/`, `\`, null bytes).
    public static func isValidGalleryID(_ id: String) -> Bool {
        guard !id.isEmpty, id.count <= 128, id != ".", id != "..", !id.contains("..") else {
            return false
        }
        return id.unicodeScalars.allSatisfy { scalar in
            let v = scalar.value
            return (v >= 0x30 && v <= 0x39) // 0-9
                || (v >= 0x41 && v <= 0x5A) // A-Z
                || (v >= 0x61 && v <= 0x7A) // a-z
                || v == 0x2D // -
                || v == 0x5F // _
                || v == 0x2E // .
        }
    }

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
            guard Self.isValidGalleryID(id), Self.isValidGalleryID(task.id) else {
                continue
            }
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
        guard pageIndex >= 0, let url = try? validatedPageFileURL(galleryID: galleryID, pageIndex: pageIndex) else {
            return nil
        }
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
        _ = try validatedGalleryDirectory(galleryID: gallery.id)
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
        runnerGenerations.removeValue(forKey: galleryID)
        activeRunners[galleryID]?.cancel()
        activeRunners.removeValue(forKey: galleryID)
        guard var task = tasks[galleryID], task.status == .downloading || task.status == .queued else { return }
        task.status = .paused
        task.updatedAt = Date()
        tasks[galleryID] = task
        try? await libraryStore.saveOfflineTask(task)
    }

    public func pauseAllActiveDownloads() async {
        let runningIDs = Array(activeRunners.keys)
        let runners = Array(activeRunners.values)
        runnerGenerations.removeAll()
        activeRunners.removeAll()
        for runner in runners {
            runner.cancel()
        }
        for runner in runners {
            await runner.value
        }
        let now = Date()
        for id in runningIDs {
            guard var task = tasks[id], task.status == .downloading || task.status == .queued else { continue }
            task.status = .paused
            task.updatedAt = now
            tasks[id] = task
            try? await libraryStore.saveOfflineTask(task)
        }
    }

    public func resume(galleryID: String, service: any ComicServiceProtocol) async {
        guard Self.isValidGalleryID(galleryID),
              var task = tasks[galleryID],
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
        runnerGenerations.removeValue(forKey: galleryID)
        activeRunners[galleryID]?.cancel()
        activeRunners.removeValue(forKey: galleryID)
        guard var task = tasks[galleryID] else { return }
        task.status = .cancelled
        task.updatedAt = Date()
        tasks[galleryID] = task
        try? await libraryStore.saveOfflineTask(task)
    }

    public func deleteDownload(galleryID: String, removeFiles: Bool = true) async {
        runnerGenerations.removeValue(forKey: galleryID)
        activeRunners[galleryID]?.cancel()
        activeRunners.removeValue(forKey: galleryID)
        tasks.removeValue(forKey: galleryID)
        try? await libraryStore.removeOfflineTask(galleryID: galleryID)
        if removeFiles, let dir = try? validatedGalleryDirectory(galleryID: galleryID) {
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
        runnerGenerations.removeAll()
        for (_, runner) in activeRunners {
            runner.cancel()
        }
        activeRunners.removeAll()
        for id in Array(tasks.keys) {
            try? await libraryStore.removeOfflineTask(galleryID: id)
            if let dir = try? validatedGalleryDirectory(galleryID: id) {
                try? FileManager.default.removeItem(at: dir)
            }
        }
        tasks.removeAll()
    }

    /// Streams extraction from a `.zip`/`.cbz` file on disk into a staging folder, verifies quota + image integrity,
    /// and atomically publishes into offline storage so failures never leave partial files behind.
    @discardableResult
    public func importArchiveFile(
        gallery: GallerySummary,
        zipFileURL: URL,
        label: String = "Archive"
    ) async throws -> OfflineDownloadTask {
        let finalDir = try validatedGalleryDirectory(galleryID: gallery.id)
        let existingBytes = tasks[gallery.id]?.bytesStored ?? 0
        let available = max(0, maxQuotaBytes - (totalStoredBytes() - existingBytes))
        guard available > 0 else {
            throw ComicServiceError.storageQuotaExceeded(requiredBytes: 1, availableBytes: 0)
        }

        let stagingDir = storageRoot.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: stagingDir) }

        var pageIndex = 0
        var completed: Set<Int> = []
        let summaryStats: (pageCount: Int, totalBytes: Int64)
        do {
            summaryStats = try LocalArchiveManager.streamImageEntries(
                fromFileAt: zipFileURL,
                maxTotalBytes: available,
                validateImages: true
            ) { _, data in
                let dest = stagingDir.appendingPathComponent(String(format: "%06d.page", pageIndex + 1))
                try data.write(to: dest, options: [.atomic])
                completed.insert(pageIndex)
                pageIndex += 1
            }
        } catch LocalArchiveError.archiveTooLarge {
            throw ComicServiceError.storageQuotaExceeded(requiredBytes: available + 1, availableBytes: available)
        }

        return try await commitStagedGallery(
            gallery: gallery,
            stagingDir: stagingDir,
            finalDir: finalDir,
            completedPages: completed,
            pageCount: summaryStats.pageCount,
            totalSize: summaryStats.totalBytes,
            label: label
        )
    }

    /// Imports an extracted `.zip` / `.cbz` archive directly into offline storage via atomic staging.
    @discardableResult
    public func importExtractedPages(
        gallery: GallerySummary,
        pages: [(filename: String, data: Data)],
        label: String = "Archive"
    ) async throws -> OfflineDownloadTask {
        let finalDir = try validatedGalleryDirectory(galleryID: gallery.id)
        let totalSize = pages.reduce(Int64(0)) { $0 + Int64($1.data.count) }
        let existingBytes = tasks[gallery.id]?.bytesStored ?? 0
        let available = max(0, maxQuotaBytes - (totalStoredBytes() - existingBytes))
        if totalSize > available {
            throw ComicServiceError.storageQuotaExceeded(requiredBytes: totalSize, availableBytes: available)
        }

        let stagingDir = storageRoot.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: stagingDir) }

        var completed: Set<Int> = []
        for (idx, page) in pages.enumerated() {
            let dest = stagingDir.appendingPathComponent(String(format: "%06d.page", idx + 1))
            try page.data.write(to: dest, options: [.atomic])
            completed.insert(idx)
        }

        return try await commitStagedGallery(
            gallery: gallery,
            stagingDir: stagingDir,
            finalDir: finalDir,
            completedPages: completed,
            pageCount: pages.count,
            totalSize: totalSize,
            label: label
        )
    }

    private func commitStagedGallery(
        gallery: GallerySummary,
        stagingDir: URL,
        finalDir: URL,
        completedPages: Set<Int>,
        pageCount: Int,
        totalSize: Int64,
        label: String
    ) async throws -> OfflineDownloadTask {
        let fm = FileManager.default
        let backupDir = storageRoot.appendingPathComponent(".backup-\(UUID().uuidString)", isDirectory: true)
        let hadExisting = fm.fileExists(atPath: finalDir.path)
        if hadExisting {
            try fm.moveItem(at: finalDir, to: backupDir)
        }
        do {
            try fm.moveItem(at: stagingDir, to: finalDir)
            let hydratedGallery = GallerySummary(
                id: gallery.id,
                token: gallery.token,
                title: gallery.title,
                subtitle: gallery.subtitle,
                category: gallery.category,
                uploader: gallery.uploader,
                publishedAt: gallery.publishedAt,
                pageCount: max(1, pageCount),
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
                completedPages: completedPages,
                failedPages: [],
                label: label,
                bytesStored: totalSize,
                lastErrorMessage: nil,
                createdAt: Date(),
                updatedAt: Date()
            )
            try await libraryStore.saveOfflineTask(task)
            tasks[gallery.id] = task
            if hadExisting {
                try? fm.removeItem(at: backupDir)
            }
            return task
        } catch {
            // Roll back on any failure so partial files are never published
            try? fm.removeItem(at: finalDir)
            if hadExisting {
                try? fm.moveItem(at: backupDir, to: finalDir)
            }
            throw error
        }
    }

    /// Streams an offline gallery into a standard `.cbz` file in temporary directory for iOS Share / Files.
    public func exportCBZArchive(galleryID: String) throws -> URL {
        guard let task = tasks[galleryID] else {
            throw ComicServiceError.notFound(galleryID)
        }
        var entries: [(filename: String, fileURL: URL)] = []
        for idx in task.completedPages.sorted() {
            let fileURL = try validatedPageFileURL(galleryID: galleryID, pageIndex: idx)
            guard FileManager.default.fileExists(atPath: fileURL.path) else { continue }
            let header = (try? FileHandle(forReadingFrom: fileURL).read(upToCount: 16)) ?? Data()
            let ext = Self.detectImageExtension(header)
            entries.append((filename: String(format: "%04d.%@", idx + 1, ext), fileURL: fileURL))
        }
        guard !entries.isEmpty else {
            throw LocalArchiveError.noImagesFound
        }
        let safeTitle = task.gallery.title
            .replacingOccurrences(of: #"[/\\:*?"<>|]"#, with: "_", options: .regularExpression)
            .prefix(64)
        let exportDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("EhSwiftCBZExport-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)
        let outURL = exportDir
            .appendingPathComponent("\(safeTitle.isEmpty ? galleryID : String(safeTitle)).cbz")
        do {
            try LocalArchiveManager.writeCBZArchive(fromFiles: entries, to: outURL)
            return outURL
        } catch {
            try? FileManager.default.removeItem(at: exportDir)
            throw error
        }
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
        let generation = UUID()
        runnerGenerations[galleryID] = generation
        let runner = Task {
            await self.runDownloadLoop(galleryID: galleryID, generation: generation, service: service)
        }
        activeRunners[galleryID] = runner
    }

    private func acquireGlobalConcurrencySlot() async {
        let cap = max(1, min(maxConcurrentPages, 6))
        if activeGlobalPageDownloads < cap {
            activeGlobalPageDownloads += 1
            return
        }
        await withCheckedContinuation { continuation in
            globalSlotWaiters.append(continuation)
        }
        activeGlobalPageDownloads += 1
    }

    private func releaseGlobalConcurrencySlot() {
        activeGlobalPageDownloads = max(0, activeGlobalPageDownloads - 1)
        if !globalSlotWaiters.isEmpty {
            let next = globalSlotWaiters.removeFirst()
            next.resume()
        }
    }

    /// Actor-serialized pacing slot for configurable download rate limiting.
    private func reserveRequestSlot() async throws {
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

    private func runDownloadLoop(galleryID: String, generation: UUID, service: any ComicServiceProtocol) async {
        defer {
            if runnerGenerations[galleryID] == generation {
                activeRunners.removeValue(forKey: galleryID)
                runnerGenerations.removeValue(forKey: galleryID)
            }
        }

        guard runnerGenerations[galleryID] == generation,
              let initial = tasks[galleryID],
              let dir = try? validatedGalleryDirectory(galleryID: galleryID) else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let pendingPages = (0..<initial.gallery.pageCount).filter { !initial.completedPages.contains($0) }
        let concurrency = max(1, min(maxConcurrentPages, 6))
        let applyDelay = service.mode != .mockSanitized
        let isLiveDownload = service.mode != .mockSanitized

        var nextIndex = 0

        await withTaskGroup(of: PageFetchOutcome.self) { group in
            func enqueueNextIfPossible() {
                guard nextIndex < pendingPages.count else { return }
                let pageIndex = pendingPages[nextIndex]
                nextIndex += 1
                group.addTask {
                    await self.acquireGlobalConcurrencySlot()
                    defer { Task { await self.releaseGlobalConcurrencySlot() } }
                    do {
                        if applyDelay {
                            try await self.reserveRequestSlot()
                        }
                        if Task.isCancelled { return .cancelled }
                        let asset = try await service.fetchPageAsset(galleryID: galleryID, pageIndex: pageIndex)
                        if isLiveDownload && !EHLiveService.isValidRasterImageData(asset.data) {
                            return .failed(pageIndex: pageIndex, message: ComicServiceError.corruptImage(pageIndex: pageIndex).localizedDescription)
                        }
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
                if Task.isCancelled || runnerGenerations[galleryID] != generation {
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

                    do {
                        let destURL = try validatedPageFileURL(galleryID: galleryID, pageIndex: pageIndex)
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

        guard runnerGenerations[galleryID] == generation,
              var finished = tasks[galleryID],
              finished.status == .downloading else { return }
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
        runnerGenerations.removeAll()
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

    public func validatedGalleryDirectory(galleryID: String) throws -> URL {
        guard Self.isValidGalleryID(galleryID) else {
            throw ComicServiceError.invalidFilter("Invalid offline gallery identifier.")
        }
        let rootStd = storageRoot.resolvingSymlinksInPath().standardizedFileURL
        let expectedDir = rootStd.appendingPathComponent(galleryID, isDirectory: true).standardizedFileURL
        let candidate = expectedDir.resolvingSymlinksInPath().standardizedFileURL
        let rootPrefix = rootStd.path.hasSuffix("/") ? rootStd.path : (rootStd.path + "/")
        guard candidate.path == expectedDir.path,
              candidate.path.hasPrefix(rootPrefix),
              candidate.path != rootStd.path else {
            throw ComicServiceError.invalidFilter("Resolved download path escapes offline storage root or redirects via symlink.")
        }
        if FileManager.default.fileExists(atPath: candidate.path) {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDir), isDir.boolValue else {
                throw ComicServiceError.invalidFilter("Resolved offline gallery path is not a directory.")
            }
        }
        return candidate
    }

    private func validatedPageFileURL(galleryID: String, pageIndex: Int) throws -> URL {
        guard pageIndex >= 0 else {
            throw ComicServiceError.invalidFilter("Invalid page index.")
        }
        let dir = try validatedGalleryDirectory(galleryID: galleryID)
        let rawFile = dir.appendingPathComponent(String(format: "%06d.page", pageIndex + 1))
        let resolvedFile = rawFile.resolvingSymlinksInPath().standardizedFileURL
        let dirPrefix = dir.path.hasSuffix("/") ? dir.path : (dir.path + "/")
        guard resolvedFile.path.hasPrefix(dirPrefix) else {
            throw ComicServiceError.invalidFilter("Resolved page file path escapes gallery directory.")
        }
        return resolvedFile
    }
}
