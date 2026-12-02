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

    // Prefetch & cancellation tracking
    private var inFlightTasks: [PageCacheKey: Task<ComicPageAsset, Error>] = [:]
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
            activePrefetchCount: inFlightTasks.count,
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

        // Compute directional prefetch window and cancel out-of-window tasks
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
            storeInMemory(key: key, asset: offlineAsset)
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

        // 4. Fetch (join existing in-flight task if present)
        let asset: ComicPageAsset
        if let existing = inFlightTasks[key] {
            asset = try await existing.value
        } else {
            let fetchTask = Task<ComicPageAsset, Error> {
                try await service.fetchPageAsset(galleryID: galleryID, pageIndex: pageIndex)
            }
            inFlightTasks[key] = fetchTask
            do {
                asset = try await fetchTask.value
                inFlightTasks.removeValue(forKey: key)
            } catch {
                inFlightTasks.removeValue(forKey: key)
                throw error
            }
        }

        storeInMemory(key: key, asset: asset)
        storeOnDisk(key: key, asset: asset)
        schedulePrefetch(galleryID: galleryID, indices: windowIndices, excluding: pageIndex, service: service)
        return asset
    }

    public func invalidatePage(galleryID: String, pageIndex: Int) {
        let key = PageCacheKey(galleryID: galleryID, pageIndex: pageIndex)
        if let removed = memoryEntries.removeValue(forKey: key) {
            currentMemoryBytes = max(0, currentMemoryBytes - removed.asset.byteCount)
        }
        let diskURL = diskDirectory.appendingPathComponent(key.diskFilename)
        try? FileManager.default.removeItem(at: diskURL)
    }

    public func handleMemoryPressure() {
        memoryEntries.removeAll()
        currentMemoryBytes = 0
        for (_, task) in inFlightTasks {
            task.cancel()
            cancelledPrefetchCount += 1
        }
        inFlightTasks.removeAll()
    }

    public func cancelAllPrefetches(forGallery galleryID: String? = nil) {
        for (key, task) in inFlightTasks {
            if galleryID == nil || key.galleryID == galleryID {
                task.cancel()
                inFlightTasks.removeValue(forKey: key)
                cancelledPrefetchCount += 1
            }
        }
    }

    public func clearAll() {
        handleMemoryPressure()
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
        for (key, task) in inFlightTasks where key.galleryID == galleryID {
            if !allowedPages.contains(key.pageIndex) {
                task.cancel()
                inFlightTasks.removeValue(forKey: key)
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
        for idx in indices.sorted() where idx != currentIndex {
            let key = PageCacheKey(galleryID: galleryID, pageIndex: idx)
            guard memoryEntries[key] == nil, inFlightTasks[key] == nil else { continue }
            let task = Task<ComicPageAsset, Error> {
                try Task.checkCancellation()
                return try await service.fetchPageAsset(galleryID: galleryID, pageIndex: idx)
            }
            inFlightTasks[key] = task
            Task {
                if let loaded = try? await task.value {
                    self.completePrefetch(key: key, asset: loaded)
                } else {
                    self.clearInFlight(key: key)
                }
            }
        }
    }

    private func completePrefetch(key: PageCacheKey, asset: ComicPageAsset) {
        inFlightTasks.removeValue(forKey: key)
        storeInMemory(key: key, asset: asset)
        storeOnDisk(key: key, asset: asset)
    }

    private func clearInFlight(key: PageCacheKey) {
        inFlightTasks.removeValue(forKey: key)
    }

    private func storeInMemory(key: PageCacheKey, asset: ComicPageAsset) {
        accessClock += 1
        if let existing = memoryEntries[key] {
            currentMemoryBytes = max(0, currentMemoryBytes - existing.asset.byteCount)
        }
        memoryEntries[key] = MemoryEntry(asset: asset, lastAccessTick: accessClock)
        currentMemoryBytes += asset.byteCount

        while currentMemoryBytes > maxMemoryBytes, memoryEntries.count > 1 {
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
