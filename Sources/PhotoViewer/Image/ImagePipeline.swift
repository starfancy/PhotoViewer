import CoreGraphics
import Foundation

/// 解码管线：缓存 + 去重 + 限流（FR-5）。
final class ImagePipeline {

    static let shared = ImagePipeline()

    private let cache = ImageCache(limitBytes: AppConfig.memoryCacheLimitBytes)
    private let thumbnailCache = ImageCache(limitBytes: 64 * 1024 * 1024)
    private let limiter = DecodeLimiter(maxConcurrent: AppConfig.maxConcurrentDecodes)
    private let lock = NSLock()
    private var pending: [String: (id: UUID, task: Task<DecodedImage?, Never>)] = [:]
    private var memoryPressureSource: DispatchSourceMemoryPressure?

    init() {
        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.warning, .critical],
            queue: .global(qos: .utility)
        )
        source.setEventHandler { [weak self] in
            // 系统内存告警时立即收缩缓存，优先保当前图
            self?.cache.trim(toBytes: 64 * 1024 * 1024)
        }
        source.resume()
        memoryPressureSource = source
    }

    // MARK: - 读取

    func cachedFull(for item: PhotoItem) -> CGImage? {
        cache.image(for: fullKey(item))
    }

    func cachedPreview(for item: PhotoItem) -> CGImage? {
        cache.image(for: previewKey(item))
    }

    /// 只取预览。若尚未解码，会顺带完成一次完整解码（ImageIO 一次遍历即可同时拿到两者）。
    func preview(for item: PhotoItem) async -> CGImage? {
        if let hit = cache.image(for: previewKey(item)) { return hit }

        let (id, task) = task(for: item, priority: 0)
        let decoded = await task.value
        clearPending(key: item.cacheKey, id: id)

        guard let decoded else { return nil }
        store(decoded: decoded, for: item)
        return decoded.preview
    }

    /// 取全分辨率图。priority 越小越急（0 = 用户当前要看）。
    func full(for item: PhotoItem, priority: Int = 0) async -> CGImage? {
        if let hit = cache.image(for: fullKey(item)) { return hit }

        let (id, task) = task(for: item, priority: priority)
        let decoded = await task.value
        clearPending(key: item.cacheKey, id: id)

        guard let decoded else { return nil }
        store(decoded: decoded, for: item)
        return decoded.full
    }

    func isCached(_ item: PhotoItem) -> Bool {
        cache.contains(fullKey(item))
    }

    /// 可供绘制的分级图（宽从小到大）：中间档 + 预览，全图另取
    func cachedLevels(for item: PhotoItem) -> [CGImage] {
        var result: [CGImage] = []
        if let mid = cache.image(for: midKey(item)) { result.append(mid) }
        if let preview = cache.image(for: previewKey(item)) { result.append(preview) }
        if result.isEmpty, let full = cache.image(for: fullKey(item)) { result.append(full) }
        return result
    }

    /// 缩略条用的小图，单独走 64MB 预算，不占全图缓存（FR-5.6 的本地实现方式）
    func thumbnail(for item: PhotoItem, maxPixelSize: Int = 160) async -> CGImage? {
        let key = item.cacheKey + "|thumb\(maxPixelSize)"
        if let hit = thumbnailCache.image(for: key) { return hit }

        let url = item.url
        let diskCache = ThumbnailDiskCache.shared
        let result = await Task.detached(priority: .utility) { () -> (image: CGImage?, fromDisk: Bool) in
            if let cached = diskCache.load(for: item, maxPixel: maxPixelSize) {
                return (cached, true)
            }
            return (ImageDecoder.thumbnail(url: url, maxPixelSize: maxPixelSize), false)
        }.value

        Perf.mark("thumb \(result.fromDisk ? "disk-hit" : "decode") \(item.fileName)")
        if let image = result.image {
            thumbnailCache.store(image, for: key)
            if !result.fromDisk {
                diskCache.save(image, for: item, maxPixel: maxPixelSize)
            }
        }
        return result.image
    }

    // MARK: - 预取

    /// 预取一张（低优先级）。已缓存则直接返回。
    func prefetch(_ item: PhotoItem, priority: Int = 3) async {
        guard !cache.contains(fullKey(item)) else { return }
        _ = await full(for: item, priority: priority)
    }

    /// 调试用：模拟系统内存告警，验证缓存收缩
    func simulateMemoryPressure() {
        let before = cache.statistics
        cache.trim(toBytes: 64 * 1024 * 1024)
        let after = cache.statistics
        DebugLog.write("memory-pressure trim \(before.bytes / 1024 / 1024)MB/\(before.count) -> \(after.bytes / 1024 / 1024)MB/\(after.count)")
        Perf.mark(String(format: "memory-pressure trim %.0fMB -> %.0fMB", Double(before.bytes) / 1024 / 1024, Double(after.bytes) / 1024 / 1024))
    }

    // MARK: - 内部

    private func store(decoded: DecodedImage, for item: PhotoItem) {
        Perf.mark("levels \(item.fileName) full=\(decoded.full.width) preview=\(decoded.preview.width) mid=\(decoded.mid.width)")
        cache.store(decoded.preview, for: previewKey(item))
        cache.store(decoded.mid, for: midKey(item))
        cache.store(decoded.full, for: fullKey(item))
    }

    private func task(for item: PhotoItem, priority: Int) -> (UUID, Task<DecodedImage?, Never>) {
        lock.lock()
        defer { lock.unlock() }

        if let existing = pending[item.cacheKey] {
            return existing
        }

        let id = UUID()
        let limiter = self.limiter
        let url = item.url
        let task = Task<DecodedImage?, Never>.detached(priority: .userInitiated) {
            await limiter.acquire(priority: priority)
            let begin = DispatchTime.now().uptimeNanoseconds
            let result: DecodedImage? = try? ImageDecoder.decode(url: url)
            let ms = Double(DispatchTime.now().uptimeNanoseconds - begin) / 1_000_000
            await limiter.release()
            if let result {
                Perf.mark(String(format: "decode %@ %.0fms priority=%d", url.lastPathComponent, ms, priority))
                _ = result
            }
            return result
        }
        pending[item.cacheKey] = (id, task)
        return (id, task)
    }

    private func clearPending(key: String, id: UUID) {
        lock.lock()
        defer { lock.unlock() }
        if let entry = pending[key], entry.id == id {
            pending.removeValue(forKey: key)
        }
    }

    private func fullKey(_ item: PhotoItem) -> String { item.cacheKey + "|full" }
    private func previewKey(_ item: PhotoItem) -> String { item.cacheKey + "|preview" }
    private func midKey(_ item: PhotoItem) -> String { item.cacheKey + "|mid" }
}
