import AppKit
import QuartzCore

/// 自绘图像视图：负责缩放、平移、双击切换、滚轮与捏合、键盘翻页。
/// 用单一 NSView 承载而不是 NSScrollView，是为了把缩放锚点、边界约束和手型光标完全控在手里。
final class PhotoImageView: NSView {

    enum ZoomMode {
        case fit        // 适应窗口
        case actual     // 100% 实际像素
        case manual     // 用户手动缩放的任意比例
    }

    var onNavigate: ((Int) -> Void)?
    var onToggleStrip: (() -> Void)?
    var onEscape: (() -> Void)?
    var onOpenFiles: (([URL]) -> Void)?
    var onZoomInteracted: ((CGFloat) -> Void)?
    var onZoomPercentChange: ((CGFloat) -> Void)?

    var placeholderText: String = "拖入图片，或在 Finder 中双击打开" {
        didSet { needsDisplay = true }
    }

    private var fullImage: CGImage?
    /// 分级位图（宽从小到大）：中间档、预览。全图另存 fullImage
    private var levels: [CGImage] = []
    private var imagePixelSize = CGSize.zero
    private var rotationQuarters = 0

    private var zoomMode: ZoomMode = .fit
    private var manualPercent: CGFloat = 100
    /// 每个图像像素占用的 point 数。100% 时为 1 / backingScaleFactor。
    private var scale: CGFloat = 1
    private var panOffset = CGPoint.zero

