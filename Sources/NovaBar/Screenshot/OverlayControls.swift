import AppKit

// MARK: - 样式常量

enum OverlayStyle {
    /// 主色（选中态填充）
    static let accent = NSColor(srgbRed: 0.04, green: 0.52, blue: 1.0, alpha: 1)
    /// 工具条底色
    static let toolbarBG = NSColor(srgbRed: 30.0 / 255, green: 30.0 / 255, blue: 32.0 / 255, alpha: 0.97)
    /// hover 底色
    static let hover = NSColor(white: 1, alpha: 0.10)
    /// 按下底色
    static let pressed = NSColor(white: 1, alpha: 0.16)
    /// 分组分隔线
    static let separator = NSColor(white: 1, alpha: 0.14)
    /// 文字按钮颜色
    static let text = NSColor(white: 1, alpha: 0.86)
    /// 图标默认不透明度
    static let iconIdleAlpha: CGFloat = 0.82
    /// 禁用不透明度
    static let disabledAlpha: CGFloat = 0.32
}

// MARK: - 图标着色

extension NSImage {
    /// 把整张图染成指定颜色，保留 alpha 轮廓
    func tinted(_ color: NSColor) -> NSImage {
        let image = NSImage(size: size, flipped: false) { rect in
            self.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        image.isTemplate = false
        return image
    }
}

// MARK: - 自绘控件基类

/// 工具条上所有按钮的基类。
///
/// 之所以不用 `NSButton`：系统会给它加边框、焦点环，按下时还会重绘图像，
/// 表现就是「按钮按下去图标变形、变成箭头的样子」。这里全部自绘，
/// 背景、图标、hover、按下反馈都由自己控制。
class OverlayControl: NSView {
    var onClick: (() -> Void)?

    private(set) var isHovering = false
    private(set) var isPressed = false

    override var isFlipped: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        isHovering = true
        needsDisplay = true
        NSCursor.arrow.set()
    }

    override func mouseExited(with event: NSEvent) {
        isHovering = false
        isPressed = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let wasPressed = isPressed
        isPressed = false
        needsDisplay = true
        let point = convert(event.locationInWindow, from: nil)
        if wasPressed, bounds.contains(point) {
            onClick?()
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }
}

// MARK: - 图标按钮

/// 30 × 28 的图标按钮，圆角 6。
final class OverlayIconButton: OverlayControl {
    private let icon: NSImage?

    var isActive = false {
        didSet { needsDisplay = true }
    }

    var isDimmed = false {
        didSet { needsDisplay = true }
    }

    init(symbol: String, tooltip: String? = nil) {
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        let base = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?
            .withSymbolConfiguration(config)
        self.icon = base?.tinted(.white)
        super.init(frame: NSRect(x: 0, y: 0, width: 30, height: 28))
        self.toolTip = tooltip
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: NSSize { NSSize(width: 30, height: 28) }

    override func draw(_ dirtyRect: NSRect) {
        let background: NSColor?
        if isActive {
            background = OverlayStyle.accent
        } else if isPressed {
            background = OverlayStyle.pressed
        } else if isHovering {
            background = OverlayStyle.hover
        } else {
            background = nil
        }

        if let background {
            background.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        }

        guard let icon else { return }
        let fraction: CGFloat
        if isDimmed {
            fraction = OverlayStyle.disabledAlpha
        } else if isActive || isHovering {
            fraction = 1
        } else {
            fraction = OverlayStyle.iconIdleAlpha
        }

        let size = icon.size
        let rect = NSRect(x: (bounds.width - size.width) / 2,
                          y: (bounds.height - size.height) / 2,
                          width: size.width,
                          height: size.height)
        icon.draw(in: rect, from: .zero, operation: .sourceOver, fraction: fraction)
    }
}

// MARK: - 文字按钮

/// 取消 / 保存 / 复制，高 24，圆角 6。
final class OverlayTextButton: OverlayControl {
    private let title: String
    private let icon: NSImage?
    private let prominent: Bool
    private let font = NSFont.systemFont(ofSize: 12, weight: .medium)

