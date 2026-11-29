import AppKit

/// 顶部工具栏：翻页按钮、文件名、位置序号、缩放比例，以及缩略条/信息面板开关。
final class ViewerToolbar: NSView {

    var onPrevious: (() -> Void)?
    var onNext: (() -> Void)?
    var onToggleStrip: (() -> Void)?
    var onToggleInfo: (() -> Void)?

    private let previousButton = NSButton()
    private let nextButton = NSButton()
    private let stripButton = NSButton()
    private let infoButton = NSButton()
    private let titleLabel = NSTextField(labelWithString: "")
    private let counterLabel = NSTextField(labelWithString: "")
    private let zoomLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        configure(previousButton, symbol: "chevron.left", tooltip: "上一张（←）", action: #selector(previousTapped))
        configure(nextButton, symbol: "chevron.right", tooltip: "下一张（→）", action: #selector(nextTapped))
        configure(stripButton, symbol: "square.grid.2x2", tooltip: "缩略条（空格）", action: #selector(stripTapped))
        configure(infoButton, symbol: "info.circle", tooltip: "信息面板（⌘I）", action: #selector(infoTapped))
        setActive(false, on: stripButton)
        setActive(false, on: infoButton)

        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        titleLabel.textColor = NSColor(calibratedWhite: 0.92, alpha: 1)
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.alignment = .left

        counterLabel.font = .systemFont(ofSize: 12)
        counterLabel.textColor = NSColor(calibratedWhite: 0.66, alpha: 1)
        counterLabel.alignment = .right

        zoomLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        zoomLabel.textColor = NSColor(calibratedWhite: 0.66, alpha: 1)
        zoomLabel.alignment = .right

        addSubview(previousButton)
        addSubview(nextButton)
        addSubview(stripButton)
        addSubview(infoButton)
        addSubview(titleLabel)
        addSubview(counterLabel)
        addSubview(zoomLabel)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setFillColor(AppConfig.barBackground)
        ctx.fill(bounds)
    }

    private func configure(_ button: NSButton, symbol: String, tooltip: String, action: Selector) {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
        button.image = image
        button.imagePosition = .imageOnly
        button.isBordered = false
        button.bezelStyle = .inline
        button.target = self
        button.action = action
        button.toolTip = tooltip
    }

    private func setActive(_ active: Bool, on button: NSButton) {
        button.contentTintColor = active
            ? NSColor(calibratedWhite: 0.95, alpha: 1)
            : NSColor(calibratedWhite: 0.58, alpha: 1)
    }

    @objc private func previousTapped() { onPrevious?() }
    @objc private func nextTapped() { onNext?() }
    @objc private func stripTapped() { onToggleStrip?() }
    @objc private func infoTapped() { onToggleInfo?() }

    func update(
        fileName: String,
        index: Int,
        total: Int,
        zoomPercent: CGFloat,
        canPrevious: Bool,
        canNext: Bool
    ) {
        titleLabel.stringValue = fileName
        counterLabel.stringValue = total > 0 ? "\(index + 1) / \(total)" : ""
        zoomLabel.stringValue = "\(Int(zoomPercent.rounded()))%"
        previousButton.isEnabled = canPrevious
        nextButton.isEnabled = canNext
        previousButton.alphaValue = canPrevious ? 1 : 0.35
        nextButton.alphaValue = canNext ? 1 : 0.35
        layout()
    }

    func updateZoom(_ percent: CGFloat) {
        zoomLabel.stringValue = "\(Int(percent.rounded()))%"
        layout()
    }

    func setStripActive(_ active: Bool) {
        setActive(active, on: stripButton)
    }

    func setInfoActive(_ active: Bool) {
        setActive(active, on: infoButton)
    }

    override func layout() {
        super.layout()

        let height = bounds.height
        let buttonSize: CGFloat = 26

        previousButton.frame = NSRect(x: 10, y: (height - buttonSize) / 2, width: buttonSize, height: buttonSize)
        nextButton.frame = NSRect(x: 40, y: (height - buttonSize) / 2, width: buttonSize, height: buttonSize)

        zoomLabel.sizeToFit()
        let zoomWidth = ceil(zoomLabel.frame.width)
        zoomLabel.frame = NSRect(
            x: bounds.width - zoomWidth - 14,
            y: (height - zoomLabel.frame.height) / 2,
            width: zoomWidth,
            height: zoomLabel.frame.height
        )

        infoButton.frame = NSRect(
            x: zoomLabel.frame.minX - 10 - buttonSize,
            y: (height - buttonSize) / 2,
            width: buttonSize,
            height: buttonSize
        )
        stripButton.frame = NSRect(
            x: infoButton.frame.minX - 4 - buttonSize,
            y: (height - buttonSize) / 2,
            width: buttonSize,
            height: buttonSize
        )

        counterLabel.sizeToFit()
        let counterWidth = ceil(counterLabel.frame.width)
        counterLabel.frame = NSRect(
            x: stripButton.frame.minX - counterWidth - 14,
            y: (height - counterLabel.frame.height) / 2,
            width: counterWidth,
            height: counterLabel.frame.height
        )

        let titleX: CGFloat = 74
        let titleMaxX = counterLabel.frame.minX - 12
        titleLabel.frame = NSRect(
            x: titleX,
            y: (height - 18) / 2,
            width: max(0, titleMaxX - titleX),
            height: 18
        )
    }
}
