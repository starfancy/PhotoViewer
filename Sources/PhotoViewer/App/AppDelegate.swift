import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {

    private var windowController: ViewerWindowController?
    private var lastOpenSignature = ""
    private var lastOpenTime = Date.distantPast

    func applicationDidFinishLaunching(_ notification: Notification) {
        Perf.mark("app-launch")
        MenuBuilder.install()
        _ = ensureWindowController()

        // 支持直接执行二进制时带文件参数（FR-1.2 的补充路径）
        let launchArguments = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-") }
        if let first = launchArguments.first {
            windowController?.open(paths: [first])
        }

        #if DEBUG
        scheduleSnapshotIfNeeded()
        scheduleDebugPanelOverrides()
        #endif

        schedulePressureSimulationIfNeeded()

        #if DEBUG
        scheduleAutoSwitchIfNeeded()
        scheduleAutoAdvanceIfNeeded()
        scheduleZoomAnimationIfNeeded()
        scheduleWheelZoomIfNeeded()
        scheduleSlideshowIfNeeded()
        #endif

        NSApp.activate(ignoringOtherApps: true)
        Perf.mark("app-ready")
    }

    #if DEBUG
    /// 调试用：PV_AUTO_SWITCH=文件路径 时在启动后切到另一个文件（验证换文件夹时队列/缩略图清理）
    private func scheduleAutoSwitchIfNeeded() {
        guard let path = ProcessInfo.processInfo.environment["PV_AUTO_SWITCH"] else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { [weak self] in
            self?.windowController?.open(paths: [path])
        }
    }

    /// 调试用：PV_AUTO_NEXT=次数 时自动向后翻页，用于量化翻页耗时
    private func scheduleAutoAdvanceIfNeeded() {
        guard let raw = ProcessInfo.processInfo.environment["PV_AUTO_NEXT"],
              let count = Int(raw), count > 0 else { return }

        for step in 0..<count {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2 + Double(step) * 0.9) { [weak self] in
                self?.windowController?.debugAdvance()
            }
        }
    }
    /// 调试用：PV_ZOOM_ANIM=百分比 启动 1.5s 后触发一次带动画的缩放，用于验证逐帧插值
    private func scheduleZoomAnimationIfNeeded() {
        guard let raw = ProcessInfo.processInfo.environment["PV_ZOOM_ANIM"],
              let percent = Double(raw) else { return }

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            DebugLog.write("zoom-anim request target=\(percent)%")
            self?.windowController?.debugZoom(percent: CGFloat(percent))
        }
    }
    /// 调试用：PV_WHEEL_ZOOM=1 时模拟连续滚轮（5 次 ×1.06，间隔 40ms），
    /// 用于验证「累积比例 → 停手后一次性动画到位」
    private func scheduleWheelZoomIfNeeded() {
        guard ProcessInfo.processInfo.environment["PV_WHEEL_ZOOM"] != nil else { return }

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            DebugLog.write("wheel-seq start (5 steps ×1.06)")
            for step in 0..<5 {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(step) * 0.04) { [weak self] in
                    self?.windowController?.debugWheelZoom(factor: 1.06)
                }
            }
        }
    }
    /// 调试用：PV_SLIDESHOW=间隔秒 时自动开始幻灯片（不进全屏，避免扰动桌面），
    /// 用于验证计时翻页、暂停与到末张结束
    private func scheduleSlideshowIfNeeded() {
        guard let raw = ProcessInfo.processInfo.environment["PV_SLIDESHOW"],
              let interval = Double(raw) else { return }

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            DebugLog.write("slideshow debug start interval=\(interval)")
            self?.windowController?.debugStartSlideshow(interval: interval)
        }
    }
    #endif

    /// 调试用：PV_PRESSURE_AFTER=秒 时在指定秒数后模拟一次系统内存告警，
    /// 用于验证缓存收缩是否按预期把预算降到 64MB。
    private func schedulePressureSimulationIfNeeded() {
        guard let raw = ProcessInfo.processInfo.environment["PV_PRESSURE_AFTER"],
              let seconds = Double(raw) else { return }

        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            Perf.mark("pressure-before")
            ImagePipeline.shared.simulateMemoryPressure()
            Perf.mark("pressure-after")
        }
    }

    #if DEBUG
    /// 调试用：PV_SNAPSHOT=/path/to.png 时把窗口内容渲染成图片后退出。
    /// 走 NSView 的缓存绘制，不依赖屏幕录制权限。
    private func scheduleSnapshotIfNeeded() {
        guard let output = ProcessInfo.processInfo.environment["PV_SNAPSHOT"] else { return }

        let delay = Double(ProcessInfo.processInfo.environment["PV_SNAPSHOT_DELAY"] ?? "") ?? 2.5
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            defer { NSApp.terminate(nil) }
            guard let view = self?.windowController?.window?.contentView else { return }
            view.layoutSubtreeIfNeeded()

            DebugLog.write("snapshot container=\(view.frame)")
            for sub in view.subviews {
                DebugLog.write("  sub \(type(of: sub)) frame=\(sub.frame) hidden=\(sub.isHidden) alpha=\(sub.alphaValue)")
            }

            guard let representation = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: max(1, Int(view.bounds.width * 2)),
                pixelsHigh: max(1, Int(view.bounds.height * 2)),
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ) else { return }
            representation.size = view.bounds.size

            // layer-backed 控件在直接 draw 时会画出镜像文字，截图前先摘掉 layer
            func stripLayers(_ node: NSView) {
                node.wantsLayer = false
                for child in node.subviews { stripLayers(child) }
            }
            stripLayers(view)

            guard let context = NSGraphicsContext(bitmapImageRep: representation) else { return }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            context.cgContext.setFillColor(AppConfig.canvasBackground)
            context.cgContext.fill(CGRect(origin: .zero, size: view.bounds.size))

            // 直接按视图树逐层调用 draw，绕开 layer-backed 视图在离屏合成时被跳过的问题
            func renderTree(_ node: NSView) {
                node.draw(node.bounds)
                for subview in node.subviews where !subview.isHidden && subview.alphaValue > 0 {
                    // frame 相对父视图 bounds 坐标；滚动容器里 bounds.origin 会偏移
                    let offsetX = subview.frame.minX - node.bounds.minX
                    let offsetY = subview.frame.minY - node.bounds.minY
                    context.cgContext.saveGState()
                    context.cgContext.clip(to: CGRect(x: offsetX, y: offsetY, width: subview.frame.width, height: subview.frame.height))
                    context.cgContext.translateBy(x: offsetX, y: offsetY)
                    if subview.isFlipped {
                        context.cgContext.translateBy(x: 0, y: subview.frame.height)
                        context.cgContext.scaleBy(x: 1, y: -1)
                    }
                    renderTree(subview)
                    context.cgContext.restoreGState()
                }
            }
            renderTree(view)

            NSGraphicsContext.restoreGraphicsState()

            guard let data = representation.representation(using: .png, properties: [:]) else { return }
            try? data.write(to: URL(fileURLWithPath: output))
        }
    }

    /// 调试用：PV_SHOW_INFO / PV_SHOW_STRIP 控制面板是否展开，便于无头截图。
    private func scheduleDebugPanelOverrides() {
        let environment = ProcessInfo.processInfo.environment
        guard environment["PV_SHOW_INFO"] != nil || environment["PV_SHOW_STRIP"] != nil else { return }

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let controller = self?.windowController else { return }
            if environment["PV_SHOW_INFO"] != nil { controller.setInfoVisibleForDebug() }
            if environment["PV_SHOW_STRIP"] != nil { controller.setStripVisibleForDebug() }
        }
    }
    #endif

    // MARK: - 接收 Finder / open 命令发来的文件

    func application(_ application: NSApplication, open urls: [URL]) {
        handle(urls: urls)
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        handle(urls: filenames.map { URL(fileURLWithPath: $0) })
        sender.reply(toOpenOrPrint: .success)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            windowController?.showWindow(nil)
        }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    // MARK: - 内部

    private func handle(urls: [URL]) {
        guard let first = urls.first else { return }

        // 两套打开回调可能对同一次启动都触发，做一次去重
        let signature = urls.map(\.path).joined(separator: "\n")
        if signature == lastOpenSignature, Date().timeIntervalSince(lastOpenTime) < 0.5 {
            return
        }
        lastOpenSignature = signature
        lastOpenTime = Date()

        ensureWindowController().open(paths: urls.map(\.path))
        _ = first
    }

    @discardableResult
    private func ensureWindowController() -> ViewerWindowController {
        if let existing = windowController {
            return existing
        }
        let controller = ViewerWindowController()
        windowController = controller
        controller.showWindow(nil)
        return controller
    }
}
