import Foundation
import UniformTypeIdentifiers

enum PhotoSortOrder: String, CaseIterable {
    case fileName
    case modifiedDate
    case fileSize

    var displayName: String {
        switch self {
        case .fileName: return "文件名"
        case .modifiedDate: return "修改时间"
        case .fileSize: return "文件大小"
        }
    }
}

/// 同目录图片列表（FR-2）。
struct FolderBrowser {

    let folder: URL
    private(set) var items: [PhotoItem]
    var sortOrder: PhotoSortOrder

    init(folder: URL, items: [PhotoItem], sortOrder: PhotoSortOrder = .fileName) {
        self.folder = folder
        self.items = items
        self.sortOrder = sortOrder
    }

    /// 扫描目录，只收图片。扩展名先由 UTType 过滤，解码是否成功留到真正加载时校验，
    /// 避免为构建列表而解码整个目录。
    static func scan(folder: URL, sortOrder: PhotoSortOrder = .fileName) -> [PhotoItem] {
        let keys: [URLResourceKey] = [
            .isRegularFileKey, .contentTypeKey,
            .contentModificationDateKey, .fileSizeKey
        ]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
        ) else {
            return []
        }

        var result: [PhotoItem] = []
        result.reserveCapacity(urls.count)

        for url in urls {
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true,
                  let type = values.contentType,
                  type.conforms(to: .image)
            else { continue }

            if let item = PhotoItem(url: url) {
                result.append(item)
            }
        }

        return sort(result, by: sortOrder)
    }

    static func sort(_ items: [PhotoItem], by order: PhotoSortOrder) -> [PhotoItem] {
        switch order {
        case .fileName:
            // 与 Finder 一致的自然排序：IMG_2 在 IMG_10 之前
            return items.sorted {
                $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending
            }
        case .modifiedDate:
            return items.sorted { $0.modified < $1.modified }
        case .fileSize:
            return items.sorted { $0.fileSize < $1.fileSize }
        }
    }

    func index(of url: URL) -> Int? {
        let target = url.standardizedFileURL.path
        return items.firstIndex { $0.url.standardizedFileURL.path == target }
    }
}
