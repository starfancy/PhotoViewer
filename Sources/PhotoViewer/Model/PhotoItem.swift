import Foundation

/// 列表中的一张图片。只读快照，避免翻页时反复打文件系统。
struct PhotoItem: Hashable {

    let url: URL
    let modified: Date
    let fileSize: Int64

    var fileName: String { url.lastPathComponent }

    /// 缓存键：路径 + mtime，文件被外部替换后自动失效
    var cacheKey: String {
        "\(url.path)|\(modified.timeIntervalSince1970)|\(fileSize)"
    }

    init?(url: URL) {
        guard let values = try? url.resourceValues(
            forKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        ), values.isRegularFile == true else {
            return nil
        }
        self.url = url
        self.modified = values.contentModificationDate ?? .distantPast
        self.fileSize = Int64(values.fileSize ?? 0)
    }
}