    init(title: String, symbol: String? = nil, prominent: Bool = false) {
        self.title = title
        self.prominent = prominent
        if let symbol {
            let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
            self.icon = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
                .withSymbolConfiguration(config)?.tinted(.white)
        } else {
            self.icon = nil
        }
        super.init(frame: .zero)
        self.toolTip = title
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var textWidth: CGFloat {
        ceil((title as NSString).size(withAttributes: [.font: font]).width)
    }

    private var horizontalPadding: CGFloat { prominent ? 12 : 10 }

    override var intrinsicContentSize: NSSize {
        let iconPart: CGFloat = icon == nil ? 0 : 18
        return NSSize(width: ceil(textWidth + iconPart + horizontalPadding * 2), height: 24)
    }

    override func draw(_ dirtyRect: NSRect) {
        let background: NSColor?
        if prominent {
            background = isHovering
                ? OverlayStyle.accent.blended(withFraction: 0.12, of: .black) ?? OverlayStyle.accent
                : OverlayStyle.accent
        } else if isPressed {
            background = OverlayStyle.pressed
        } else if isHovering {
            background = OverlayStyle.hover
        } else {
            background = nil
        }

        if let background {
            background.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        }

        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: prominent ? NSColor.white : OverlayStyle.text,
        ]
        let textSize = (title as NSString).size(withAttributes: attributes)
        let iconPart: CGFloat = icon == nil ? 0 : 18
        var x = (bounds.width - (textSize.width + iconPart)) / 2

        if let icon {
            let size = icon.size
            icon.draw(in: NSRect(x: x, y: (bounds.height - size.height) / 2,
                                 width: size.width, height: size.height),
                      from: .zero, operation: .sourceOver, fraction: 1)
            x += size.width + 5
        }

        (title as NSString).draw(at: NSPoint(x: x, y: (bounds.height - textSize.height) / 2),
                                 withAttributes: attributes)
    }
}

// MARK: - 颜色圆点

/// 18 × 18 的点击区，内部画 13pt 圆点；选中时外圈套一圈白环。
final class OverlayColorDot: OverlayControl {
    private let color: NSColor

    var isActive = false {
        didSet { needsDisplay = true }
    }

    init(color: NSColor) {
        self.color = color
        super.init(frame: NSRect(x: 0, y: 0, width: 18, height: 18))
        self.toolTip = "标注颜色"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: NSSize { NSSize(width: 18, height: 18) }

    override func draw(_ dirtyRect: NSRect) {
        let center = NSPoint(x: bounds.midX, y: bounds.midY)

        if isActive {
            NSColor.white.setFill()
            circle(center: center, radius: 8.5).fill()
        } else if isHovering {
            NSColor(white: 1, alpha: 0.30).setStroke()
            let ring = circle(center: center, radius: 8)
            ring.lineWidth = 1
            ring.stroke()
        }

        color.setFill()
        circle(center: center, radius: 6.5).fill()

        // 浅色圆点在深色工具条上也要有边界
        NSColor(white: 0, alpha: 0.22).setStroke()
        let outline = circle(center: center, radius: 6.5)
        outline.lineWidth = 0.5
        outline.stroke()
    }

    private func circle(center: NSPoint, radius: CGFloat) -> NSBezierPath {
        NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius,
                                    width: radius * 2, height: radius * 2))
    }
}

// MARK: - 粗细按钮

/// 24 × 22，用不同直径的圆点表示细 / 中 / 粗。
final class OverlayWidthButton: OverlayControl {
    private let dotDiameter: CGFloat

    var isActive = false {
        didSet { needsDisplay = true }
    }

    init(dotDiameter: CGFloat) {
        self.dotDiameter = dotDiameter
        super.init(frame: NSRect(x: 0, y: 0, width: 24, height: 22))
        self.toolTip = "粗细"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: NSSize { NSSize(width: 24, height: 22) }

    override func draw(_ dirtyRect: NSRect) {
        let background: NSColor?
        if isActive {
            background = OverlayStyle.pressed
        } else if isHovering {
            background = OverlayStyle.hover
        } else {
            background = nil
        }

        if let background {
            background.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
        }

        NSColor(white: 1, alpha: isActive ? 1 : 0.72).setFill()
        NSBezierPath(ovalIn: NSRect(x: (bounds.width - dotDiameter) / 2,
                                    y: (bounds.height - dotDiameter) / 2,
                                    width: dotDiameter, height: dotDiameter)).fill()
    }
}

// MARK: - 分组分隔线

/// 宽 9（中间 1pt 线 + 两侧各 4pt 留白），高 17。
final class OverlaySeparator: NSView {
    override var intrinsicContentSize: NSSize { NSSize(width: 9, height: 17) }

    override func draw(_ dirtyRect: NSRect) {
        OverlayStyle.separator.setFill()
        NSRect(x: bounds.midX - 0.5, y: 0, width: 1, height: bounds.height).fill()
    }
}
