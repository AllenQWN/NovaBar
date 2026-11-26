import AppKit

// MARK: - 选区覆盖层

final class ScreenshotSelectionView: NSView {
    var onCancel: (() -> Void)?
    var onCopy: (() -> Void)?
    var onSave: (() -> Void)?

    private let sourceImage: CGImage
    private let backgroundImage: NSImage
    private let imageScale: CGFloat

    private(set) var selection: CGRect = .zero
    private var hasSelection = false

    // 标注状态
    private var currentTool: AnnotationTool = .select
    private var currentColor: NSColor = AnnotationPalette.colors[0]
    private(set) var annotations: [Annotation] = []
    private var draft: Annotation?
    private var textField: NSTextField?
    private var textOrigin: CGPoint = .zero

    /// 粗细三档，索引同时作用于线宽和字号
    private let widthOptions: [CGFloat] = [2, 3, 5]
    private let fontOptions: [CGFloat] = [14, 18, 24]
    private var widthIndex = 1

    private var currentLineWidth: CGFloat { widthOptions[widthIndex] }
    private var currentFontSize: CGFloat { fontOptions[widthIndex] }

    private enum DragMode {
        case none, create, move, annotate
        case resize(Handle)
    }

    private enum Handle {
        case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left
    }

    private var dragMode = DragMode.none
    private var dragOrigin: NSPoint = .zero
    private var initialSelection: CGRect = .zero

    // 悬浮控件
    private let toolbar = NSView()
    private let column = NSStackView()
    private let mainRow = NSStackView()
    private let propsRow = NSStackView()
    private var selectButton: OverlayIconButton!
    private var toolButtons: [OverlayIconButton] = []
    private var undoButton: OverlayIconButton!
    private var colorDots: [OverlayColorDot] = []
    private var widthButtons: [OverlayWidthButton] = []
    private let sizeLabel = NSTextField(labelWithString: "")

    // 取字
    private var ocrButton: OverlayIconButton!
    private let ocrSpinner = NSProgressIndicator()
    private var ocrPanel: OCRResultView?
    private var isRecognizing = false

    // MARK: 初始化

