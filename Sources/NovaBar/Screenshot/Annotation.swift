import AppKit

// MARK: - 标注工具

enum AnnotationTool: String, CaseIterable {
    case select, rect, arrow, brush, text, mosaic

    /// 只出现在工具条上的标注工具（select 单独处理）
    static let drawingTools: [AnnotationTool] = [.rect, .arrow, .brush, .text, .mosaic]

    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .rect: return "rectangle"
        case .arrow: return "arrow.up.right"
        case .brush: return "scribble"
        case .text: return "textformat"
        case .mosaic: return "square.grid.3x3"
        }
    }

    var title: String {
        switch self {
        case .select: return "调整选区"
        case .rect: return "矩形"
        case .arrow: return "箭头"
        case .brush: return "画笔"
        case .text: return "文字"
        case .mosaic: return "马赛克"
        }
    }
}

// MARK: - 调色板

enum AnnotationPalette {
    static let colors: [NSColor] = [
        NSColor(srgbRed: 1.00, green: 0.23, blue: 0.19, alpha: 1),  // 红
        NSColor(srgbRed: 1.00, green: 0.58, blue: 0.00, alpha: 1),  // 橙
        NSColor(srgbRed: 1.00, green: 0.80, blue: 0.00, alpha: 1),  // 黄
        NSColor(srgbRed: 0.20, green: 0.78, blue: 0.35, alpha: 1),  // 绿
        NSColor(srgbRed: 0.04, green: 0.52, blue: 1.00, alpha: 1),  // 蓝
        NSColor(srgbRed: 0.69, green: 0.32, blue: 0.87, alpha: 1),  // 紫
        NSColor(white: 0.10, alpha: 1),                             // 黑
        NSColor(white: 1.00, alpha: 1),                             // 白
    ]
}

// MARK: - 一条标注

/// 坐标一律用「选区覆盖层的视图坐标」（左上角原点），
/// 屏幕显示与最终导出共用同一套坐标，避免换算出错。
struct Annotation {
    var tool: AnnotationTool
    var color: NSColor
    var lineWidth: CGFloat = 3
    var start: CGPoint = .zero
    var end: CGPoint = .zero
    var points: [CGPoint] = []
    var text: String = ""
    var fontSize: CGFloat = 18

    var rect: CGRect {
        CGRect(x: min(start.x, end.x),
               y: min(start.y, end.y),
               width: abs(end.x - start.x),
               height: abs(end.y - start.y))
    }

    /// 是否只是个点（没拖动），这种不生成图形标注
    var isDegenerate: Bool {
        switch tool {
        case .brush: return points.count < 2
        case .text: return text.isEmpty
        default: return rect.width < 2 && rect.height < 2
        }
    }

    // MARK: 绘制

    /// - Parameters:
    ///   - background: 整屏截图（像素），马赛克取样用
    ///   - scale: 像素 / 点（Retina 为 2）
    func draw(background: CGImage?, scale: CGFloat) {
        switch tool {
        case .select:
            break
        case .rect:
            let path = NSBezierPath(rect: rect)
            path.lineWidth = lineWidth
            color.setStroke()
            path.stroke()
        case .arrow:
            drawArrow()
        case .brush:
            drawBrush()
        case .text:
            drawText()
        case .mosaic:
            drawMosaic(background: background, scale: scale)
        }
    }

    private func drawArrow() {
        let headLength = max(12, lineWidth * 4.5)
        let angle = atan2(end.y - start.y, end.x - start.x)
        let spread: CGFloat = .pi / 7

        let path = NSBezierPath()
        path.move(to: start)
        path.line(to: end)
        // 箭头两翼
        let wing1 = CGPoint(x: end.x - headLength * cos(angle - spread),
                            y: end.y - headLength * sin(angle - spread))
        let wing2 = CGPoint(x: end.x - headLength * cos(angle + spread),
                            y: end.y - headLength * sin(angle + spread))
        path.move(to: wing1)
        path.line(to: end)
        path.line(to: wing2)

        path.lineWidth = lineWidth
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        color.setStroke()
        path.stroke()
    }

    private func drawBrush() {
        guard points.count > 1 else { return }
        let path = NSBezierPath()
        path.move(to: points[0])
        for point in points.dropFirst() {
            path.line(to: point)
        }
        path.lineWidth = lineWidth
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        color.setStroke()
        path.stroke()
    }

    private func drawText() {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: color,
        ]
        // 描一圈浅色底，深色背景上也可读
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(white: 0, alpha: 0.35)
        shadow.shadowBlurRadius = 2
        shadow.shadowOffset = .zero
        var withShadow = attributes
        withShadow[.shadow] = shadow
        NSString(string: text).draw(at: start, withAttributes: withShadow)
    }

    /// 马赛克：把背景对应区域缩小再最近邻放大，形成像素块
    private func drawMosaic(background: CGImage?, scale: CGFloat) {
        guard let background else {
            // 没有背景就退化成半透明色块，至少能遮挡
            NSColor(white: 0.5, alpha: 0.9).setFill()
            rect.fill()
            return
        }
        let pixelRect = CGRect(x: rect.minX * scale,
                               y: rect.minY * scale,
                               width: rect.width * scale,
                               height: rect.height * scale).integral
        guard pixelRect.width >= 1, pixelRect.height >= 1,
              let piece = background.cropping(to: pixelRect) else { return }

        let block: CGFloat = 8
        let smallW = max(1, Int(pixelRect.width / block))
        let smallH = max(1, Int(pixelRect.height / block))

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

        guard let smallCtx = CGContext(data: nil, width: smallW, height: smallH,
                                       bitsPerComponent: 8, bytesPerRow: 0,
                                       space: colorSpace, bitmapInfo: bitmapInfo) else { return }
        smallCtx.interpolationQuality = .none
        smallCtx.draw(piece, in: CGRect(x: 0, y: 0, width: smallW, height: smallH))
        guard let smallImage = smallCtx.makeImage() else { return }

        guard let bigCtx = CGContext(data: nil, width: Int(pixelRect.width), height: Int(pixelRect.height),
                                     bitsPerComponent: 8, bytesPerRow: 0,
                                     space: colorSpace, bitmapInfo: bitmapInfo) else { return }
        bigCtx.interpolationQuality = .none
        bigCtx.draw(smallImage, in: CGRect(x: 0, y: 0, width: pixelRect.width, height: pixelRect.height))
        guard let mosaic = bigCtx.makeImage() else { return }

        let image = NSImage(cgImage: mosaic, size: rect.size)
        image.draw(in: rect)
    }
}
