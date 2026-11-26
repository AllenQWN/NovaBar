import AppKit

// MARK: - 取字结果面板

/// 截图取字后挂在工具条下方的结果面板。
/// 文字可编辑（识别错了能直接改），改完再复制。
final class OCRResultView: NSView {
    var onCopy: ((String) -> Void)?
    var onClose: (() -> Void)?

    private let titleLabel = NSTextField(labelWithString: "")
    private let scrollView = NSScrollView()
    private let textView = NSTextView()
    private let copyButton = OverlayTextButton(title: "复制", symbol: "doc.on.doc", prominent: true)
    private let closeButton = OverlayIconButton(symbol: "xmark", tooltip: "关闭")

    private let panelWidth: CGFloat = 340
    private let horizontalPadding: CGFloat = 10
    private let headerHeight: CGFloat = 24
    private var contentHeight: CGFloat = 60

    private let bodyFont = NSFont.systemFont(ofSize: 12)

    override var isFlipped: Bool { true }

    // MARK: 初始化

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 340, height: 120))
        wantsLayer = true
        layer?.backgroundColor = OverlayStyle.toolbarBG.cgColor
        layer?.cornerRadius = 10
        layer?.masksToBounds = false
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.34
        layer?.shadowRadius = 14
        layer?.shadowOffset = CGSize(width: 0, height: -8)
        setup()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setup() {
        titleLabel.font = .systemFont(ofSize: 11, weight: .medium)
        titleLabel.textColor = NSColor(white: 1, alpha: 0.55)
        titleLabel.drawsBackground = false
        titleLabel.isBezeled = false
        titleLabel.lineBreakMode = .byTruncatingTail
        addSubview(titleLabel)

        closeButton.onClick = { [weak self] in
            self?.onClose?()
        }
        addSubview(closeButton)

        copyButton.onClick = { [weak self] in
            guard let self else { return }
            self.onCopy?(self.textView.string)
        }
        addSubview(copyButton)

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.scrollerStyle = .overlay
        addSubview(scrollView)

        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = false
        textView.drawsBackground = false
        textView.textColor = NSColor(white: 1, alpha: 0.92)
        textView.insertionPointColor = .white
        textView.font = bodyFont
        textView.textContainerInset = NSSize(width: 0, height: 2)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.typingAttributes = [
            .font: bodyFont,
            .foregroundColor: NSColor(white: 1, alpha: 0.92),
        ]
        scrollView.documentView = textView

        update(text: "", lineCount: 0)
    }

    // MARK: 内容

    /// 填入识别结果并重算面板高度
    func update(text: String, lineCount: Int, note: String? = nil) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: bodyFont,
            .foregroundColor: NSColor(white: 1, alpha: 0.92),
        ]
        textView.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: attributes))

        let characterCount = text.count
        if let note {
            titleLabel.stringValue = note
        } else if characterCount == 0 {
            titleLabel.stringValue = "没有识别到文字"
        } else {
            titleLabel.stringValue = "识别文字 · \(characterCount) 字 · \(lineCount) 行"
        }

        let textWidth = panelWidth - horizontalPadding * 2
        let bounding = (text as NSString).boundingRect(
            with: NSSize(width: textWidth, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: bodyFont])
        contentHeight = min(max(ceil(bounding.height) + 8, 40), 220)

        let totalHeight = horizontalPadding * 2 + headerHeight + 6 + contentHeight
        setFrameSize(NSSize(width: panelWidth, height: totalHeight))
        needsLayout = true
    }

    /// 当前（可能被用户改过的）文字
    var currentText: String { textView.string }

    // MARK: 布局

    override func layout() {
        super.layout()

        let pad = horizontalPadding
        let closeSize: CGFloat = 22
        closeButton.frame = NSRect(x: bounds.width - pad - closeSize, y: pad,
                                   width: closeSize, height: closeSize)

        let copyWidth = copyButton.intrinsicContentSize.width
        copyButton.frame = NSRect(x: bounds.width - pad - closeSize - 4 - copyWidth, y: pad,
                                  width: copyWidth, height: 24)

        let titleWidth = bounds.width - pad * 2 - closeSize - 4 - copyWidth - 8
        titleLabel.frame = NSRect(x: pad, y: pad + 4, width: max(60, titleWidth), height: 16)

        scrollView.frame = NSRect(x: pad, y: pad + headerHeight + 6,
                                  width: bounds.width - pad * 2,
                                  height: bounds.height - pad * 2 - headerHeight - 6)

        textView.textContainer?.containerSize = NSSize(width: scrollView.contentSize.width,
                                                       height: CGFloat.greatestFiniteMagnitude)
    }
}
