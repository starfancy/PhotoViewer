import Foundation

/// 相邻图片预取（FR-5.1 / FR-5.2 / M3 优先级）。
/// 每次翻页开启新一代，旧一代任务被取消并丢弃结果，避免快速连翻时解码积压。
/// 顺序与优先级一致：下一张 > 上一张 > 更远的图。
final class Prefetcher {

    private let lock = NSLock()
    private var generation = 0
    private var tasks: [Task<Void, Never>] = []

    func schedule(around index: Int, items: [PhotoItem], pipeline: ImagePipeline = .shared) {
        guard !items.isEmpty else { return }

        lock.lock()
        generation += 1
        let currentGeneration = generation
        tasks.forEach { $0.cancel() }
        tasks.removeAll()
        lock.unlock()

        let radius = AppConfig.prefetchRadius
        var candidates: [(item: PhotoItem, priority: Int)] = []

        // 距离相同的情况下，下一张先于上一张
        for offset in 1...max(radius, 1) {
            if index + offset < items.count {
                candidates.append((items[index + offset], offset * 2 - 1))
            }
            if index - offset >= 0 {
                candidates.append((items[index - offset], offset * 2))
            }
        }
        candidates.sort { $0.priority < $1.priority }

        for candidate in candidates where !pipeline.isCached(candidate.item) {
            let task = Task<Void, Never>.detached(priority: .utility) { [weak self] in
                guard let self, self.isCurrent(currentGeneration) else { return }
                await pipeline.prefetch(candidate.item, priority: candidate.priority)
            }
            lock.lock()
            tasks.append(task)
            lock.unlock()
        }
    }

    func cancelAll() {
        lock.lock()
        generation += 1
        tasks.forEach { $0.cancel() }
        tasks.removeAll()
        lock.unlock()
    }

    private func isCurrent(_ expected: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return expected == generation
    }
}
