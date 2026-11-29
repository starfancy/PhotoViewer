import Foundation

/// 限制同时解码的图片数量，并按优先级排队取出（M3）。
/// 数值越小越急：0 = 当前图，1 = 下一张，2 = 上一张，3 以上 = 更远的预取。
actor DecodeLimiter {

    private struct Waiter {
        let priority: Int
        let continuation: CheckedContinuation<Void, Never>
    }

    private let maxConcurrent: Int
    private var running = 0
    private var waiters: [Waiter] = []

    init(maxConcurrent: Int) {
        self.maxConcurrent = max(1, maxConcurrent)
    }

    func acquire(priority: Int = 0) async {
        if running < maxConcurrent, waiters.isEmpty {
            running += 1
            return
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waiters.append(Waiter(priority: priority, continuation: continuation))
            waiters.sort { $0.priority < $1.priority }
        }
        // 被唤醒即代表槽位已转交，running 计数不变
    }

    func release() {
        if waiters.isEmpty {
            running = max(0, running - 1)
        } else {
            waiters.removeFirst().continuation.resume()
        }
    }
}
