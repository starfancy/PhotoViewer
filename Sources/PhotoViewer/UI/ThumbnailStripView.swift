import AppKit

/// 底部缩略条：自绘 + 只画可见区间，目录上千张也不会为每张建视图。
final class ThumbnailStripView: NSView {

    var onSelect: ((Int) -> Void)?

    private(set) var items: [PhotoItem] = []
    private(set) var currentIndex = 0

    private let thumbnailSide: CGFloat = 62
    private let spacing: CGFloat = 8
    private let horizontalInset: CGFloat = 12
    private var thumbnails: [Int: CGImage] = [:]
    private var loadingIndexes: Set<Int> = []
    /// 解码失败的不再重试，避免坏文件每次重绘都重新解码
    private var failedIndexes: Set<Int> = []

    override var isFlipped: Bool { true }

    var contentWidth: CGFloat {
        guard !items.isEmpty else { return 0 }
        return horizontalInset * 2 + CGFloat(items.count) * thumbnailSide + CGFloat(items.count - 1) * spacing
    }

    func update(items newItems: [PhotoItem], currentIndex newIndex: Int) {
        // 列表整体变了（换文件夹、文件增删）就必须丢弃旧缩略图：
        // 缩略图按索引缓存，索引在新旧列表之间会重合，不清就会显示上一个文件夹的图。
        let midNew = newItems.count > 2 ? newItems[newItems.count / 2] : nil
        let midOld = items.count > 2 ? items[items.count / 2] : nil
        let listChanged = newItems.count != items.count
            || newItems.first != items.first
            || newItems.last != items.last
            || midNew != midOld

        self.items = newItems
        self.currentIndex = newIndex

        if listChanged {
            thumbnails.removeAll()
            loadingIndexes.removeAll()
            failedIndexes.removeAll()
            DebugLog.write("strip reset count=\(newItems.count) folder=\(newItems.first?.url.deletingLastPathComponent().lastPathComponent ?? "-")")
        }

        frame.size = NSSize(width: max(contentWidth, 1), height: AppConfig.thumbnailStripHeight)
        DebugLog.write("strip update count=\(newItems.count) contentWidth=\(contentWidth) frame=\(frame)")
        needsDisplay = true
        scrollToCurrent(animated: false)
    }

    func setCurrentIndex(_ index: Int) {
        guard currentIndex != index else { return }
        currentIndex = index
        needsDisplay = true
        scrollToCurrent(animated: true)
    }

    func rectForIndex(_ index: Int) -> NSRect {
        NSRect(
            x: horizontalInset + CGFloat(index) * (thumbnailSide + spacing),
            y: (bounds.height - thumbnailSide) / 2,
            width: thumbnailSide,
            height: thumbnailSide
        )
    }

    private func scrollToCurrent(animated: Bool) {
        guard items.indices.contains(currentIndex) else { return }
        let rect = rectForIndex(currentIndex).insetBy(dx: -spacing, dy: 0)
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                scrollToVisible(rect)
            }
        } else {
            scrollToVisible(rect)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        // 面板收起时不要触发缩略图解码
        guard !isHiddenOrHasHiddenAncestor else { return }
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        ctx.setFillColor(AppConfig.stripBackground)
        ctx.fill(bounds)

        guard !items.isEmpty else { return }

        let visible = visibleIndexes()
        for index in visible {
            let rect = rectForIndex(index)
            drawCell(index: index, rect: rect, in: ctx)
        }
    }

    private func visibleIndexes() -> [Int] {
        guard !items.isEmpty else { return [] }
        let step = thumbnailSide + spacing
        let lower = max(0, Int(floor((bounds.minX - horizontalInset) / step)) - 1)
        let upper = min(items.count - 1, Int(ceil((bounds.maxX - horizontalInset) / step)) + 1)
        guard lower <= upper else { return [] }
        return Array(lower...upper)
    }

    private func drawCell(index: Int, rect: NSRect, in ctx: CGContext) {
        if let image = thumbnails[index] {
            ctx.saveGState()
            ctx.interpolationQuality = .high
            let fitted = aspectFit(
                source: CGSize(width: image.width, height: image.height),
                target: rect.size
            )
            let target = NSRect(
                x: rect.midX - fitted.width / 2,
                y: rect.midY - fitted.height / 2,
                width: fitted.width,
                height: fitted.height
            )
            // 本视图是 flipped，而 CGImage 以左下为原点，直接绘制会上下颠倒
            ctx.translateBy(x: 0, y: target.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(image, in: CGRect(x: target.minX, y: 0, width: target.width, height: target.height))
            ctx.restoreGState()
        } else {
            ctx.setFillColor(NSColor(calibratedWhite: 0.24, alpha: 1).cgColor)
            ctx.fill(rect.insetBy(dx: 2, dy: 2))
            requestThumbnail(index)
        }

        if index == currentIndex {
            ctx.setStrokeColor(NSColor(calibratedWhite: 0.95, alpha: 1).cgColor)
            ctx.setLineWidth(2)
            ctx.stroke(rect.insetBy(dx: -3, dy: -3))
        } else if items.indices.contains(currentIndex), abs(index - currentIndex) <= 1 {
            ctx.setStrokeColor(NSColor(calibratedWhite: 1, alpha: 0.16).cgColor)
            ctx.setLineWidth(1)
            ctx.stroke(rect.insetBy(dx: -1, dy: -1))
        }
    }

    private func aspectFit(source: CGSize, target: CGSize) -> CGSize {
        guard source.width > 0, source.height > 0 else { return target }
        let ratio = min(target.width / source.width, target.height / source.height)
        return CGSize(width: source.width * ratio, height: source.height * ratio)
    }

    private func requestThumbnail(_ index: Int) {
        // 面板收起或窗口未显示时不解码，展开后再按需取
        guard !isHiddenOrHasHiddenAncestor, window?.isVisible == true else { return }
        guard items.indices.contains(index),
              thumbnails[index] == nil,
              !loadingIndexes.contains(index),
              !failedIndexes.contains(index) else { return }

        loadingIndexes.insert(index)
        let item = items[index]

        Task { [weak self] in
            let image = await ImagePipeline.shared.thumbnail(for: item)
            guard let self else { return }
            self.loadingIndexes.remove(index)
            guard let image, self.items.indices.contains(index), self.items[index].url == item.url else {
                if self.items.indices.contains(index), self.items[index].url == item.url {
                    self.failedIndexes.insert(index)
                    self.needsDisplay = true
                }
                return
            }
            self.thumbnails[index] = image
            self.needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard !items.isEmpty else { return }
        let point = convert(event.locationInWindow, from: nil)
        let step = thumbnailSide + spacing
        let index = Int((point.x - horizontalInset) / step)

        guard items.indices.contains(index) else { return }
        let rect = rectForIndex(index)
        guard rect.insetBy(dx: -spacing / 2, dy: 0).contains(point) else { return }
        onSelect?(index)
    }
}
