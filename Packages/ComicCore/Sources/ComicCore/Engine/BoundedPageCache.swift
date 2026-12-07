import Foundation

// MARK: - Bounded Two-Tier LRU Cache + Directional Prefetch Coordinator

public struct PageCacheKey: Hashable, Sendable {
    public let galleryID: String
    public let pageIndex: Int

    public init(galleryID: String, pageIndex: Int) {
        self.galleryID = galleryID
        self.pageIndex = pageIndex
    }

    public var diskFilename: String {
        let safeGallery = galleryID.replacingOccurrences(of: "/", with: "_")
        return "\(safeGallery)_p\(pageIndex).page"
    }
}

public struct PageCacheStats: Sendable, Equatable {
    public let memoryEntryCount: Int
    public let memoryBytes: Int
    public let diskBytes: Int
    public let activePrefetchCount: Int
    public let cancelledPrefetchCount: Int

    public init(
        memoryEntryCount: Int,
        memoryBytes: Int,
        diskBytes: Int,
        activePrefetchCount: Int,
        cancelledPrefetchCount: Int
    ) {
        self.memoryEntryCount = memoryEntryCount
        self.memoryBytes = memoryBytes
        self.diskBytes = diskBytes
        self.activePrefetchCount = activePrefetchCount
        self.cancelledPrefetchCount = cancelledPrefetchCount
    }
}

