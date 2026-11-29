import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 缩略图磁盘缓存（M3 / FR-5.6）。
/// 目录：`~/Library/Caches/local.photoviewer/thumbnails`，按 200MB 预算做 LRU 淘汰。
/// 文件键用 SHA256(路径|mtime|大小|尺寸) 前 32 位，源文件变化后自然失效。
final class ThumbnailDiskCache {

    static let shared = ThumbnailDiskCache()

    private let directory: URL
    private let queue = DispatchQueue(label: "local.photoviewer.thumbnails", qos: .utility)
    private let limitBytes = 200 * 1024 * 1024

    private init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        directory = caches.appendingPathComponent("local.photoviewer/thumbnails", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// 读取命中会刷新 mtime，让常用项不被先淘汰
    func load(for item: PhotoItem, maxPixel: Int) -> CGImage? {
        let url = fileURL(for: item, maxPixel: maxPixel)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return image
    }

    /// 异步写盘，写完顺手检查预算
    func save(_ image: CGImage, for item: PhotoItem, maxPixel: Int) {
        let url = fileURL(for: item, maxPixel: maxPixel)
        queue.async { [weak self] in
            guard let self else { return }
            guard let destination = CGImageDestinationCreateWithURL(
                url as CFURL,
                UTType.jpeg.identifier as CFString,
                1,
                nil
            ) else { return }
            let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.72]
            CGImageDestinationAddImage(destination, image, options as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { return }
            self.trimIfNeeded()
        }
    }

    /// 当前占用（调试/验收用）
    func totalBytes() -> Int {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey]
        ) else { return 0 }
        return files.reduce(0) { sum, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            return sum + size
        }
    }

    // MARK: - 内部

    private func fileURL(for item: PhotoItem, maxPixel: Int) -> URL {
        let key = "\(item.cacheKey)|\(maxPixel)"
        let digest = SHA256.hash(data: Data(key.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
            .prefix(32)
        return directory.appendingPathComponent("\(digest).jpg")
    }

    /// 在串行队列上调用
    private func trimIfNeeded() {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: keys
        ) else { return }

        var total = 0
        var entries: [(url: URL, size: Int, date: Date)] = []
        for url in files {
            let values = try? url.resourceValues(forKeys: Set(keys))
            let size = values?.fileSize ?? 0
            total += size
            entries.append((url, size, values?.contentModificationDate ?? .distantPast))
        }
        guard total > limitBytes else { return }

        for entry in entries.sorted(by: { $0.date < $1.date }) {
            try? FileManager.default.removeItem(at: entry.url)
            total -= entry.size
            if total <= limitBytes { break }
        }
    }
}
