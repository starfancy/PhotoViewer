import AppKit
import UniformTypeIdentifiers

/// 单窗口查看器：负责「文件夹 → 列表 → 当前图 → 预取」的串联，
/// 并管理工具栏、缩略条、信息面板与全屏沉浸状态。
final class ViewerWindowController: NSWindowController {

    private let imageView = PhotoImageView()
    private let toolbar = ViewerToolbar()
    private let infoPanel = InfoPanelView()
    private let thumbnailStrip = ThumbnailStripView()
    private let thumbnailScroll = NSScrollView()
    private let zoomBadge = NSTextField(labelWithString: "")

    private let pipeline = ImagePipeline.shared
    private let prefetcher = Prefetcher()

    private var items: [PhotoItem] = []
    private var currentIndex = 0
    private var displayGeneration = 0

    private var container: ViewerContentView?
    private var infoWidthConstraint: NSLayoutConstraint!
    private var stripHeightConstraint: NSLayoutConstraint!

    private var isInfoVisible = false
    private var isStripVisible = false

    private var zoomBadgeTimer: Timer?
    private var immersiveTimer: Timer?

    private var toastTimer: Timer?
    private lazy var toastLabel: NSTextField = {
        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .white
        label.alignment = .center
        label.wantsLayer = true
        label.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.74).cgColor
        label.layer?.cornerRadius = 9
        label.isHidden = true
        label.alphaValue = 0
        label.isEditable = false
        label.isSelectable = false
        return label
    }()

    private var slideshowTimer: Timer?
    private var slideshowInterval: TimeInterval = 5
    private var slideshowActive = false
    private var slideshowPaused = false

    private enum DefaultsKey {
        static let showInfo = "PhotoViewer.showInfoPanel"
        static let showStrip = "PhotoViewer.showThumbnailStrip"
    }

    private var currentItem: PhotoItem? {
        items.indices.contains(currentIndex) ? items[currentIndex] : nil
    }

    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "PhotoViewer"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(calibratedWhite: 0.118, alpha: 1)
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName("PhotoViewer.MainWindow")

        self.init(window: window)
        configureContentView()
    }

    // MARK: - 布局

    private func configureContentView() {
        guard let window else { return }

        let container = ViewerContentView()
        window.contentView = container
        self.container = container

        thumbnailScroll.hasHorizontalScroller = true
        thumbnailScroll.autohidesScrollers = true
        thumbnailScroll.drawsBackground = false
        thumbnailScroll.contentView.drawsBackground = false
        thumbnailScroll.scrollerStyle = .overlay
        thumbnailScroll.verticalScrollElasticity = .none
        thumbnailScroll.isHidden = true
        thumbnailScroll.documentView = thumbnailStrip

        zoomBadge.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        zoomBadge.textColor = NSColor(calibratedWhite: 0.95, alpha: 1)
        zoomBadge.alignment = .center
        zoomBadge.wantsLayer = true
        zoomBadge.layer?.backgroundColor = NSColor(calibratedWhite: 0, alpha: 0.62).cgColor
        zoomBadge.layer?.cornerRadius = 7
        zoomBadge.alphaValue = 0
        zoomBadge.isHidden = true

        for view in [toolbar, imageView, infoPanel, thumbnailScroll, zoomBadge] {
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
        }
        // 工具栏置于最上层，任何绘制内容都不应盖住它
        container.addSubview(toolbar, positioned: .above, relativeTo: nil)
        infoPanel.isHidden = true

        infoWidthConstraint = infoPanel.widthAnchor.constraint(equalToConstant: 0)
        stripHeightConstraint = thumbnailScroll.heightAnchor.constraint(equalToConstant: 0)

        NSLayoutConstraint.activate([
            toolbar.topAnchor.constraint(equalTo: container.topAnchor),
            toolbar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            toolbar.heightAnchor.constraint(equalToConstant: AppConfig.toolbarHeight),

            thumbnailScroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            thumbnailScroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            thumbnailScroll.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            stripHeightConstraint,

            infoPanel.topAnchor.constraint(equalTo: toolbar.bottomAnchor),
            infoPanel.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            infoPanel.bottomAnchor.constraint(equalTo: thumbnailScroll.topAnchor),
            infoWidthConstraint,

            imageView.topAnchor.constraint(equalTo: toolbar.bottomAnchor),
            imageView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: infoPanel.leadingAnchor),
            imageView.bottomAnchor.constraint(equalTo: thumbnailScroll.topAnchor),

            zoomBadge.centerXAnchor.constraint(equalTo: imageView.centerXAnchor),
            zoomBadge.bottomAnchor.constraint(equalTo: imageView.bottomAnchor, constant: -36),
            zoomBadge.widthAnchor.constraint(equalToConstant: 74),
            zoomBadge.heightAnchor.constraint(equalToConstant: 26)
        ])

        toolbar.onPrevious = { [weak self] in self?.go(by: -1) }
        toolbar.onNext = { [weak self] in self?.go(by: 1) }
        toolbar.onToggleStrip = { [weak self] in self?.toggleThumbnailStrip() }
        toolbar.onToggleInfo = { [weak self] in self?.toggleInfoPanel() }

        imageView.onNavigate = { [weak self] delta in self?.go(by: delta) }
        imageView.onToggleStrip = { [weak self] in
            guard let self else { return }
            // 幻灯片播放时空格用于暂停/继续，其余场景仍是呼出缩略条
            if self.slideshowActive {
                self.toggleSlideshowPause()
            } else {
                self.toggleThumbnailStrip()
            }
        }
        imageView.onEscape = { [weak self] in self?.handleEscape() }
        imageView.onZoomPercentChange = { [weak self] percent in self?.toolbar.updateZoom(percent) }
        imageView.onZoomInteracted = { [weak self] percent in self?.flashZoomBadge(percent) }
        imageView.onOpenFiles = { [weak self] urls in self?.open(urls: urls) }
        imageView.placeholderText = "拖入图片，或在 Finder 中双击打开"

        infoPanel.onRevealInFinder = { [weak self] in self?.revealCurrentInFinder() }
        thumbnailStrip.onSelect = { [weak self] index in self?.selectFromStrip(index) }
        container.onMouseActivity = { [weak self] in self?.handleMouseActivity() }

        window.makeFirstResponder(imageView)

        setupFullScreenObservers()

        isInfoVisible = UserDefaults.standard.bool(forKey: DefaultsKey.showInfo)
        isStripVisible = UserDefaults.standard.bool(forKey: DefaultsKey.showStrip)
        applyPanels()
    }

    // MARK: - 面板

    private func applyPanels() {
        infoWidthConstraint.constant = isInfoVisible ? AppConfig.infoPanelWidth : 0
        infoPanel.isHidden = !isInfoVisible
        toolbar.setInfoActive(isInfoVisible)

        stripHeightConstraint.constant = isStripVisible ? AppConfig.thumbnailStripHeight : 0
        thumbnailScroll.isHidden = !isStripVisible
        toolbar.setStripActive(isStripVisible)

        if isStripVisible {
            thumbnailStrip.update(items: items, currentIndex: currentIndex)
        }

        if isInfoVisible {
            refreshInfoPanel()
        }

        container?.layoutSubtreeIfNeeded()
        syncStripWidth()
    }

    /// 缩略条宽度至少撑满可视区，避免右侧露出空白
    private func syncStripWidth() {
        let viewportWidth = thumbnailScroll.contentSize.width
        guard viewportWidth > 0 else { return }
        let target = max(thumbnailStrip.contentWidth, viewportWidth)
        guard abs(thumbnailStrip.frame.width - target) > 0.5 else { return }
        var frame = thumbnailStrip.frame
        frame.size.width = target
        thumbnailStrip.frame = frame
        thumbnailStrip.needsDisplay = true
    }

    /// 调试用：按「下一张」推进，用于量化翻页耗时
    func debugAdvance() {
        go(by: 1)
    }

    func debugZoom(percent: CGFloat) {
        imageView.setZoomPercent(percent, animated: true)
    }

    #if DEBUG
    func debugStartSlideshow(interval: TimeInterval) {
        startSlideshow(interval: interval, enterFullScreen: false)
    }

    func debugWheelZoom(factor: CGFloat) {
        imageView.debugWheelZoom(factor: factor)
    }
    #endif

    private func setInfoVisible(_ visible: Bool) {
        guard isInfoVisible != visible else { return }
        isInfoVisible = visible
        UserDefaults.standard.set(visible, forKey: DefaultsKey.showInfo)
        applyPanels()
    }

    private func setStripVisible(_ visible: Bool) {
        guard isStripVisible != visible else { return }
        isStripVisible = visible
        UserDefaults.standard.set(visible, forKey: DefaultsKey.showStrip)
        applyPanels()
    }

    func toggleInfoPanel() {
        setInfoVisible(!isInfoVisible)
        window?.makeFirstResponder(imageView)
    }

    func toggleThumbnailStrip() {
        setStripVisible(!isStripVisible)
        window?.makeFirstResponder(imageView)
    }

    private func refreshInfoPanel() {
        guard isInfoVisible else { return }
        guard let item = currentItem else {
            infoPanel.showMessage("没有可显示的图片")
            return
        }
        let metadata = ExifReader.read(url: item.url)
        infoPanel.show(metadata, fileName: item.fileName)
    }

    private func selectFromStrip(_ index: Int) {
        guard items.indices.contains(index), index != currentIndex else {
            window?.makeFirstResponder(imageView)
            return
        }
        Task { await display(index: index) }
        window?.makeFirstResponder(imageView)
    }

    private func revealCurrentInFinder() {
        guard let item = currentItem else { return }
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    // MARK: - 缩放提示浮层

    private func flashZoomBadge(_ percent: CGFloat) {
        guard percent.isFinite else { return }

        zoomBadge.stringValue = "\(Int(percent.rounded()))%"
        zoomBadge.isHidden = false
        zoomBadge.alphaValue = 1

        zoomBadgeTimer?.invalidate()
        zoomBadgeTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: false) { [weak self] _ in
            guard let self else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                self.zoomBadge.animator().alphaValue = 0
            } completionHandler: { [weak self] in
                self?.zoomBadge.isHidden = true
            }
        }
    }

    // MARK: - 全屏沉浸

    private func setupFullScreenObservers() {
        guard let window else { return }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowDidEnterFullScreen),
            name: NSWindow.didEnterFullScreenNotification,
            object: window
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowDidExitFullScreen),
            name: NSWindow.didExitFullScreenNotification,
            object: window
        )
    }

    @objc private func windowDidEnterFullScreen() {
        toolbar.alphaValue = 1
        scheduleImmersiveHide()
    }

    @objc private func windowDidExitFullScreen() {
        immersiveTimer?.invalidate()
        toolbar.alphaValue = 1
    }

    private func scheduleImmersiveHide() {
        immersiveTimer?.invalidate()
        immersiveTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: false) { [weak self] _ in
            guard let self, self.window?.styleMask.contains(.fullScreen) == true else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.3
                self.toolbar.animator().alphaValue = 0
            }
        }
    }

    private func handleMouseActivity() {
        guard window?.styleMask.contains(.fullScreen) == true else { return }

        if toolbar.alphaValue < 1 {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                self.toolbar.animator().alphaValue = 1
            }
        }
        scheduleImmersiveHide()
    }

    // MARK: - 打开

    func open(paths: [String]) {
        guard let first = paths.first else { return }

        let url = URL(fileURLWithPath: first)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            showWindow(nil)
            window?.makeKeyAndOrderFront(nil)
            showMessage("文件不存在：\(url.lastPathComponent)")
            return
        }

        let folderURL = isDirectory.boolValue ? url : url.deletingLastPathComponent()
        let selectedURL = isDirectory.boolValue ? nil : url

        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        Task { await load(folder: folderURL, selecting: selectedURL) }
    }

    func open(urls: [URL]) {
        guard urls.first != nil else { return }
        open(paths: urls.map(\.path))
    }

    private func load(folder url: URL, selecting selected: URL?) async {
        let scanned = await Task.detached(priority: .userInitiated) {
            FolderBrowser.scan(folder: url, sortOrder: .fileName)
        }.value

        items = scanned
        prefetcher.cancelAll()

        guard !items.isEmpty else {
            currentIndex = 0
            imageView.clearForNewImage()
            imageView.placeholderText = "此文件夹内没有可显示的图片"
            toolbar.update(
                fileName: url.lastPathComponent,
                index: 0,
                total: 0,
                zoomPercent: 100,
                canPrevious: false,
                canNext: false
            )
            thumbnailStrip.update(items: [], currentIndex: 0)
            refreshInfoPanel()
            window?.title = "PhotoViewer"
            return
        }

        let selectedPath = selected?.standardizedFileURL.path
        currentIndex = items.firstIndex { $0.url.standardizedFileURL.path == selectedPath } ?? 0
        DebugLog.write("scan folder=\(url.path) count=\(items.count) index=\(currentIndex)")
        await display(index: currentIndex)
    }

    // MARK: - 展示

    private func display(index startIndex: Int) async {
        guard items.indices.contains(startIndex) else { return }

        var index = startIndex
        // FR-1.9：当前文件被外部删除/移动时，从队列剔除并自动跳到相邻图
        while items.indices.contains(index),
              !FileManager.default.fileExists(atPath: items[index].url.path) {
            let removed = items.remove(at: index)
            DebugLog.write("file-missing removed=\(removed.fileName) at=\(index) total=\(items.count)")
            showToast("「\(removed.fileName)」已被删除或移动，已跳过")
            prefetcher.cancelAll()

            guard !items.isEmpty else {
                currentIndex = 0
                imageView.clearForNewImage()
                imageView.placeholderText = "列表中的图片都已不存在"
                toolbar.update(
                    fileName: "PhotoViewer", index: 0, total: 0,
                    zoomPercent: 100, canPrevious: false, canNext: false
                )
                thumbnailStrip.update(items: [], currentIndex: 0)
                refreshInfoPanel()
                window?.title = "PhotoViewer"
                return
            }
            index = min(index, items.count - 1)
        }

        currentIndex = index
        displayGeneration += 1
        let generation = displayGeneration
        let item = items[index]

        imageView.clearForNewImage()
        imageView.placeholderText = "正在加载…"
        updateToolbar()
        window?.title = "\(item.fileName) — \(index + 1)/\(items.count)"
        DebugLog.write("display index=\(index) file=\(item.fileName)")
        Perf.mark("page-\(index)-\(item.fileName)")

        // 无论面板是否可见都同步，避免展开时内容还停留在旧列表/空列表
        thumbnailStrip.update(items: items, currentIndex: index)
        syncStripWidth()
        refreshInfoPanel()

        // 命中全图缓存：一步到位
        if let cachedFull = pipeline.cachedFull(for: item) {
            imageView.setFull(cachedFull, levels: pipeline.cachedLevels(for: item))
            DebugLog.write("cache-hit file=\(item.fileName) px=\(cachedFull.width)x\(cachedFull.height)")
            Perf.mark("image-ready-\(index)-cache")
            prefetcher.schedule(around: index, items: items, pipeline: pipeline)
            return
        }

        // 两阶段：先预览，再全分辨率
        if let cachedPreview = pipeline.cachedPreview(for: item) {
            imageView.setPreview(cachedPreview)
            Perf.mark("preview-ready-\(index)-cache")
        } else if let preview = await pipeline.preview(for: item) {
            guard generation == displayGeneration else { return }
            imageView.setPreview(preview)
            Perf.mark("preview-ready-\(index)")
        }

        guard generation == displayGeneration else { return }

        if let full = await pipeline.full(for: item) {
            guard generation == displayGeneration else { return }
            imageView.setFull(full, levels: pipeline.cachedLevels(for: item))
            DebugLog.write("decoded file=\(item.fileName) full=\(full.width)x\(full.height)")
            Perf.mark("image-ready-\(index)-full")
            prefetcher.schedule(around: index, items: items, pipeline: pipeline)
        } else if !imageView.hasImage {
            DebugLog.write("decode-failed file=\(item.fileName)")
            imageView.placeholderText = "无法解码此图片（格式不支持或文件已损坏）"
            imageView.needsDisplay = true
        }
    }

    private func updateToolbar() {
        let total = items.count
        toolbar.update(
            fileName: currentItem?.fileName ?? "PhotoViewer",
            index: currentIndex,
            total: total,
            zoomPercent: imageView.currentZoomPercent,
            canPrevious: currentIndex > 0,
            canNext: currentIndex < total - 1
        )
    }

    private func showMessage(_ text: String) {
        imageView.clearForNewImage()
        imageView.placeholderText = text
        window?.makeFirstResponder(imageView)
    }

    private func go(by delta: Int) {
        guard !items.isEmpty else { return }
        let next = currentIndex + delta
        // 默认不循环（FR-2.5）
        guard items.indices.contains(next) else { return }
        Task { await display(index: next) }
    }

    // MARK: - 提示浮层

    private func showToast(_ text: String) {
        guard let container else { return }
        toastTimer?.invalidate()

        toastLabel.stringValue = text
        toastLabel.sizeToFit()
        let size = NSSize(width: toastLabel.frame.width + 30, height: toastLabel.frame.height + 14)
        toastLabel.frame = NSRect(
            x: (container.bounds.width - size.width) / 2,
            y: 34,
            width: size.width,
            height: size.height
        )
        toastLabel.isHidden = false
        toastLabel.alphaValue = 1
        container.addSubview(toastLabel, positioned: .above, relativeTo: nil)

        toastTimer = Timer.scheduledTimer(withTimeInterval: 1.9, repeats: false) { [weak self] _ in
            guard let self else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                self.toastLabel.animator().alphaValue = 0
            } completionHandler: {
                self.toastLabel.isHidden = true
            }
        }
    }

    // MARK: - 幻灯片（FR-7.4）

    func startSlideshow(interval: TimeInterval, enterFullScreen: Bool = true) {
        guard !items.isEmpty else { return }

        slideshowTimer?.invalidate()
        slideshowInterval = interval
        slideshowActive = true
        slideshowPaused = false

        if enterFullScreen, window?.styleMask.contains(.fullScreen) != true {
            window?.toggleFullScreen(nil)
        }
        // 留出全屏过渡时间，再开始计时
        scheduleSlideshowTick(after: interval + (enterFullScreen ? 1.0 : 0))
        showToast("幻灯片开始 · 每 \(Int(interval)) 秒")
        DebugLog.write("slideshow start interval=\(interval) index=\(currentIndex) total=\(items.count)")
    }

    private func scheduleSlideshowTick(after delay: TimeInterval) {
        slideshowTimer?.invalidate()
        slideshowTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            self?.advanceSlideshow()
        }
    }

    private func advanceSlideshow() {
        guard slideshowActive, !slideshowPaused else { return }
        guard !items.isEmpty else {
            stopSlideshow()
            return
        }
        // 默认不循环（FR-2.5），到末张结束并停留在末张
        guard currentIndex < items.count - 1 else {
            DebugLog.write("slideshow finished index=\(currentIndex)")
            stopSlideshow(message: "已到最后一张，幻灯片结束")
            return
        }

        let next = currentIndex + 1
        Task { [weak self] in
            guard let self else { return }
            await self.display(index: next)
            guard self.slideshowActive, !self.slideshowPaused else { return }
            self.scheduleSlideshowTick(after: self.slideshowInterval)
        }
    }

    func toggleSlideshowPause() {
        guard slideshowActive else { return }
        slideshowPaused.toggle()
        if slideshowPaused {
            slideshowTimer?.invalidate()
            slideshowTimer = nil
        } else {
            scheduleSlideshowTick(after: slideshowInterval)
        }
        showToast(slideshowPaused ? "幻灯片已暂停" : "幻灯片继续")
        DebugLog.write("slideshow paused=\(slideshowPaused)")
    }

    func stopSlideshow(message: String? = nil) {
        let wasActive = slideshowActive
        slideshowTimer?.invalidate()
        slideshowTimer = nil
        slideshowActive = false
        slideshowPaused = false

        if wasActive {
            if let message { showToast(message) }
            DebugLog.write("slideshow stop")
        }
    }

    private func handleEscape() {
        if slideshowActive {
            stopSlideshow()
        } else if window?.styleMask.contains(.fullScreen) == true {
            window?.toggleFullScreen(nil)
        } else {
            window?.performClose(nil)
        }
    }

    // MARK: - 菜单动作

    @objc func openDocument(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image, .folder]
        panel.prompt = "打开"
        panel.message = "选择一张图片，或选择一个文件夹"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(paths: [url.path])
    }

    @objc func nextPhoto(_ sender: Any?) { go(by: 1) }
    @objc func previousPhoto(_ sender: Any?) { go(by: -1) }

    @objc func zoomInAction(_ sender: Any?) { imageView.zoom(by: 1.25, animated: true) }
    @objc func zoomOutAction(_ sender: Any?) { imageView.zoom(by: 0.8, animated: true) }
    @objc func actualSizeAction(_ sender: Any?) { imageView.zoomToActualSize(animated: true) }
    @objc func fitToWindowAction(_ sender: Any?) { imageView.zoomToFit(animated: true) }

    @objc func rotateLeftAction(_ sender: Any?) { imageView.rotate(byQuarters: -1) }
    @objc func rotateRightAction(_ sender: Any?) { imageView.rotate(byQuarters: 1) }
    @objc func resetRotationAction(_ sender: Any?) { imageView.resetRotation() }

    @objc func toggleInfoPanelAction(_ sender: Any?) { toggleInfoPanel() }
    @objc func toggleThumbnailStripAction(_ sender: Any?) { toggleThumbnailStrip() }
    @objc func revealInFinderAction(_ sender: Any?) { revealCurrentInFinder() }

    @objc func startSlideshowAction(_ sender: Any?) { startSlideshow(interval: 5) }
    @objc func startSlideshow3sAction(_ sender: Any?) { startSlideshow(interval: 3) }
    @objc func startSlideshow5sAction(_ sender: Any?) { startSlideshow(interval: 5) }
    @objc func startSlideshow10sAction(_ sender: Any?) { startSlideshow(interval: 10) }
    @objc func toggleSlideshowPauseAction(_ sender: Any?) { toggleSlideshowPause() }
    @objc func stopSlideshowAction(_ sender: Any?) { stopSlideshow() }

    #if DEBUG
    // 调试覆盖只影响本次运行，不写入偏好，避免污染下次启动的默认状态
    func setInfoVisibleForDebug() {
        isInfoVisible = true
        applyPanels()
    }
    func setStripVisibleForDebug() {
        isStripVisible = true
        applyPanels()
    }
    #endif
}

/// 只多做一件事：跟踪鼠标移动，用于全屏时唤出工具栏。
final class ViewerContentView: NSView {

    var onMouseActivity: (() -> Void)?

    private var trackingArea: NSTrackingArea?

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setFillColor(AppConfig.canvasBackground)
        ctx.fill(bounds)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        onMouseActivity?()
    }
}
