import CoreGraphics
import Foundation

/// 解码位图的内存 LRU 缓存（FR-5.5）。
/// 字节成本按「像素数 × 4」估算，足够用于预算控制。
final class ImageCache {

    private struct Entry {
        let image: CGImage
        let cost: Int
        var stamp: UInt64
    }

    private var entries: [String: Entry] = [:]
    private var totalCost = 0
    private var clock: UInt64 = 0
    private var limitBytes: Int
    private let lock = NSLock()

    init(limitBytes: Int) {
        self.limitBytes = max(limitBytes, 8 * 1024 * 1024)
    }

    func image(for key: String) -> CGImage? {
        lock.lock()
        defer { lock.unlock() }
        guard var entry = entries[key] else { return nil }
        clock &+= 1
        entry.stamp = clock
        entries[key] = entry
        return entry.image
    }

    func contains(_ key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return entries[key] != nil
    }

    func store(_ image: CGImage, for key: String, cost explicitCost: Int? = nil) {
        lock.lock()
        defer { lock.unlock() }

        let cost = explicitCost ?? Self.estimatedCost(of: image)
        if let existing = entries[key] {
            totalCost -= existing.cost
        }
        clock &+= 1
        entries[key] = Entry(image: image, cost: cost, stamp: clock)
        totalCost += cost
        evictIfNeeded()
    }

    func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        entries.removeAll()
        totalCost = 0
    }

    /// 系统内存压力下收缩缓存（需求 10.6 的应对）
    func trim(toBytes newLimit: Int) {
        lock.lock()
        defer { lock.unlock() }
        limitBytes = max(newLimit, 4 * 1024 * 1024)
        evictIfNeeded()
    }

    var statistics: (count: Int, bytes: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (entries.count, totalCost)
    }

    private func evictIfNeeded() {
        while totalCost > limitBytes, !entries.isEmpty {
            guard let victim = entries.min(by: { $0.value.stamp < $1.value.stamp }) else { break }
            totalCost -= victim.value.cost
            entries.removeValue(forKey: victim.key)
        }
    }

    static func estimatedCost(of image: CGImage) -> Int {
        image.width * image.height * 4
    }
}