public actor BoundedPageCache {
    private struct MemoryEntry {
        let asset: ComicPageAsset
        var lastAccessTick: UInt64
    }

    private let maxMemoryBytes: Int
    private let maxDiskBytes: Int
    private let diskDirectory: URL
    private var memoryEntries: [PageCacheKey: MemoryEntry] = [:]
    private var currentMemoryBytes: Int = 0
    private var accessClock: UInt64 = 0

    private struct DemandFlight {
        let id: UUID
        let task: Task<ComicPageAsset, Error>
        var waiterIDs: Set<UUID>
    }

    // Separated demand vs speculative prefetch tracking + generation fencing
    private var demandTasks: [PageCacheKey: DemandFlight] = [:]
    private var prefetchTasks: [PageCacheKey: (id: UUID, task: Task<ComicPageAsset, Error>)] = [:]
    private var cacheGeneration: UInt64 = 0
    private var cancelledPrefetchCount: Int = 0
    private var lastRequestedIndexByGallery: [String: Int] = [:]

    public init(
        maxMemoryBytes: Int = 64 * 1024 * 1024,
        maxDiskBytes: Int = 256 * 1024 * 1024,
        diskDirectory: URL? = nil
    ) {
        self.maxMemoryBytes = max(4096, maxMemoryBytes)
        self.maxDiskBytes = max(8192, maxDiskBytes)
        self.diskDirectory = diskDirectory
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("ios-comic-client-page-cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: self.diskDirectory, withIntermediateDirectories: true)
    }

    public func stats() -> PageCacheStats {
        PageCacheStats(
            memoryEntryCount: memoryEntries.count,
            memoryBytes: currentMemoryBytes,
            diskBytes: computeDiskBytes(),
            activePrefetchCount: prefetchTasks.count,
            cancelledPrefetchCount: cancelledPrefetchCount
        )
    }

    public func page(
        galleryID: String,
        pageIndex: Int,
        totalPages: Int,
        preloadAhead: Int = 3,
        service: any ComicServiceProtocol,
        offlineLookup: (@Sendable (String, Int) async -> ComicPageAsset?)? = nil
    ) async throws -> ComicPageAsset {
        let key = PageCacheKey(galleryID: galleryID, pageIndex: pageIndex)
        let requestGeneration = cacheGeneration

        // Compute directional prefetch window and cancel ONLY out-of-window speculative prefetches
        let previousIndex = lastRequestedIndexByGallery[galleryID] ?? pageIndex
        let stepDirection = pageIndex >= previousIndex ? 1 : -1
        lastRequestedIndexByGallery[galleryID] = pageIndex

        let windowIndices = computePrefetchWindow(
            current: pageIndex,
            totalPages: totalPages,
            stepDirection: stepDirection,
            ahead: max(0, min(preloadAhead, 8))
        )
        cancelOutOfWindowTasks(galleryID: galleryID, allowedPages: windowIndices)

        // 1. Offline local file check (zero network)
        if let offlineLookup, let offlineAsset = await offlineLookup(galleryID, pageIndex) {
            if cacheGeneration == requestGeneration {
                storeInMemory(key: key, asset: offlineAsset)
            }
            return offlineAsset
        }

        // 2. Memory LRU hit
        if var hit = memoryEntries[key] {
            accessClock += 1
            hit.lastAccessTick = accessClock
            memoryEntries[key] = hit
            schedulePrefetch(galleryID: galleryID, indices: windowIndices, excluding: pageIndex, service: service)
            return hit.asset
        }

        // 3. Disk cache hit
        if let diskAsset = loadFromDisk(key: key) {
            storeInMemory(key: key, asset: diskAsset)
            schedulePrefetch(galleryID: galleryID, indices: windowIndices, excluding: pageIndex, service: service)
            return diskAsset
        }

        // 4. Fetch (join existing demand or promote existing prefetch task) with cooperative caller cancellation
        let waiterID = UUID()
        let flightID: UUID
        let fetchTask: Task<ComicPageAsset, Error>
        if var existing = demandTasks[key] {
            existing.waiterIDs.insert(waiterID)
            demandTasks[key] = existing
            flightID = existing.id
            fetchTask = existing.task
        } else if let existingPrefetch = prefetchTasks.removeValue(forKey: key) {
            flightID = existingPrefetch.id
            fetchTask = existingPrefetch.task
            demandTasks[key] = DemandFlight(id: flightID, task: fetchTask, waiterIDs: [waiterID])
        } else {
            flightID = UUID()
            fetchTask = Task<ComicPageAsset, Error> {
                try await service.fetchPageAsset(galleryID: galleryID, pageIndex: pageIndex)
            }
            demandTasks[key] = DemandFlight(id: flightID, task: fetchTask, waiterIDs: [waiterID])
        }

        let asset: ComicPageAsset
        do {
            asset = try await withTaskCancellationHandler {
                try await fetchTask.value
            } onCancel: {
                Task { await self.releaseDemandWaiter(key: key, flightID: flightID, waiterID: waiterID) }
            }
            completeDemandWaiter(key: key, flightID: flightID, waiterID: waiterID)
        } catch {
            completeDemandWaiter(key: key, flightID: flightID, waiterID: waiterID)
            throw error
        }

        try Task.checkCancellation()
        if cacheGeneration == requestGeneration {
            storeInMemory(key: key, asset: asset)
            storeOnDisk(key: key, asset: asset)
        }
        schedulePrefetch(galleryID: galleryID, indices: windowIndices, excluding: pageIndex, service: service)
        return asset
    }

    private func releaseDemandWaiter(key: PageCacheKey, flightID: UUID, waiterID: UUID) {
        guard var flight = demandTasks[key], flight.id == flightID else { return }
        flight.waiterIDs.remove(waiterID)
        if flight.waiterIDs.isEmpty {
            flight.task.cancel()
            demandTasks.removeValue(forKey: key)
        } else {
            demandTasks[key] = flight
        }
    }

    private func completeDemandWaiter(key: PageCacheKey, flightID: UUID, waiterID: UUID) {
        guard var flight = demandTasks[key], flight.id == flightID else { return }
        flight.waiterIDs.remove(waiterID)
        if flight.waiterIDs.isEmpty {
            demandTasks.removeValue(forKey: key)
        } else {
            demandTasks[key] = flight
        }
    }

    public func invalidatePage(galleryID: String, pageIndex: Int) {
        let key = PageCacheKey(galleryID: galleryID, pageIndex: pageIndex)
        cacheGeneration &+= 1
        if let removed = memoryEntries.removeValue(forKey: key) {
            currentMemoryBytes = max(0, currentMemoryBytes - removed.asset.byteCount)
        }
        if let pref = prefetchTasks.removeValue(forKey: key) {
            pref.task.cancel()
            cancelledPrefetchCount += 1
        }
        if let demand = demandTasks.removeValue(forKey: key) {
            demand.task.cancel()
        }
        let diskURL = diskDirectory.appendingPathComponent(key.diskFilename)
        try? FileManager.default.removeItem(at: diskURL)
    }

    public func handleMemoryPressure() {
        cacheGeneration &+= 1
        memoryEntries.removeAll()
        currentMemoryBytes = 0
        for (_, entry) in prefetchTasks {
            entry.task.cancel()
            cancelledPrefetchCount += 1
        }
        prefetchTasks.removeAll()
    }

    public func cancelAllPrefetches(forGallery galleryID: String? = nil) {
        for (key, entry) in prefetchTasks {
            if galleryID == nil || key.galleryID == galleryID {
                entry.task.cancel()
                prefetchTasks.removeValue(forKey: key)
                cancelledPrefetchCount += 1
            }
        }
    }

    public func clearAll() {
        cacheGeneration &+= 1
        memoryEntries.removeAll()
        currentMemoryBytes = 0
        for (_, entry) in prefetchTasks {
            entry.task.cancel()
            cancelledPrefetchCount += 1
        }
        prefetchTasks.removeAll()
        for (_, entry) in demandTasks {
            entry.task.cancel()
        }
        demandTasks.removeAll()
        if let files = try? FileManager.default.contentsOfDirectory(at: diskDirectory, includingPropertiesForKeys: nil) {
            for file in files {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    // MARK: - Internal Helpers

    private func computePrefetchWindow(current: Int, totalPages: Int, stepDirection: Int, ahead: Int) -> Set<Int> {
        guard totalPages > 0 else { return [] }
        var set: Set<Int> = [current]
        if ahead > 0 {
            for delta in 1...ahead {
                let candidate = current + (delta * stepDirection)
                if candidate >= 0, candidate < totalPages {
                    set.insert(candidate)
                }
            }
        }
        // Keep 1 page behind for fast back-flip
        let behind = current - stepDirection
        if behind >= 0, behind < totalPages {
            set.insert(behind)
        }
        return set
    }

    private func cancelOutOfWindowTasks(galleryID: String, allowedPages: Set<Int>) {
        for (key, entry) in prefetchTasks where key.galleryID == galleryID {
            if !allowedPages.contains(key.pageIndex) {
                entry.task.cancel()
                prefetchTasks.removeValue(forKey: key)
                cancelledPrefetchCount += 1
            }
        }
    }

    private func schedulePrefetch(
        galleryID: String,
        indices: Set<Int>,
        excluding currentIndex: Int,
        service: any ComicServiceProtocol
    ) {
        let generation = cacheGeneration
        for idx in indices.sorted() where idx != currentIndex {
            let key = PageCacheKey(galleryID: galleryID, pageIndex: idx)
            guard memoryEntries[key] == nil, demandTasks[key] == nil, prefetchTasks[key] == nil else { continue }
            let taskID = UUID()
            let task = Task<ComicPageAsset, Error> {
                try Task.checkCancellation()
                return try await service.fetchPageAsset(galleryID: galleryID, pageIndex: idx)
            }
            prefetchTasks[key] = (taskID, task)
            Task {
                if let loaded = try? await task.value {
                    self.completePrefetch(key: key, taskID: taskID, generation: generation, asset: loaded)
                } else {
                    self.clearPrefetch(key: key, taskID: taskID)
                }
            }
        }
    }

    private func completePrefetch(key: PageCacheKey, taskID: UUID, generation: UInt64, asset: ComicPageAsset) {
        if prefetchTasks[key]?.id == taskID {
            prefetchTasks.removeValue(forKey: key)
        }
        guard cacheGeneration == generation else { return }
        storeInMemory(key: key, asset: asset)
        storeOnDisk(key: key, asset: asset)
    }

    private func clearPrefetch(key: PageCacheKey, taskID: UUID) {
        if prefetchTasks[key]?.id == taskID {
            prefetchTasks.removeValue(forKey: key)
        }
    }

    private func storeInMemory(key: PageCacheKey, asset: ComicPageAsset) {
        // Never allow a single oversized asset to exceed the configured memory budget
        guard asset.byteCount <= maxMemoryBytes else {
            if let existing = memoryEntries.removeValue(forKey: key) {
                currentMemoryBytes = max(0, currentMemoryBytes - existing.asset.byteCount)
            }
            return
        }
        accessClock += 1
        if let existing = memoryEntries[key] {
            currentMemoryBytes = max(0, currentMemoryBytes - existing.asset.byteCount)
        }
        memoryEntries[key] = MemoryEntry(asset: asset, lastAccessTick: accessClock)
        currentMemoryBytes += asset.byteCount

        while currentMemoryBytes > maxMemoryBytes, !memoryEntries.isEmpty {
            guard let lruKey = memoryEntries.min(by: { $0.value.lastAccessTick < $1.value.lastAccessTick })?.key else {
                break
            }
            if let evicted = memoryEntries.removeValue(forKey: lruKey) {
                currentMemoryBytes = max(0, currentMemoryBytes - evicted.asset.byteCount)
            }
        }
    }

    private func storeOnDisk(key: PageCacheKey, asset: ComicPageAsset) {
        let url = diskDirectory.appendingPathComponent(key.diskFilename)
        try? asset.data.write(to: url, options: [.atomic])
        evictDiskIfNeeded()
    }

    private func loadFromDisk(key: PageCacheKey) -> ComicPageAsset? {
        let url = diskDirectory.appendingPathComponent(key.diskFilename)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return ComicPageAsset(
            galleryID: key.galleryID,
            pageIndex: key.pageIndex,
            data: data,
            pixelWidth: 1200,
            pixelHeight: 1700,
            isOfflineLocal: false
        )
    }

    private func computeDiskBytes() -> Int {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: diskDirectory,
            includingPropertiesForKeys: [.fileSizeKey]
        ) else { return 0 }
        return files.reduce(0) { sum, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return sum + size
        }
    }

    private func evictDiskIfNeeded() {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: diskDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]
        ) else { return }

        var items: [(url: URL, size: Int, modified: Date)] = files.map { url in
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            return (url, values?.fileSize ?? 0, values?.contentModificationDate ?? .distantPast)
        }
        var total = items.reduce(0) { $0 + $1.size }
        guard total > maxDiskBytes else { return }

        items.sort { $0.modified < $1.modified }
        for item in items where total > maxDiskBytes {
            try? FileManager.default.removeItem(at: item.url)
            total -= item.size
        }
    }
}
