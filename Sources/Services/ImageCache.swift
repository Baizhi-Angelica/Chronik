import CryptoKit
import Foundation
import ImageIO
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Rendition sizes

enum ImageRenditions {
    static let archiveThumbnail: Int = 260
    static let composerCard: Int = 900
    static let preview: Int = 1400
}

// MARK: - Remote image cache (memory + disk, downsampled)

/// Caches downsampled renditions of site photos so the archive and editor never re-download
/// multi-megabyte originals just to draw a small thumbnail.
/// Memory: `NSCache` of decoded `UIImage`s. Disk: `Caches/ChronikImageCache/<sha256>.jpg`.
actor RemoteImageCache {
    static let shared = RemoteImageCache()

    nonisolated let memory: NSCache<NSString, UIImage>
    nonisolated let directory: URL
    private let session: URLSession
    private var inFlight: [String: Task<UIImage?, Never>] = [:]

    init() {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 96 * 1024 * 1024
        cache.countLimit = 400
        self.memory = cache

        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.directory = base.appendingPathComponent("ChronikImageCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 45
        config.timeoutIntervalForResource = 180
        config.httpMaximumConnectionsPerHost = 4
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: config)
    }

    nonisolated static func cacheKey(url: URL, maxPixelSize: Int) -> String {
        let raw = "\(url.absoluteURL.absoluteString)#\(maxPixelSize)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Synchronous memory lookup so views can render cached thumbnails on their very first frame.
    nonisolated func memoryImage(url: URL, maxPixelSize: Int) -> UIImage? {
        memory.object(forKey: Self.cacheKey(url: url, maxPixelSize: maxPixelSize) as NSString)
    }

    func image(url: URL, maxPixelSize: Int) async -> UIImage? {
        let key = Self.cacheKey(url: url, maxPixelSize: maxPixelSize)
        if let cached = memory.object(forKey: key as NSString) {
            return cached
        }
        if let running = inFlight[key] {
            return await running.value
        }

        let memory = self.memory
        let fileURL = directory.appendingPathComponent("\(key).jpg")
        let session = self.session
        let task = Task<UIImage?, Never>.detached(priority: .utility) {
            // 1. Disk
            if let data = try? Data(contentsOf: fileURL),
               let image = Self.decodeForDisplay(data: data, maxPixelSize: maxPixelSize) {
                memory.setObject(image, forKey: key as NSString, cost: Self.cost(of: image))
                return image
            }

            // 2. Network
            guard let fetched = try? await session.data(from: url) else { return nil }
            let (data, response) = fetched
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return nil
            }
            guard let image = Self.decodeForDisplay(data: data, maxPixelSize: maxPixelSize) else {
                return nil
            }
            memory.setObject(image, forKey: key as NSString, cost: Self.cost(of: image))
            if let jpeg = image.jpegData(compressionQuality: 0.86) {
                try? jpeg.write(to: fileURL, options: .atomic)
            }
            return image
        }

        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil
        return result
    }

    /// Warms the cache in the background (bounded concurrency) so the archive opens instantly.
    func prefetch(urls: [URL], maxPixelSize: Int) async {
        var pending = urls.filter { memoryImage(url: $0, maxPixelSize: maxPixelSize) == nil }
        guard !pending.isEmpty else { return }
        await withTaskGroup(of: Void.self) { group in
            let initial = min(3, pending.count)
            for _ in 0..<initial {
                let next = pending.removeFirst()
                group.addTask { _ = await self.image(url: next, maxPixelSize: maxPixelSize) }
            }
            while await group.next() != nil {
                if Task.isCancelled { break }
                if !pending.isEmpty {
                    let next = pending.removeFirst()
                    group.addTask { _ = await self.image(url: next, maxPixelSize: maxPixelSize) }
                }
            }
        }
    }

    func clearAll() {
        for task in inFlight.values { task.cancel() }
        inFlight.removeAll()
        memory.removeAllObjects()
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    nonisolated func diskUsageBytes() -> Int64 {
        ChronikCache.directorySize(directory)
    }

    nonisolated static func cost(of image: UIImage) -> Int {
        guard let cg = image.cgImage else { return 1 }
        return cg.bytesPerRow * cg.height
    }

    nonisolated static func decodeForDisplay(data: Data, maxPixelSize: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cg)
    }
}

