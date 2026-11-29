import Foundation

/// 仅 Debug 构建的轻量日志，写入临时目录，方便在没有 Xcode 控制台时排查。
enum DebugLog {

    private static let fileURL = URL(fileURLWithPath: "/tmp/photoviewer-debug.log")
    private static let queue = DispatchQueue(label: "local.photoviewer.debuglog")

    static func write(_ message: String) {
        #if DEBUG
        queue.async {
            let line = "[\(Date())] \(message)\n"
            guard let data = line.data(using: .utf8) else { return }
            if let handle = try? FileHandle(forWritingTo: fileURL) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            } else {
                try? data.write(to: fileURL, options: .atomic)
            }
        }
        #endif
    }
}
