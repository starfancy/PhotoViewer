import AppKit

/// 右侧信息面板（FR-6）。
/// 内容用 NSTextView 承载而不是一堆 label：字段数量不定、值可能很长，富文本方案滚动和换行都省事。
final class InfoPanelView: NSView {

    var onRevealInFinder: (() -> Void)?

    private let titleLabel = NSTextField(labelWithString: "信息")
    private let scrollView = NSScrollView()
    private let textView = NSTextView()
    private let revealButton = NSButton(title: "在 Finder 中显示", target: nil, action: nil)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = NSColor(calibratedWhite: 0.9, alpha: 1)

        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.contentView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.scrollerStyle = .overlay

        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 14, height: 10)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        scrollView.documentView = textView

        revealButton.bezelStyle = .inline
        revealButton.isBordered = false
        revealButton.font = .systemFont(ofSize: 12)
        revealButton.contentTintColor = NSColor.linkColor
        revealButton.target = self
        revealButton.action = #selector(revealTapped)
        revealButton.alignment = .left

        addSubview(titleLabel)
        addSubview(scrollView)
        addSubview(revealButton)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        revealButton.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 15),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 14),

            scrollView.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 8),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),

            revealButton.topAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: 8),
            revealButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            revealButton.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            revealButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            revealButton.heightAnchor.constraint(equalToConstant: 20)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setFillColor(NSColor(calibratedWhite: 0.145, alpha: 1).cgColor)
        ctx.fill(bounds)
        // 左侧 1pt 分隔线
        ctx.setFillColor(NSColor(calibratedWhite: 0.28, alpha: 1).cgColor)
        ctx.fill(NSRect(x: 0, y: 0, width: 1, height: bounds.height))
    }

    /// 手动撑开文本视图高度：文档视图不会自动按内容长高，滚动区容易只剩一小条
    private func layoutTextView() {
        guard let container = textView.textContainer, let layout = textView.layoutManager else { return }
        let width = max(scrollView.contentSize.width, 10)
        textView.frame = NSRect(x: 0, y: 0, width: width, height: max(textView.frame.height, 10))
        layout.ensureLayout(for: container)
        let used = layout.usedRect(for: container)
        let height = max(used.height + textView.textContainerInset.height * 2,
                         scrollView.contentSize.height)
        textView.frame = NSRect(x: 0, y: 0, width: width, height: height)
    }

    @objc private func revealTapped() {
        onRevealInFinder?()
    }

    func show(_ metadata: PhotoMetadata, fileName: String) {
        titleLabel.stringValue = "信息"
        revealButton.title = "在 Finder 中显示"

        let output = NSMutableAttributedString()

        let sectionAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor(calibratedWhite: 0.62, alpha: 1)
        ]
        let keyAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.5),
            .foregroundColor: NSColor(calibratedWhite: 0.55, alpha: 1)
        ]
        let valueAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor(calibratedWhite: 0.92, alpha: 1)
        ]

        for (index, section) in metadata.sections.enumerated() {
            if index > 0 {
                output.append(NSAttributedString(string: "\n", attributes: valueAttributes))
            }
            output.append(NSAttributedString(string: section.title + "\n", attributes: sectionAttributes))

            for field in section.fields {
                output.append(NSAttributedString(string: field.label + "\n", attributes: keyAttributes))
                output.append(NSAttributedString(string: field.value + "\n", attributes: valueAttributes))
            }
        }

        textView.textStorage?.setAttributedString(output)
        layoutTextView()
        textView.scrollToBeginningOfDocument(nil)
    }

    func showMessage(_ message: String) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor(calibratedWhite: 0.6, alpha: 1)
        ]
        textView.textStorage?.setAttributedString(NSAttributedString(string: message, attributes: attributes))
        layoutTextView()
    }
}