    private var dragOrigin: CGPoint?
    private var offsetAtDragStart = CGPoint.zero
    private var isDragHighlighted = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }

    var hasImage: Bool { fullImage != nil || !levels.isEmpty }

    var currentZoomPercent: CGFloat { scale * backingScaleFactor * 100 }

    private var backingScaleFactor: CGFloat { window?.backingScaleFactor ?? 2 }

    private var displayPixelSize: CGSize {
        rotationQuarters % 2 == 0
            ? imagePixelSize
            : CGSize(width: imagePixelSize.height, height: imagePixelSize.width)
    }

    private var displaySize: CGSize {
        CGSize(width: displayPixelSize.width * scale, height: displayPixelSize.height * scale)
    }

    private var canPan: Bool {
        hasImage && (displaySize.width > bounds.width + 1 || displaySize.height > bounds.height + 1)
    }

    // MARK: - 生命周期

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        guard changed else { return }
        stopZoomAnimation()

        if zoomMode == .fit {
            panOffset = .zero
            updateScale()
        } else {
            updateScale()
        }
        window?.invalidateCursorRects(for: self)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: canPan ? .openHand : .arrow)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: - 图像输入

    func clearForNewImage() {
        stopZoomAnimation()
        cancelPendingWheelZoom()
        fullImage = nil
        levels = []
        imagePixelSize = .zero
        rotationQuarters = 0
        zoomMode = .fit
        manualPercent = 100
        scale = 1
        panOffset = .zero
        dragOrigin = nil
        onZoomPercentChange?(100)
        needsDisplay = true
    }

    func setPreview(_ image: CGImage) {
        levels = [image]
        if fullImage == nil {
            imagePixelSize = CGSize(width: image.width, height: image.height)
        }
        updateScale()
    }

    func setFull(_ image: CGImage, levels newLevels: [CGImage] = []) {
        fullImage = image
        levels = newLevels
            .sorted { $0.width < $1.width }
            .filter { $0.width < image.width }
        imagePixelSize = CGSize(width: image.width, height: image.height)
        updateScale()
    }

    // MARK: - 缩放

    func zoomToFit(animated: Bool = false) {
        cancelPendingWheelZoom()
        let target = fitScale()
        zoomMode = .fit
        manualPercent = 100

        if animated {
            startZoomAnimation(to: target, pan: .zero)
        } else {
            stopZoomAnimation()
            panOffset = .zero
            updateScale()
        }
        onZoomInteracted?(target * backingScaleFactor * 100)
    }

    func zoomToActualSize(animated: Bool = false) {
        cancelPendingWheelZoom()
        let target = 1 / backingScaleFactor
        zoomMode = .actual
        manualPercent = 100

        if animated {
            startZoomAnimation(to: target, pan: panPreservingViewCenter(for: target))
        } else {
            stopZoomAnimation()
            updateScale()
        }
        onZoomInteracted?(100)
    }

    func toggleZoom() {
        if zoomMode == .actual {
            zoomToFit(animated: true)
        } else {
            zoomToActualSize(animated: true)
        }
    }

    func setZoomPercent(_ percent: CGFloat, anchor: CGPoint? = nil, animated: Bool = false) {
        guard hasImage, imagePixelSize.width > 0 else { return }
        cancelPendingWheelZoom()

        let clamped = min(max(percent, AppConfig.minimumZoomPercent), AppConfig.maximumZoomPercent)
        let newScale = clamped / 100 / backingScaleFactor
        guard abs(newScale - scale) > 0.00001 else { return }

        // 让锚点下的图像内容保持不动
        let targetPan = targetPanOffset(forScale: newScale, anchor: anchor)

        zoomMode = .manual
        manualPercent = clamped

        if animated {
            startZoomAnimation(to: newScale, pan: targetPan)
        } else {
            stopZoomAnimation()
            scale = newScale
            panOffset = targetPan
            clampPan()
            onZoomPercentChange?(currentZoomPercent)
            onZoomInteracted?(currentZoomPercent)
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
        }
    }

    func zoom(by factor: CGFloat, anchor: CGPoint? = nil, animated: Bool = false) {
        setZoomPercent(currentZoomPercent * factor, anchor: anchor, animated: animated)
    }

    private func targetPanOffset(forScale newScale: CGFloat, anchor: CGPoint?) -> CGPoint {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let anchorPoint = anchor ?? center
        let viewVector = CGPoint(x: anchorPoint.x - center.x, y: anchorPoint.y - center.y)
        let imageVector = CGPoint(
            x: (viewVector.x - panOffset.x) / scale,
            y: (viewVector.y - panOffset.y) / scale
        )
        return CGPoint(
            x: viewVector.x - imageVector.x * newScale,
            y: viewVector.y - imageVector.y * newScale
        )
    }

    /// 以视图中心为不动点，换算目标缩放下的 pan
    private func panPreservingViewCenter(for newScale: CGFloat) -> CGPoint {
        CGPoint(x: panOffset.x * newScale / scale, y: panOffset.y * newScale / scale)
    }

    // MARK: - 缩放动效
    // 自绘视图的属性不是 Core Animation 的可动画属性，用 CADisplayLink 逐帧插值最直接。

    private struct ZoomAnimation {
        let startScale: CGFloat
        let targetScale: CGFloat
        let startPan: CGPoint
        let targetPan: CGPoint
        let startTime: CFTimeInterval
        let duration: CFTimeInterval
    }

    private var zoomLink: CADisplayLink?
    private var zoomAnimation: ZoomAnimation?
    /// 滚轮提交的动画进行中：浮层保持显示累计目标值，不随中间帧回落
    private var wheelCommitAnimating = false
    private var isAnimatingZoom: Bool { zoomAnimation != nil }

    private func startZoomAnimation(
        to targetScale: CGFloat,
        pan targetPan: CGPoint,
        duration: CFTimeInterval = 0.22
    ) {
        stopZoomAnimation()

        let scaleDelta = abs(targetScale - scale)
        let panDelta = max(abs(targetPan.x - panOffset.x), abs(targetPan.y - panOffset.y))
        guard scaleDelta > 0.0005 || panDelta > 0.5 else { return }

        zoomAnimation = ZoomAnimation(
            startScale: scale,
            targetScale: targetScale,
            startPan: panOffset,
            targetPan: targetPan,
            startTime: CACurrentMediaTime(),
            duration: duration
        )
        onZoomInteracted?(currentZoomPercent)

        let link = displayLink(target: self, selector: #selector(stepZoomAnimation(_:)))
        link.add(to: .main, forMode: .common)
        zoomLink = link
    }

    @objc private func stepZoomAnimation(_ link: CADisplayLink) {
        guard let animation = zoomAnimation else {
            stopZoomAnimation()
            return
        }

        let progress = min(1, max(0, (CACurrentMediaTime() - animation.startTime) / animation.duration))
        let eased = 1 - pow(1 - progress, 3)

        // 缩放走几何插值，倍率变化更均匀；平移同步线性插值
        let ratio = animation.targetScale / animation.startScale
        scale = animation.startScale * pow(ratio, eased)
        panOffset = CGPoint(
            x: animation.startPan.x + (animation.targetPan.x - animation.startPan.x) * eased,
            y: animation.startPan.y + (animation.targetPan.y - animation.startPan.y) * eased
        )
        clampPan()
        needsDisplay = true
        if !wheelCommitAnimating {
            onZoomPercentChange?(currentZoomPercent)
        }

        #if DEBUG
        DebugLog.write(String(format: "zoom-frame t=%.2f scale=%.4f pct=%.1f%%", progress, scale, currentZoomPercent))
        #endif

        if progress >= 1 {
            scale = animation.targetScale
            panOffset = animation.targetPan
            clampPan()
            needsDisplay = true
            wheelCommitAnimating = false
            stopZoomAnimation()
            onZoomPercentChange?(currentZoomPercent)
            onZoomInteracted?(currentZoomPercent)
        }
    }

    private func stopZoomAnimation() {
        zoomLink?.invalidate()
        zoomLink = nil
        zoomAnimation = nil
        wheelCommitAnimating = false
    }

    // MARK: - 滚轮蓄力缩放
    // 滚动/捏合期间只累计目标比例并更新数值，停止 0.18 秒后再一次性动画到位，
    // 避免连续事件下每帧都起动画、互相打断。

    private var wheelPendingPercent: CGFloat?
    private var wheelAnchor: CGPoint?
    private var wheelToken = 0

    private func queueWheelZoom(by factor: CGFloat, anchor: CGPoint?) {
        guard hasImage else { return }
        // 上一次动画还没跑完就从当前视觉比例接着累计，不让数值倒退
        stopZoomAnimation()

        let base = wheelPendingPercent ?? currentZoomPercent
        let target = min(max(base * factor, AppConfig.minimumZoomPercent), AppConfig.maximumZoomPercent)
        wheelPendingPercent = target
        wheelAnchor = anchor
        onZoomPercentChange?(target)
        onZoomInteracted?(target)

        wheelToken += 1
        let token = wheelToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            guard let self, self.wheelToken == token else { return }
            self.commitWheelZoom()
        }
    }

    private func commitWheelZoom() {
        guard let target = wheelPendingPercent else { return }
        let anchor = wheelAnchor
        wheelPendingPercent = nil
        wheelAnchor = nil

        #if DEBUG
        DebugLog.write(String(format: "wheel-commit target=%.1f%% from=%.1f%%", target, currentZoomPercent))
        #endif

        wheelCommitAnimating = true
        setZoomPercent(target, anchor: anchor, animated: true)
        if !isAnimatingZoom {
            wheelCommitAnimating = false
            onZoomPercentChange?(currentZoomPercent)
        }
    }

    #if DEBUG
    func debugWheelZoom(factor: CGFloat) {
        queueWheelZoom(by: factor, anchor: nil)
    }
    #endif

    private func cancelPendingWheelZoom() {
        wheelToken += 1
        wheelPendingPercent = nil
        wheelAnchor = nil
    }

    func rotate(byQuarters delta: Int) {
        guard hasImage else { return }
        rotationQuarters = (rotationQuarters + delta) % 4
        if rotationQuarters < 0 { rotationQuarters += 4 }
        if zoomMode == .fit { panOffset = .zero }
        updateScale()
    }

    func resetRotation() {
        guard rotationQuarters != 0 else { return }
        rotationQuarters = 0
        if zoomMode == .fit { panOffset = .zero }
        updateScale()
    }

    private func updateScale() {
        switch zoomMode {
        case .fit:
            scale = fitScale()
        case .actual:
            scale = 1 / backingScaleFactor
            manualPercent = 100
        case .manual:
            scale = manualPercent / 100 / backingScaleFactor
        }
        clampPan()
        onZoomPercentChange?(currentZoomPercent)
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    private func fitScale() -> CGFloat {
        guard imagePixelSize.width > 0, imagePixelSize.height > 0 else { return 1 }
        let size = displayPixelSize
        let available = CGSize(width: max(bounds.width, 1), height: max(bounds.height, 1))
        let fitted = min(available.width / size.width, available.height / size.height)
        // 小图不放大超过 100%（FR-3.1）
        return min(fitted, 1 / backingScaleFactor)
    }

    private func clampPan() {
        let size = displaySize
        let maxX = max(0, (size.width - bounds.width) / 2)
        let maxY = max(0, (size.height - bounds.height) / 2)
        panOffset.x = min(max(panOffset.x, -maxX), maxX)
        panOffset.y = min(max(panOffset.y, -maxY), maxY)
    }

    // MARK: - 绘制

    private var hasMarkedFirstFrame = false

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        ctx.setFillColor(AppConfig.canvasBackground)
        ctx.fill(bounds)

        guard let image = imageForDisplay() else {
            drawPlaceholder()
            if isDragHighlighted { drawDragHighlight() }
            return
        }

        let renderSize = CGSize(
            width: imagePixelSize.width * scale,
            height: imagePixelSize.height * scale
        )
        let center = CGPoint(x: bounds.midX + panOffset.x, y: bounds.midY + panOffset.y)

        ctx.saveGState()
        // 裁剪到画布边界：放大/平移后图像会大于视图，
        // 不裁剪就会画到顶部工具栏与右侧信息面板上。
        ctx.clip(to: bounds)
        ctx.translateBy(x: center.x, y: center.y)
        if rotationQuarters != 0 {
            ctx.rotate(by: CGFloat(rotationQuarters % 4) * .pi / 2)
        }
        ctx.interpolationQuality = interpolationQuality()
        if !hasMarkedFirstFrame {
            hasMarkedFirstFrame = true
            Perf.mark("first-frame-drawn")
        }
        ctx.draw(
            image,
            in: CGRect(
                x: -renderSize.width / 2,
                y: -renderSize.height / 2,
                width: renderSize.width,
                height: renderSize.height
            )
        )
        ctx.restoreGState()

        if isDragHighlighted {
            drawDragHighlight()
        }
    }

    /// 显示所需像素不超过预览图时用预览图，避免为了缩小显示而画全分辨率大图。
    private func imageForDisplay() -> CGImage? {
        guard let full = fullImage else { return levels.last }

        let neededPixelWidth = imagePixelSize.width * scale * backingScaleFactor
        for level in levels where CGFloat(level.width) * 1.05 >= neededPixelWidth {
            return level
        }
        return full
    }

    private func interpolationQuality() -> CGInterpolationQuality {
        // 动画期间降一档插值质量，保证 60fps 的观感优先于静态清晰度
        if isAnimatingZoom { return .low }
        return scale * backingScaleFactor >= 1.0 ? .none : .high
    }

    private func drawPlaceholder() {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center

        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 14, weight: .regular),
            .foregroundColor: NSColor(calibratedWhite: 0.55, alpha: 1),
            .paragraphStyle: paragraph
        ]
        let rect = NSRect(x: bounds.midX - 260, y: bounds.midY - 12, width: 520, height: 24)
        (placeholderText as NSString).draw(in: rect, withAttributes: attributes)
    }

    // MARK: - 交互

    override func scrollWheel(with event: NSEvent) {
        guard hasImage else { return }
        let raw = event.scrollingDeltaY
        guard raw != 0 else { return }

        let delta = event.hasPreciseScrollingDeltas ? raw : raw * 6
        let anchor = convert(event.locationInWindow, from: nil)
        let factor = CGFloat(pow(1.0 + 0.01, Double(delta)))
        queueWheelZoom(by: factor, anchor: anchor)
    }

    override func magnify(with event: NSEvent) {
        guard hasImage else { return }
        let anchor = convert(event.locationInWindow, from: nil)
        queueWheelZoom(by: 1 + event.magnification, anchor: anchor)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)

        if event.clickCount == 2 {
            toggleZoom()
            return
        }

        guard canPan else { return }
        dragOrigin = convert(event.locationInWindow, from: nil)
        offsetAtDragStart = panOffset
        NSCursor.closedHand.set()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin = dragOrigin else { return }
        let point = convert(event.locationInWindow, from: nil)
        panOffset = CGPoint(
            x: offsetAtDragStart.x + (point.x - origin.x),
            y: offsetAtDragStart.y + (point.y - origin.y)
        )
        clampPan()
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard dragOrigin != nil else { return }
        dragOrigin = nil
        (canPan ? NSCursor.openHand : NSCursor.arrow).set()
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123, 126:  // ← / ↑
            onNavigate?(-1)
        case 124, 125:  // → / ↓
            onNavigate?(1)
        case 49:        // 空格：呼出/收起缩略条（幻灯片中为暂停/继续）
            onToggleStrip?()
        case 53:        // Esc：退出幻灯片 / 全屏 / 关闭窗口
            onEscape?()
        default:
            super.keyDown(with: event)
        }
    }

    // MARK: - 拖拽打开

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard containsFileURL(sender) else { return [] }
        isDragHighlighted = true
        needsDisplay = true
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        containsFileURL(sender) ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        isDragHighlighted = false
        needsDisplay = true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isDragHighlighted = false
        needsDisplay = true

        guard let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], !urls.isEmpty else {
            return false
        }

        onOpenFiles?(urls)
        return true
    }

    private func containsFileURL(_ sender: NSDraggingInfo) -> Bool {
        sender.draggingPasteboard.canReadObject(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        )
    }

    private func drawDragHighlight() {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        ctx.saveGState()
        ctx.setStrokeColor(NSColor(calibratedWhite: 1, alpha: 0.42).cgColor)
        ctx.setLineWidth(2)
        ctx.setLineDash(phase: 0, lengths: [8, 6])
        ctx.stroke(bounds.insetBy(dx: 10, dy: 10))
        ctx.restoreGState()

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 15, weight: .medium),
            .foregroundColor: NSColor(calibratedWhite: 0.9, alpha: 1),
            .paragraphStyle: paragraph
        ]
        let rect = NSRect(x: bounds.midX - 160, y: bounds.midY - 12, width: 320, height: 24)
        ("松开以打开" as NSString).draw(in: rect, withAttributes: attributes)
    }
}