    init(frame: NSRect, image: CGImage) {
        self.sourceImage = image
        self.backgroundImage = NSImage(cgImage: image, size: frame.size)
        self.imageScale = CGFloat(image.width) / frame.width
        super.init(frame: frame)
        setupSubviews()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    var hasValidSelection: Bool {
        hasSelection && selection.width >= 4 && selection.height >= 4
    }

    var selectionInPixels: CGRect {
        CGRect(x: selection.minX * imageScale,
               y: selection.minY * imageScale,
               width: selection.width * imageScale,
               height: selection.height * imageScale)
    }

    // MARK: 子视图搭建

    private func setupSubviews() {
        setupSizeLabel()
        setupToolbar()
        updateToolState(animated: false)
    }

    private func setupSizeLabel() {
        sizeLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        sizeLabel.textColor = .white
        sizeLabel.drawsBackground = false
        sizeLabel.isBezeled = false
        sizeLabel.alignment = .center
        sizeLabel.wantsLayer = true
        sizeLabel.layer?.backgroundColor = NSColor(srgbRed: 20.0 / 255, green: 20.0 / 255, blue: 22.0 / 255,
                                                   alpha: 0.92).cgColor
        sizeLabel.layer?.cornerRadius = 5
        sizeLabel.layer?.masksToBounds = true
        sizeLabel.isHidden = true
        addSubview(sizeLabel)
    }

    private func setupToolbar() {
        toolbar.wantsLayer = true
        toolbar.layer?.backgroundColor = OverlayStyle.toolbarBG.cgColor
        toolbar.layer?.cornerRadius = 10
        toolbar.layer?.masksToBounds = false
        toolbar.layer?.shadowColor = NSColor.black.cgColor
        toolbar.layer?.shadowOpacity = 0.34
        toolbar.layer?.shadowRadius = 14
        toolbar.layer?.shadowOffset = CGSize(width: 0, height: -8)
        toolbar.isHidden = true
        addSubview(toolbar)

        buildMainRow()
        buildPropsRow()

        column.orientation = .vertical
        column.alignment = .centerX
        column.spacing = 6
        column.detachesHiddenViews = true
        column.edgeInsets = NSEdgeInsets(top: 4, left: 4, bottom: 4, right: 4)
        column.addArrangedSubview(mainRow)
        column.addArrangedSubview(propsRow)

        toolbar.addSubview(column)
        column.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: toolbar.topAnchor),
            column.leadingAnchor.constraint(equalTo: toolbar.leadingAnchor),
            column.trailingAnchor.constraint(equalTo: toolbar.trailingAnchor),
            column.bottomAnchor.constraint(equalTo: toolbar.bottomAnchor),
        ])
    }

    /// 主条：[选择] │ [矩形][箭头][画笔][文字][马赛克] │ [撤销] │ [取消][保存][复制]
    private func buildMainRow() {
        mainRow.orientation = .horizontal
        mainRow.spacing = 1
        mainRow.alignment = .centerY

        selectButton = OverlayIconButton(symbol: AnnotationTool.select.symbol,
                                         tooltip: AnnotationTool.select.title)
        selectButton.onClick = { [weak self] in
            self?.selectTapped()
        }
        mainRow.addArrangedSubview(selectButton)

        mainRow.addArrangedSubview(OverlaySeparator())

        for tool in AnnotationTool.drawingTools {
            let button = OverlayIconButton(symbol: tool.symbol, tooltip: tool.title)
            button.onClick = { [weak self] in
                self?.toolTapped(tool)
            }
            mainRow.addArrangedSubview(button)
            toolButtons.append(button)
        }

        mainRow.addArrangedSubview(OverlaySeparator())

        undoButton = OverlayIconButton(symbol: "arrow.uturn.backward", tooltip: "撤销")
        undoButton.onClick = { [weak self] in
            self?.undoTapped()
        }
        mainRow.addArrangedSubview(undoButton)

        ocrButton = OverlayIconButton(symbol: "text.viewfinder", tooltip: "识别选区里的文字")
        ocrButton.onClick = { [weak self] in
            self?.recognizeTapped()
        }
        mainRow.addArrangedSubview(ocrButton)
        setupOCRSpinner()

        mainRow.addArrangedSubview(OverlaySeparator())

        let cancelButton = OverlayTextButton(title: "取消", symbol: nil, prominent: false)
        cancelButton.onClick = { [weak self] in
            self?.onCancel?()
        }
        mainRow.addArrangedSubview(cancelButton)

        let saveButton = OverlayTextButton(title: "保存", symbol: "square.and.arrow.down", prominent: false)
        saveButton.onClick = { [weak self] in
            self?.onSave?()
        }
        mainRow.addArrangedSubview(saveButton)

        let copyButton = OverlayTextButton(title: "复制", symbol: "doc.on.doc", prominent: true)
        copyButton.onClick = { [weak self] in
            self?.onCopy?()
        }
        mainRow.addArrangedSubview(copyButton)
    }

    /// 属性条：8 个颜色 + 分隔 + 粗细三档（选中标注工具时才出现）
    private func buildPropsRow() {
        propsRow.orientation = .horizontal
        propsRow.spacing = 5
        propsRow.alignment = .centerY

        for (index, color) in AnnotationPalette.colors.enumerated() {
            let dot = OverlayColorDot(color: color)
            dot.isActive = (index == 0)
            dot.onClick = { [weak self] in
                self?.colorTapped(index)
            }
            propsRow.addArrangedSubview(dot)
            colorDots.append(dot)
        }

        propsRow.addArrangedSubview(OverlaySeparator())

        for (index, diameter) in [CGFloat(3), 6, 9].enumerated() {
            let button = OverlayWidthButton(dotDiameter: diameter)
            button.isActive = (index == widthIndex)
            button.onClick = { [weak self] in
                self?.widthTapped(index)
            }
            propsRow.addArrangedSubview(button)
            widthButtons.append(button)
        }
    }

    // MARK: 工具与颜色

    private func selectTapped() {
        currentTool = .select
        updateToolState(animated: true)
        window?.makeFirstResponder(self)
    }

    private func toolTapped(_ tool: AnnotationTool) {
        // 再点一次当前工具回到选区调整模式
        currentTool = (currentTool == tool) ? .select : tool
        updateToolState(animated: true)
        window?.makeFirstResponder(self)
    }

    private func colorTapped(_ index: Int) {
        guard AnnotationPalette.colors.indices.contains(index) else { return }
        currentColor = AnnotationPalette.colors[index]
        for (i, dot) in colorDots.enumerated() {
            dot.isActive = (i == index)
        }
    }

    private func widthTapped(_ index: Int) {
        guard widthOptions.indices.contains(index) else { return }
        widthIndex = index
        for (i, button) in widthButtons.enumerated() {
            button.isActive = (i == index)
        }
    }

    @objc private func undoTapped() {
        guard !annotations.isEmpty else { return }
        annotations.removeLast()
        updateUndoState()
        needsDisplay = true
    }

    /// 同步工具选中态 + 属性条显隐
    private func updateToolState(animated: Bool) {
        selectButton?.isActive = (currentTool == .select)
        for (index, button) in toolButtons.enumerated() {
            guard AnnotationTool.drawingTools.indices.contains(index) else { continue }
            button.isActive = (AnnotationTool.drawingTools[index] == currentTool)
        }

        let shouldShowProps = (currentTool != .select)
        if shouldShowProps {
            if propsRow.isHidden {
                propsRow.alphaValue = 0
                propsRow.isHidden = false
                if animated {
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = 0.16
                        context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                        propsRow.animator().alphaValue = 1
                    }
                } else {
                    propsRow.alphaValue = 1
                }
            }
        } else {
            propsRow.isHidden = true
            propsRow.alphaValue = 1
        }

        updateUndoState()
        updateOverlays()
        needsDisplay = true
    }

    private func updateUndoState() {
        undoButton?.isDimmed = annotations.isEmpty
    }

    // MARK: 取字

    /// 把 CGImage 送进后台线程用，Swift 6 并发检查下的包装
    private struct ImageBox: @unchecked Sendable {
        let image: CGImage
        let scale: CGFloat
    }

    private func setupOCRSpinner() {
        ocrSpinner.style = .spinning
        ocrSpinner.controlSize = .small
        ocrSpinner.isDisplayedWhenStopped = false
        ocrSpinner.translatesAutoresizingMaskIntoConstraints = false
        ocrButton.addSubview(ocrSpinner)
        NSLayoutConstraint.activate([
            ocrSpinner.centerXAnchor.constraint(equalTo: ocrButton.centerXAnchor),
            ocrSpinner.centerYAnchor.constraint(equalTo: ocrButton.centerYAnchor),
        ])
    }

    private func recognizeTapped() {
        guard !isRecognizing, hasValidSelection else { return }
        // 用带标注的合成图：打了马赛克的地方就识别不出来
        guard let image = renderResult() else { return }

        isRecognizing = true
        ocrButton.isDimmed = true
        ocrSpinner.startAnimation(nil)
        dismissOCRPanel()

        let box = ImageBox(image: image, scale: imageScale)
        Task { @MainActor in
            let outcome = await Self.recognizeOffMain(box)
            self.finishRecognize(lines: outcome.lines, errorMessage: outcome.error)
        }
    }

    private nonisolated static func recognizeOffMain(
        _ box: ImageBox
    ) async -> (lines: [RecognizedLine], error: String?) {
        await Task.detached(priority: .userInitiated) {
            do {
                let lines = try TextRecognizer.recognize(in: box.image, scale: box.scale)
                return (lines, nil)
            } catch {
                return ([], error.localizedDescription)
            }
        }.value
    }

    private func finishRecognize(lines: [RecognizedLine], errorMessage: String?) {
        isRecognizing = false
        ocrButton.isDimmed = false
        ocrSpinner.stopAnimation(nil)

        if let errorMessage {
            showOCRPanel(text: "", lineCount: 0, note: errorMessage)
        } else {
            showOCRPanel(text: TextRecognizer.joinedText(lines), lineCount: lines.count, note: nil)
        }
    }

    private func showOCRPanel(text: String, lineCount: Int, note: String?) {
        dismissOCRPanel()

        let panel = OCRResultView()
        panel.update(text: text, lineCount: lineCount, note: note)
        panel.onCopy = { [weak self] value in
            guard let self else { return }
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(value, forType: .string)
            self.dismissOCRPanel()
        }
        panel.onClose = { [weak self] in
            self?.dismissOCRPanel()
        }
        addSubview(panel)
        ocrPanel = panel
        updateOverlays()
    }

    private func dismissOCRPanel() {
        ocrPanel?.removeFromSuperview()
        ocrPanel = nil
    }

    // MARK: 绘制

    override func draw(_ dirtyRect: NSRect) {
        backgroundImage.draw(in: bounds)

        let mask = NSBezierPath()
        mask.appendRect(bounds)
        if hasValidSelection { mask.appendRect(selection) }
        mask.windingRule = .evenOdd
        NSColor(white: 0, alpha: 0.45).set()
        mask.fill()

        // 标注裁剪在选区内
        if hasValidSelection {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: selection).setClip()
            for annotation in annotations {
                annotation.draw(background: sourceImage, scale: imageScale)
            }
            draft?.draw(background: sourceImage, scale: imageScale)
            NSGraphicsContext.restoreGraphicsState()
        }

        guard hasValidSelection else { return }

        NSColor.white.withAlphaComponent(0.9).setStroke()
        let border = NSBezierPath(rect: selection.insetBy(dx: -0.5, dy: -0.5))
        border.lineWidth = 1
        border.stroke()

        if currentTool == .select {
            for (_, point) in handlePoints() {
                let rect = handleRect(at: point).insetBy(dx: 1.5, dy: 1.5)
                NSColor.white.setFill()
                NSBezierPath(rect: rect).fill()
                NSColor(white: 0, alpha: 0.3).setStroke()
                NSBezierPath(rect: rect).stroke()
            }
        }
    }

    // MARK: 手柄

    private func handlePoints() -> [(Handle, NSPoint)] {
        let r = selection
        return [
            (.topLeft, NSPoint(x: r.minX, y: r.minY)),
            (.top, NSPoint(x: r.midX, y: r.minY)),
            (.topRight, NSPoint(x: r.maxX, y: r.minY)),
            (.right, NSPoint(x: r.maxX, y: r.midY)),
            (.bottomRight, NSPoint(x: r.maxX, y: r.maxY)),
            (.bottom, NSPoint(x: r.midX, y: r.maxY)),
            (.bottomLeft, NSPoint(x: r.minX, y: r.maxY)),
            (.left, NSPoint(x: r.minX, y: r.midY)),
        ]
    }

    private func handleRect(at point: NSPoint) -> CGRect {
        CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)
    }

    private func handle(at point: NSPoint) -> Handle? {
        for (handle, center) in handlePoints() {
            if handleRect(at: center).insetBy(dx: -2, dy: -2).contains(point) {
                return handle
            }
        }
        return nil
    }

    // MARK: 鼠标

    override func mouseDown(with event: NSEvent) {
        commitTextIfNeeded()
        let point = convert(event.locationInWindow, from: nil)

        // 点在取字结果面板上时交给面板自己处理
        if let panel = ocrPanel, panel.frame.contains(point) { return }

        dragOrigin = point
        initialSelection = selection

        // 标注模式：只在选区内绘制
        if currentTool != .select, hasValidSelection {
            guard selection.contains(point) else { return }
            if currentTool == .text {
                beginTextInput(at: point)
                dragMode = .none
            } else if currentTool == .brush {
                draft = Annotation(tool: .brush, color: currentColor,
                                   lineWidth: currentLineWidth, points: [point])
                dragMode = .annotate
            } else {
                draft = Annotation(tool: currentTool, color: currentColor,
                                   lineWidth: currentLineWidth, start: point, end: point)
                dragMode = .annotate
            }
            needsDisplay = true
            return
        }

        if hasSelection, let handle = handle(at: point) {
            dragMode = .resize(handle)
        } else if hasSelection, selection.contains(point) {
            dragMode = .move
        } else {
            dragMode = .create
            selection = CGRect(origin: point, size: .zero)
            hasSelection = true
        }
        updateOverlays()
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        switch dragMode {
        case .create:
            selection = normalizedRect(from: dragOrigin, to: point)
        case .move:
            let dx = point.x - dragOrigin.x
            let dy = point.y - dragOrigin.y
            var rect = initialSelection.offsetBy(dx: dx, dy: dy)
            rect.origin.x = min(max(0, rect.origin.x), bounds.width - rect.width)
            rect.origin.y = min(max(0, rect.origin.y), bounds.height - rect.height)
            selection = rect
        case .resize(let handle):
            selection = resizedSelection(handle, to: point)
        case .annotate:
            if var annotation = draft {
                if annotation.tool == .brush {
                    annotation.points.append(point)
                } else {
                    annotation.end = point
                }
                draft = annotation
            }
        case .none:
            return
        }
        updateOverlays()
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if case .create = dragMode, selection.width < 4 || selection.height < 4 {
            hasSelection = false
            selection = .zero
        }
        if case .annotate = dragMode {
            if let annotation = draft, !annotation.isDegenerate {
                annotations.append(annotation)
            }
            draft = nil
            updateUndoState()
        }
        dragMode = .none
        updateOverlays()
        needsDisplay = true
    }

    private func normalizedRect(from a: NSPoint, to b: NSPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y),
               width: abs(b.x - a.x), height: abs(b.y - a.y))
    }

    private func resizedSelection(_ handle: Handle, to point: NSPoint) -> CGRect {
        var minX = initialSelection.minX, maxX = initialSelection.maxX
        var minY = initialSelection.minY, maxY = initialSelection.maxY
        let p = NSPoint(x: min(max(0, point.x), bounds.width),
                        y: min(max(0, point.y), bounds.height))

        switch handle {
        case .topLeft: minX = p.x; minY = p.y
        case .top: minY = p.y
        case .topRight: maxX = p.x; minY = p.y
        case .right: maxX = p.x
        case .bottomRight: maxX = p.x; maxY = p.y
        case .bottom: maxY = p.y
        case .bottomLeft: minX = p.x; maxY = p.y
        case .left: minX = p.x
        }

        return CGRect(x: min(minX, maxX), y: min(minY, maxY),
                      width: abs(maxX - minX), height: abs(maxY - minY))
    }

    // MARK: 文字标注

    private func beginTextInput(at point: CGPoint) {
        let field = NSTextField(frame: NSRect(x: point.x, y: point.y - 13, width: 200, height: 26))
        field.font = .systemFont(ofSize: currentFontSize, weight: .semibold)
        field.textColor = currentColor
        field.drawsBackground = true
        field.backgroundColor = NSColor(white: 1, alpha: 0.85)
        field.isBezeled = false
        field.focusRingType = .none
        field.target = self
        field.action = #selector(textCommitted(_:))
        addSubview(field)
        window?.makeFirstResponder(field)
        textField = field
        textOrigin = point
    }

    @objc private func textCommitted(_ sender: NSTextField) {
        commitTextIfNeeded()
    }

    private func commitTextIfNeeded() {
        guard let field = textField else { return }
        let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty {
            annotations.append(Annotation(tool: .text, color: currentColor,
                                          start: textOrigin, text: value,
                                          fontSize: currentFontSize))
        }
        field.removeFromSuperview()
        textField = nil
        window?.makeFirstResponder(self)
        updateUndoState()
        needsDisplay = true
    }

    // MARK: 悬浮控件布局

    private func updateOverlays() {
        guard hasValidSelection else {
            toolbar.isHidden = true
            sizeLabel.isHidden = true
            return
        }

        // 尺寸标签
        sizeLabel.stringValue = "\(Int(selection.width * imageScale)) × \(Int(selection.height * imageScale))"
        let labelWidth = ceil(sizeLabel.intrinsicContentSize.width) + 16
        let labelHeight: CGFloat = 20
        var labelY = selection.minY - labelHeight - 6
        if labelY < 4 { labelY = selection.minY + 6 }
        sizeLabel.frame = CGRect(x: selection.minX, y: labelY, width: labelWidth, height: labelHeight)
        sizeLabel.isHidden = false

        // 工具条：默认贴选区下方居中，空间不足时收进选区底部
        column.layoutSubtreeIfNeeded()
        let size = column.fittingSize
        var y = selection.maxY + 8
        if y + size.height > bounds.height - 4 {
            y = selection.maxY - size.height - 8
        }
        if y < 4 { y = 4 }
        var x = selection.midX - size.width / 2
        x = max(4, min(bounds.width - size.width - 4, x))
        toolbar.frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
        toolbar.isHidden = false

        // 取字结果面板：挂在工具条下方，放不下就翻到上方，再不行贴底部
        if let panel = ocrPanel {
            let panelSize = panel.frame.size
            var panelY = toolbar.frame.maxY + 6
            if panelY + panelSize.height > bounds.height - 4 {
                panelY = toolbar.frame.minY - panelSize.height - 6
            }
            if panelY < 4 {
                panelY = max(4, bounds.height - panelSize.height - 4)
            }
            var panelX = selection.midX - panelSize.width / 2
            panelX = max(4, min(bounds.width - panelSize.width - 4, panelX))
            panel.frame.origin = CGPoint(x: panelX, y: panelY)
        }

        updateUndoState()
    }

    // MARK: 光标

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseMoved, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)

        // 工具条上统一箭头，避免光标在十字和箭头之间乱跳
        if !toolbar.isHidden, toolbar.frame.contains(point) {
            NSCursor.arrow.set()
            return
        }

        if let panel = ocrPanel, panel.frame.contains(point) {
            NSCursor.arrow.set()
            return
        }

        if currentTool != .select {
            NSCursor.crosshair.set()
        } else if hasSelection, let handle = handle(at: point) {
            switch handle {
            case .left, .right: NSCursor.resizeLeftRight.set()
            case .top, .bottom: NSCursor.resizeUpDown.set()
            default: NSCursor.crosshair.set()
            }
        } else if hasSelection, selection.contains(point) {
            NSCursor.openHand.set()
        } else {
            NSCursor.crosshair.set()
        }
    }

    // MARK: 键盘

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: // Esc
            if textField != nil {
                textField?.removeFromSuperview()
                textField = nil
                window?.makeFirstResponder(self)
            } else if ocrPanel != nil {
                dismissOCRPanel()
            } else {
                onCancel?()
            }
        case 36, 76: // Return / Enter
            if textField != nil { commitTextIfNeeded() } else { onCopy?() }
        default:
            super.keyDown(with: event)
        }
    }

    // MARK: 导出（含标注）

    /// 把选区与标注合成为一张图，输出 Retina 分辨率
    func renderResult() -> CGImage? {
        guard hasValidSelection else { return nil }
        let pixelWidth = Int(selection.width * imageScale)
        let pixelHeight = Int(selection.height * imageScale)
        guard pixelWidth > 0, pixelHeight > 0 else { return nil }

        // 先在「顶部原点」的环境里画一遍，和屏幕显示完全一致
        let composed = NSImage(size: selection.size, flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.translateBy(x: -self.selection.minX, y: -self.selection.minY)
            self.backgroundImage.draw(in: self.bounds)
            for annotation in self.annotations {
                annotation.draw(background: self.sourceImage, scale: self.imageScale)
            }
            return true
        }

        // 再按像素尺寸重绘，得到 Retina 分辨率
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                         pixelsWide: pixelWidth,
                                         pixelsHigh: pixelHeight,
                                         bitsPerSample: 8,
                                         samplesPerPixel: 4,
                                         hasAlpha: true,
                                         isPlanar: false,
                                         colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0,
                                         bitsPerPixel: 0) else { return nil }
        rep.size = selection.size

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        composed.draw(in: CGRect(origin: .zero, size: selection.size))
        NSGraphicsContext.restoreGraphicsState()

        return rep.cgImage
    }
}

// MARK: - 覆盖窗口

final class ScreenshotOverlayWindow: NSWindow {
    let selectionView: ScreenshotSelectionView

    init(screen: NSScreen, image: CGImage) {
        let view = ScreenshotSelectionView(frame: NSRect(origin: .zero, size: screen.frame.size), image: image)
        self.selectionView = view
        super.init(contentRect: screen.frame,
                   styleMask: [.borderless],
                   backing: .buffered,
                   defer: false)
        contentView = view
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)))
        isOpaque = true
        backgroundColor = .black
        hasShadow = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
