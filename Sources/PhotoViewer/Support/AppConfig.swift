import CoreGraphics
import Foundation

/// 全局常量：与需求文档第 3、5、6 章对齐，集中在此便于后续接设置面板。
enum AppConfig {

    // MARK: 视图

    /// 图像区域底色（深灰，避免白底干扰观感）
    static let canvasBackground = CGColor(red: 0.118, green: 0.118, blue: 0.118, alpha: 1.0)
    /// 工具栏背景
    static let barBackground = CGColor(red: 0.157, green: 0.157, blue: 0.157, alpha: 1.0)
    /// 缩略条背景
    static let stripBackground = CGColor(red: 0.098, green: 0.098, blue: 0.098, alpha: 1.0)

    static let toolbarHeight: CGFloat = 46
    static let thumbnailStripHeight: CGFloat = 86
    static let infoPanelWidth: CGFloat = 300

    static let minimumZoomPercent: CGFloat = 10
    static let maximumZoomPercent: CGFloat = 1600

    // MARK: 解码与缓存

    /// 两阶段加载中的预览图最大边长（像素）
    static let previewMaxPixelSize: CGFloat = 2048
    /// mipmap 中间档位最大边长（像素）
    static let midMaxPixelSize: CGFloat = 1024
    /// 内存位图缓存预算（FR-5.5）
    static let memoryCacheLimitBytes = 512 * 1024 * 1024
    /// 预取窗口：当前图前后各 N 张（FR-5.1）
    static let prefetchRadius = 3
    /// 解码并发上限，避免在 Intel Mac 上打满 CPU
    static let maxConcurrentDecodes = 4

    // MARK: 目录浏览

    static let supportedExtensionsNotice = "JPEG / PNG / HEIC / TIFF / BMP / GIF / WebP / AVIF 及系统可解码的其他格式"
}
