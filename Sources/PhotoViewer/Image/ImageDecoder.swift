import CoreGraphics
import CoreImage
import Foundation
import ImageIO

struct DecodedImage {
    /// 全分辨率位图（方向已矫正）
    let full: CGImage
    /// 降采样预览，用于两阶段加载（方向已由 ImageIO 矫正）
    let preview: CGImage
    /// 中间档位（1024），放大时比全图省内存、比预览清晰（M3 mipmap）
    let mid: CGImage
    let pixelWidth: Int
    let pixelHeight: Int
    /// 原始元数据字典，供信息面板使用
    let properties: [String: Any]
}

enum ImageDecodeError: LocalizedError {
    case unreadable(URL)
    case noBitmap(URL)

    var errorDescription: String? {
        switch self {
        case .unreadable(let url):
            return "无法读取文件：\(url.lastPathComponent)"
        case .noBitmap(let url):
            return "文件中没有可解码的图像数据：\(url.lastPathComponent)"
        }
    }
}

enum ImageDecoder {

    /// CIContext 较重，复用一个；仅用于 EXIF 方向矫正
    private static let ciContext = CIContext(options: [.cacheIntermediates: false])

    static func decode(url: URL) throws -> DecodedImage {
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
            throw ImageDecodeError.unreadable(url)
        }
        guard CGImageSourceGetCount(source) > 0 else {
            throw ImageDecodeError.noBitmap(url)
        }

        let properties = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]) ?? [:]

        // 预览：直接让 ImageIO 降采样，并把方向变换一并做掉，避免先全量解码再缩
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: AppConfig.previewMaxPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        let previewRaw = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary)

        let fullOptions: [CFString: Any] = [
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceShouldAllowFloat: true
        ]
        let fullRaw = CGImageSourceCreateImageAtIndex(source, 0, fullOptions as CFDictionary)

        // RAW 等格式全图可能解不出来，此时退回内嵌预览，保持「能看但不精」
        guard let base = fullRaw ?? previewRaw else {
            throw ImageDecodeError.noBitmap(url)
        }

        let orientation = readOrientation(from: properties)
        let full = applyOrientation(orientation, to: base)
        let preview = previewRaw ?? full
        let mid = downsample(preview, maxPixel: AppConfig.midMaxPixelSize)

        return DecodedImage(
            full: full,
            preview: preview,
            mid: mid,
            pixelWidth: pixelWidth(from: properties) ?? full.width,
            pixelHeight: pixelHeight(from: properties) ?? full.height,
            properties: properties
        )
    }

    /// 生成缩略图（用于胶片条，M3 使用）
    static func thumbnail(url: URL, maxPixelSize: Int) -> CGImage? {
        let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options as CFDictionary) else { return nil }
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary)
    }

    /// 从已有位图再降一档，成本远低于重新走一遍 ImageIO
    private static func downsample(_ image: CGImage, maxPixel: CGFloat) -> CGImage {
        let longest = CGFloat(max(image.width, image.height))
        guard longest > maxPixel else { return image }

        let ratio = maxPixel / longest
        let width = max(1, Int(CGFloat(image.width) * ratio))
        let height = max(1, Int(CGFloat(image.height) * ratio))
        let space = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }

        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? image
    }

    // MARK: - 元数据

    private static func pixelWidth(from properties: [String: Any]) -> Int? {
        (properties[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue
    }

    private static func pixelHeight(from properties: [String: Any]) -> Int? {
        (properties[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue
    }

    private static func readOrientation(from properties: [String: Any]) -> CGImagePropertyOrientation {
        let key = kCGImagePropertyOrientation as String
        let raw = (properties[key] as? NSNumber)?.uint32Value
        guard let raw, let orientation = CGImagePropertyOrientation(rawValue: raw) else {
            return .up
        }
        return orientation
    }

    private static func applyOrientation(
        _ orientation: CGImagePropertyOrientation,
        to image: CGImage
    ) -> CGImage {
        guard orientation != .up else { return image }
        let oriented = CIImage(cgImage: image).oriented(orientation)
        return ciContext.createCGImage(oriented, from: oriented.extent) ?? image
    }
}
