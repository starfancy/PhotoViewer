import Foundation
import os

/// 性能打点（M3）。`PV_PERF=1` 时写入 `/tmp/photoviewer-perf.log`，
/// 同时通过 os_signpost 输出到统一日志，便于 Instruments / `log stream` 对照。
enum Perf {

    private static let startTime = Date()
    private static let log = OSLog(subsystem: "local.photoviewer", category: .pointsOfInterest)
    private static let fileURL = URL(fileURLWithPath: "/tmp/photoviewer-perf.log")
    private static let queue = DispatchQueue(label: "local.photoviewer.perf")

    static let isEnabled = ProcessInfo.processInfo.environment["PV_PERF"] != nil

    /// 记录一个时间点，附带距进程启动的毫秒数
    static func mark(_ name: String) {
        os_signpost(.event, log: log, name: "perf", "%{public}@", name)
        guard isEnabled else { return }

        let elapsed = Date().timeIntervalSince(startTime) * 1000
        let line = String(format: "%8.1f ms  %@  rss=%.0fMB\n", elapsed, name, residentMemoryMB())
        queue.async {
            if let handle = try? FileHandle(forWritingTo: fileURL) {
                handle.seekToEndOfFile()
                handle.write(Data(line.utf8))
                try? handle.close()
            } else {
                try? Data(line.utf8).write(to: fileURL, options: .atomic)
            }
        }
    }

    /// 测量一段同步工作
    static func measure<T>(_ name: String, _ body: () throws -> T) rethrows -> T {
        let begin = DispatchTime.now().uptimeNanoseconds
        let result = try body()
        let ms = Double(DispatchTime.now().uptimeNanoseconds - begin) / 1_000_000
        mark(String(format: "%@ %.1fms", name, ms))
        return result
    }

    /// 当前进程常驻内存（MB）
    static func residentMemoryMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), rebound, &count)
            }
        }
        guard status == KERN_SUCCESS else { return 0 }
        return Double(info.resident_size) / 1024 / 1024
    }
}
