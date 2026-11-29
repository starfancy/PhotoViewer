import Foundation
import ImageIO
import UniformTypeIdentifiers

struct MetadataField {
    let label: String
    let value: String
}

struct MetadataSection {
    let title: String
    let fields: [MetadataField]
}

struct PhotoMetadata {
    let sections: [MetadataSection]
    /// 是否存在可展示的拍摄信息（FR-6.5）
    let hasCaptureInfo: Bool
}

/// 只读文件头解析 EXIF，不触发整图解码，翻页时更新面板成本很低。
enum ExifReader {

    static func read(url: URL) -> PhotoMetadata {
        var fileFields: [MetadataField] = []
        let values = try? url.resourceValues(
            forKeys: [.fileSizeKey, .contentModificationDateKey, .creationDateKey, .contentTypeKey]
        )

        fileFields.append(MetadataField(label: "名称", value: url.lastPathComponent))
        fileFields.append(MetadataField(label: "位置", value: url.deletingLastPathComponent().path))

        if let type = values?.contentType {
            let ext = url.pathExtension.uppercased()
            let description = type.localizedDescription ?? ext
            fileFields.append(MetadataField(label: "格式", value: ext.isEmpty ? description : "\(description)（.\(ext.lowercased())）"))
        }

        var properties: [String: Any] = [:]
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        if let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) {
            properties = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]) ?? [:]
        }

        if let width = number(properties[kCGImagePropertyPixelWidth as String]),
           let height = number(properties[kCGImagePropertyPixelHeight as String]) {
            fileFields.append(MetadataField(
                label: "尺寸",
                value: "\(Int(width)) × \(Int(height)) 像素"
            ))
        }

        if let size = values?.fileSize {
            fileFields.append(MetadataField(
                label: "大小",
                value: ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
            ))
        }

        if let colorModel = string(properties[kCGImagePropertyColorModel as String]) {
            let profile = string(properties[kCGImagePropertyProfileName as String])
            let value = profile.map { "\(colorModel) / \($0)" } ?? colorModel
            fileFields.append(MetadataField(label: "色彩空间", value: value))
        }

        if let depth = number(properties[kCGImagePropertyDepth as String]) {
            fileFields.append(MetadataField(label: "位深", value: "\(Int(depth)) 位/通道"))
        }

        if let modified = values?.contentModificationDate {
            fileFields.append(MetadataField(label: "修改时间", value: formatDate(modified)))
        }
        if let created = values?.creationDate {
            fileFields.append(MetadataField(label: "创建时间", value: formatDate(created)))
        }

        let sections = [
            MetadataSection(title: "文件", fields: fileFields),
            captureSection(from: properties)
        ]

        let hasCapture = !(sections[1].fields.first?.label == "说明")
        return PhotoMetadata(sections: sections, hasCaptureInfo: hasCapture)
    }

    // MARK: - 拍摄信息

    private static func captureSection(from properties: [String: Any]) -> MetadataSection {
        let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]
        let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        let gps = properties[kCGImagePropertyGPSDictionary as String] as? [String: Any] ?? [:]

        var fields: [MetadataField] = []

        let make = string(tiff[kCGImagePropertyTIFFMake as String])
        let model = string(tiff[kCGImagePropertyTIFFModel as String])
        if let camera = cameraName(make: make, model: model) {
            fields.append(MetadataField(label: "相机", value: camera))
        }

        if let lens = string(exif[kCGImagePropertyExifLensModel as String])
            ?? string(exif[kCGImagePropertyExifLensMake as String]) {
            fields.append(MetadataField(label: "镜头", value: lens))
        }

        if let captured = string(exif[kCGImagePropertyExifDateTimeOriginal as String]) {
            fields.append(MetadataField(label: "拍摄时间", value: normalizeExifDate(captured)))
        } else if let tiffDate = string(tiff[kCGImagePropertyTIFFDateTime as String]) {
            fields.append(MetadataField(label: "拍摄时间", value: normalizeExifDate(tiffDate)))
        }

        if let fNumber = number(exif[kCGImagePropertyExifFNumber as String]) {
            fields.append(MetadataField(label: "光圈", value: "f/\(trimmedNumber(fNumber, decimals: 1))"))
        }

        if let exposure = number(exif[kCGImagePropertyExifExposureTime as String]) {
            fields.append(MetadataField(label: "快门", value: shutterText(exposure)))
        }

        if let iso = isoValue(exif[kCGImagePropertyExifISOSpeedRatings as String]) {
            fields.append(MetadataField(label: "ISO", value: iso))
        }

        if let focal = number(exif[kCGImagePropertyExifFocalLength as String]) {
            var value = "\(trimmedNumber(focal, decimals: 1)) mm"
            if let equivalent = number(exif[kCGImagePropertyExifFocalLenIn35mmFilm as String]) {
                value += "（等效 \(Int(equivalent)) mm）"
            }
            fields.append(MetadataField(label: "焦距", value: value))
        }

        if let bias = number(exif[kCGImagePropertyExifExposureBiasValue as String]) {
            let sign = bias > 0 ? "+" : ""
            fields.append(MetadataField(label: "曝光补偿", value: "\(sign)\(trimmedNumber(bias, decimals: 1)) EV"))
        }

        if let whiteBalance = number(exif[kCGImagePropertyExifWhiteBalance as String]) {
            fields.append(MetadataField(label: "白平衡", value: whiteBalance == 0 ? "自动" : "手动"))
        }

        if let flash = number(exif[kCGImagePropertyExifFlash as String]) {
            fields.append(MetadataField(label: "闪光灯", value: (Int(flash) & 0x1) != 0 ? "已闪光" : "未闪光"))
        }

        if let latitude = number(gps[kCGImagePropertyGPSLatitude as String]),
           let longitude = number(gps[kCGImagePropertyGPSLongitude as String]) {
            let latRef = string(gps[kCGImagePropertyGPSLatitudeRef as String]) ?? (latitude >= 0 ? "N" : "S")
            let lonRef = string(gps[kCGImagePropertyGPSLongitudeRef as String]) ?? (longitude >= 0 ? "E" : "W")
            fields.append(MetadataField(
                label: "位置",
                value: String(format: "%.5f° %@, %.5f° %@", abs(latitude), latRef, abs(longitude), lonRef)
            ))
        }

        if fields.isEmpty {
            fields = [MetadataField(label: "说明", value: "此图片不含拍摄信息")]
        }

        return MetadataSection(title: "拍摄", fields: fields)
    }

    // MARK: - 格式化

    private static func cameraName(make: String?, model: String?) -> String? {
        switch (make, model) {
        case let (make?, model?):
            // 型号常已包含品牌，避免出现 "Apple Apple iPhone 15 Pro"
            if model.localizedCaseInsensitiveContains(make) { return model }
            return "\(make) \(model)"
        case let (nil, model?):
            return model
        case let (make?, nil):
            return make
        default:
            return nil
        }
    }

    private static func shutterText(_ seconds: Double) -> String {
        guard seconds > 0 else { return "—" }
        if seconds >= 1 {
            return "\(trimmedNumber(seconds, decimals: 1)) 秒"
        }
        return "1/\(Int((1 / seconds).rounded())) 秒"
    }

    private static func isoValue(_ raw: Any?) -> String? {
        if let array = raw as? [NSNumber], let first = array.first {
            return "\(first.intValue)"
        }
        if let number = raw as? NSNumber {
            return "\(number.intValue)"
        }
        return nil
    }

    private static func trimmedNumber(_ value: Double, decimals: Int) -> String {
        let text = String(format: "%.\(decimals)f", value)
        return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
    }

    private static func normalizeExifDate(_ raw: String) -> String {
        let parts = raw.split(separator: " ")
        guard let first = parts.first else { return raw }
        let datePart = first.replacingOccurrences(of: ":", with: "-")
        return parts.count > 1 ? "\(datePart) \(parts[1])" : datePart
    }

    private static func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }

    private static func string(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func number(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue
    }
}