// MARK: - Local (unpublished) photo thumbnails

/// Decoding a 3–25 MB HEIC/JPEG for every SwiftUI re-render (e.g. on theme changes) is very slow,
/// so composer thumbnails are decoded once and memoised.
enum LocalThumbnailCache {
    private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.totalCostLimit = 48 * 1024 * 1024
        return c
    }()

    static func thumbnail(for photoID: UUID, data: Data, maxPixelSize: CGFloat) -> UIImage? {
        let key = "\(photoID.uuidString)-\(data.count)-\(Int(maxPixelSize))" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let image = PhotoProcessor.makeThumbnail(from: data, maxPixelSize: maxPixelSize) else { return nil }
        cache.setObject(image, forKey: key, cost: RemoteImageCache.cost(of: image))
        return image
    }

    static func clear() {
        cache.removeAllObjects()
    }
}

// MARK: - Archive snapshot (content/YYYY.md texts)

/// Persists the last synced year Markdown files so the 03 archive renders instantly on launch,
/// then refreshes silently from GitHub in the background.
enum ArchiveSnapshotStore {
    struct Snapshot: Codable {
        var repoKey: String
        var years: [Int]
        var texts: [String: String]
        var savedAt: Date
    }

    private static var fileURL: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("ChronikArchiveSnapshot.json")
    }

    static func load(repoKey: String) -> Snapshot? {
        guard let data = try? Data(contentsOf: fileURL),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data),
              snapshot.repoKey == repoKey else {
            return nil
        }
        return snapshot
    }

    static func save(repoKey: String, years: [Int], texts: [Int: String]) {
        let payload = Snapshot(
            repoKey: repoKey,
            years: years,
            texts: Dictionary(uniqueKeysWithValues: texts.map { (String($0.key), $0.value) }),
            savedAt: Date()
        )
        if let data = try? JSONEncoder().encode(payload) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    static func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }

    static func diskUsageBytes() -> Int64 {
        let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        return (attrs?[.size] as? NSNumber)?.int64Value ?? 0
    }
}

// MARK: - Helpers

enum ChronikCache {
    static func directorySize(_ url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            let values = try? fileURL.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
            total += Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
        }
        return total
    }
}

// MARK: - SwiftUI view

/// Drop-in replacement for `AsyncImage` backed by `RemoteImageCache`.
struct CachedRemoteImage<Placeholder: View>: View {
    let url: URL?
    let maxPixelSize: Int
    let contentMode: ContentMode
    let placeholder: (_ failed: Bool) -> Placeholder

    @State private var image: UIImage?
    @State private var failed: Bool = false

    init(
        url: URL?,
        maxPixelSize: Int,
        contentMode: ContentMode = .fill,
        @ViewBuilder placeholder: @escaping (_ failed: Bool) -> Placeholder
    ) {
        self.url = url
        self.maxPixelSize = maxPixelSize
        self.contentMode = contentMode
        self.placeholder = placeholder
        let initial = url.flatMap { RemoteImageCache.shared.memoryImage(url: $0, maxPixelSize: maxPixelSize) }
        _image = State(initialValue: initial)
    }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                placeholder(failed)
            }
        }
        .task(id: url) {
            guard let url else {
                image = nil
                return
            }
            if let hit = RemoteImageCache.shared.memoryImage(url: url, maxPixelSize: maxPixelSize) {
                image = hit
                failed = false
                return
            }
            image = nil
            failed = false
            let loaded = await RemoteImageCache.shared.image(url: url, maxPixelSize: maxPixelSize)
            guard !Task.isCancelled else { return }
            image = loaded
            failed = (loaded == nil)
        }
    }
}
