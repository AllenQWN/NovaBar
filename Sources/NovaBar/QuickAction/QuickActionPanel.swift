import SwiftUI
import AppKit

// MARK: - 面板内的 UI 状态

@MainActor
final class QuickActionPanelModel: ObservableObject {
    enum Phase { case menu, loading, result, error }

    @Published var phase: Phase = .menu
    @Published var selectedText = ""
    @Published var prompts: [QuickPrompt] = []
    @Published var providerName = ""
    @Published var activeTitle = ""
    @Published var resultText = ""
    @Published var errorText = ""

    func showMenu(selected: String, prompts: [QuickPrompt], provider: String) {
        selectedText = selected
        self.prompts = prompts
        providerName = provider
        activeTitle = ""
        resultText = ""
        errorText = ""
        phase = .menu
    }

    func showLoading(_ title: String) {
        activeTitle = title
        resultText = ""
        errorText = ""
        phase = .loading
    }

    func showResult(_ text: String) {
        resultText = text
        errorText = ""
        phase = .result
    }

    func showError(_ message: String) {
        errorText = message
        resultText = ""
        phase = .error
    }
}

// MARK: - 设计常量（对应 design/quickaction-toolbar-design.html 方案 A + 样式 1）

private enum QAStyle {
    /// 工具条圆角
    static let toolbarRadius: CGFloat = 11
    /// 结果卡圆角
    static let cardRadius: CGFloat = 13
    /// 工具条内距
    static let toolbarInset: CGFloat = 4
    /// 动作按钮尺寸（等宽，保证一排整齐）
    static let actionWidth: CGFloat = 54
    static let actionHeight: CGFloat = 39
    /// 按钮圆角
    static let buttonRadius: CGFloat = 7
    /// 图标字号
    static let iconSize: CGFloat = 14
    /// 标签字号
    static let labelSize: CGFloat = 10.5
    /// 结果正文字号
    static let bodySize: CGFloat = 13
    /// 结果正文行距（≈1.7 行高）
    static let bodyLineSpacing: CGFloat = 5
    /// 结果卡宽度
    static let cardWidth: CGFloat = 452
    /// 悬停底色
    static let hoverFill: Double = 0.075
    /// 描边
    static let hairline: Double = 0.10
    /// 内容与窗口边界的间隙。
    /// 阴影交给系统窗口阴影（panel.hasShadow）绘制，这里留 0，
    /// 避免 SwiftUI 阴影被窗口边界裁切后残留成一圈灰边。
    static let shadowInset: CGFloat = 0
}

/// 结果卡底部按钮的两种形态
private enum ChipStyle {
    case primary
    case ghost
}

// MARK: - 浮窗 SwiftUI 视图

struct QuickActionMenuView: View {
    @ObservedObject var model: QuickActionPanelModel
    var onPick: (QuickPrompt) -> Void
    var onCopy: () -> Void
    var onRetry: () -> Void
    var onClose: () -> Void

    var body: some View {
        // 左上对齐：窗口尺寸动画期间内容保持原位不动，
        // 只是被窗口"揭示"，不会被拉伸或挤来挤去。
        ZStack(alignment: .topLeading) {
            content
        }
        .padding(QAStyle.shadowInset)
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .menu:
            toolbar
                .modifier(FadeIn(duration: 0.16, offset: 4))
        case .loading:
            loadingBar
                .modifier(FadeIn(duration: 0.16))
        case .result, .error:
            resultCard
                .modifier(FadeIn(duration: 0.24, offset: 6))
        }
    }

    // MARK: 工具条（一横排）

    private var toolbar: some View {
        HStack(spacing: 0) {
            ForEach(model.prompts) { prompt in
                actionButton(prompt)
            }

            if !model.prompts.isEmpty {
                Rectangle()
                    .fill(Color.primary.opacity(0.12))
                    .frame(width: 1, height: 22)
                    .padding(.horizontal, 5)
            }

            iconButton("xmark", help: "关闭", size: CGSize(width: 28, height: QAStyle.actionHeight), action: onClose)
        }
        .padding(QAStyle.toolbarInset)
        .background(panelBackground(radius: QAStyle.toolbarRadius))
        .fixedSize()
    }

    private func actionButton(_ prompt: QuickPrompt) -> some View {
        HoverSurface(radius: QAStyle.buttonRadius, action: { onPick(prompt) }) {
            VStack(spacing: 2) {
                Image(systemName: symbolName(for: prompt.title))
                    .font(.system(size: QAStyle.iconSize, weight: .regular))
                    .frame(height: 16)
                Text(prompt.title)
                    .font(.system(size: QAStyle.labelSize, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.76)
                    .allowsTightening(true)
            }
            .foregroundStyle(Color.primary)
            .frame(width: QAStyle.actionWidth, height: QAStyle.actionHeight)
        }
    }

    private func iconButton(
        _ symbol: String,
        help: String,
        size: CGSize,
        action: @escaping () -> Void
    ) -> some View {
        HoverSurface(radius: QAStyle.buttonRadius, action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.secondary)
                .frame(width: size.width, height: size.height)
        }
        .help(help)
    }

    // MARK: 加载态

    private var loadingBar: some View {
        HStack(spacing: 9) {
            ProgressView()
                .controlSize(.small)
                .scaleEffect(0.72)
                .frame(width: 14, height: 14)
            Text("正在\(model.activeTitle)…")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .frame(height: QAStyle.actionHeight + QAStyle.toolbarInset * 2)
        .background(panelBackground(radius: QAStyle.toolbarRadius))
        .fixedSize()
    }

    // MARK: 结果卡（样式 1）

    private var resultCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            cardHeader
            sourcePreview
            cardBody
            cardFooter
        }
        .frame(width: QAStyle.cardWidth, alignment: .leading)
        .background(cardBackground)
    }

    /// 选中的原文摘要：模型跑偏时能立刻看出抓到的到底是什么
    @ViewBuilder
    private var sourcePreview: some View {
        if !model.selectedText.isEmpty {
            Text(model.selectedText.replacingOccurrences(of: "\n", with: " "))
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 13)
                .padding(.bottom, 7)
        }
    }

    private var cardHeader: some View {
        HStack(spacing: 8) {
            Text(model.activeTitle.isEmpty ? "结果" : model.activeTitle)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 2.5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.accentColor.opacity(0.11))
                )

            Text(model.providerName)
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 8)

            iconButton("xmark", help: "关闭", size: CGSize(width: 24, height: 22), action: onClose)
        }
        .padding(.leading, 13)
        .padding(.trailing, 10)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private var cardBody: some View {
        if model.phase == .error {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .padding(.top, 3)
                Text(model.errorText)
                    .font(.system(size: QAStyle.bodySize))
                    .lineSpacing(QAStyle.bodyLineSpacing)
                    .foregroundStyle(Color.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 13)
            .padding(.bottom, 12)
        } else {
            // 纯文本自然排版：不加 ScrollView / ViewThatFits，
            // 这两者在 NSHostingView.fittingSize 下都会把高度算成 0，导致卡片一片空白。
            // 超长内容的滚动交给窗口高度上限处理。
            bodyText
                .padding(.horizontal, 13)
                .padding(.bottom, 12)
        }
    }

    /// 结果正文；空返回时给出可读提示，避免出现一片空白卡片
    private var bodyText: some View {
        Text(model.resultText.isEmpty ? "模型没有返回内容，可换个模型或重试" : model.resultText)
            .font(.system(size: QAStyle.bodySize))
            .lineSpacing(QAStyle.bodyLineSpacing)
            .foregroundStyle(model.resultText.isEmpty ? Color.secondary : Color.primary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var cardFooter: some View {
        HStack(spacing: 6) {
            if model.phase == .error {
                ChipButton(symbol: "arrow.clockwise", title: "重试", style: .primary, action: onRetry)
            } else {
                ChipButton(symbol: "doc.on.doc", title: "复制", style: .primary, action: onCopy)
                ChipButton(symbol: "arrow.clockwise", title: "重试", style: .ghost, action: onRetry)
            }

            Spacer(minLength: 8)

            ChipButton(symbol: nil, title: "完成", style: .ghost, action: onClose)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.014))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.primary.opacity(0.09))
                .frame(height: 0.5)
        }
    }

    // MARK: 背景

    /// 工具条底色：浅色纯白 / 深色深灰（不用 Material，Material 在浅色下会发灰，与设计稿不符）
    private var panelFill: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? NSColor(calibratedWhite: 0.16, alpha: 1)
                : NSColor(calibratedWhite: 1.0, alpha: 1)
        })
    }

    private var cardFill: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? NSColor(calibratedWhite: 0.13, alpha: 1)
                : NSColor(calibratedWhite: 1.0, alpha: 1)
        })
    }

    private func panelBackground(radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(panelFill)
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(QAStyle.hairline), lineWidth: 0.5)
            )
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: QAStyle.cardRadius, style: .continuous)
            .fill(cardFill)
            .overlay(
                RoundedRectangle(cornerRadius: QAStyle.cardRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(QAStyle.hairline), lineWidth: 0.5)
            )
    }

    // MARK: 图标映射

    private func symbolName(for title: String) -> String {
        if title.contains("翻译") || title.contains("译") {
            // 中译、英译给不同图标，一排里能一眼区分
            return title.contains("英") ? "globe" : "character.bubble"
        }
        if title.contains("解释") || title.contains("说明") { return "lightbulb" }
        if title.contains("总结") || title.contains("摘要") { return "list.bullet" }
        if title.contains("优化") || title.contains("润色") || title.contains("改写") { return "wand.and.stars" }
        return "sparkles"
    }
}

// MARK: - 淡入

/// 新阶段内容的进入动画：淡入 + 轻微上浮归位。
///
/// 不用 SwiftUI transition：旧视图在过渡期间仍会留在视图树里，
/// 会让 fittingSize 量出旧尺寸，窗口就收缩不下去。
/// 也不用窗口尺寸动画：窗口会先把内容拉伸、再裁切，看起来很生硬。
/// 这里窗口直接到位（此刻内容透明，窗口变化不可见），内容淡入并上浮几像素，
/// 视觉上就是"结果轻轻浮出来"。
private struct FadeIn: ViewModifier {
    let duration: Double
    var offset: CGFloat = 0

    @State private var opacity: Double = 0
    @State private var delta: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .opacity(opacity)
            .offset(y: delta)
            .onAppear {
                delta = offset
                withAnimation(.easeOut(duration: duration)) {
                    opacity = 1
                    delta = 0
                }
            }
    }
}

// MARK: - 悬停底色按钮

private struct HoverSurface<Content: View>: View {
    let radius: CGFloat
    let action: () -> Void
    let content: Content
    @State private var hovering = false

    init(radius: CGFloat, action: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.radius = radius
        self.action = action
        self.content = content()
    }

    var body: some View {
        Button(action: action) {
            content
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Color.primary.opacity(hovering ? QAStyle.hoverFill : 0))
        )
        .onHover { hovering = $0 }
    }
}

// MARK: - 结果卡底部按钮

private struct ChipButton: View {
    let symbol: String?
    let title: String
    let style: ChipStyle
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 10.5, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
            }
            .foregroundStyle(style == .primary ? Color.white : Color.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 4.5)
            .background(
                RoundedRectangle(cornerRadius: QAStyle.buttonRadius, style: .continuous)
                    .fill(baseFill)
                    .brightness(style == .primary && hovering ? -0.07 : 0)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }

    private var baseFill: Color {
        switch style {
        case .primary:
            return Color.accentColor
        case .ghost:
            return Color.primary.opacity(hovering ? QAStyle.hoverFill : 0)
        }
    }
}

// MARK: - NSPanel 浮窗封装

@MainActor
final class QuickActionPanel {
    var onPick: ((QuickPrompt) -> Void)?
    var onCopy: (() -> Void)?
    var onRetry: (() -> Void)?

    private let model = QuickActionPanelModel()
    private var panel: NSPanel?
    private var hosting: NSHostingView<QuickActionMenuView>?
    private var mouseDownMonitor: Any?

    var selectedText: String { model.selectedText }
    var resultText: String { model.resultText }

    func show(selected: String, prompts: [QuickPrompt], provider: String, at point: NSPoint) {
        model.showMenu(selected: selected, prompts: prompts, provider: provider)
        present(at: point)
    }

    func showLoading(_ title: String) {
        model.showLoading(title)
        resizeToFit()
    }

    func showResult(_ text: String) {
        model.showResult(text)
        resizeToFit()
    }

    func showError(_ message: String) {
        model.showError(message)
        resizeToFit()
    }

    func close() {
        panel?.orderOut(nil)
        stopMouseDownMonitor()
    }

    // MARK: 私有

    private func present(at point: NSPoint) {
        if panel == nil { createPanel() }
        hosting?.rootView = makeView()
        guard let panel else { return }

        // 工具条左边缘对齐鼠标点左侧一点，结果卡向右展开
        let size = NSSize(width: 260, height: 56)
        var origin = NSPoint(x: point.x - 24, y: point.y - 16 - size.height)

        if let screen = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) }) {
            let visible = screen.visibleFrame
            origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
            origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - size.height - 8)
        }

        panel.setFrame(NSRect(origin: origin, size: size), display: false)
        // 首次出现直接量好尺寸，淡入交给内容的 FadeIn 完成
        resizeToFit()
        panel.orderFrontRegardless()
        startMouseDownMonitor()
    }

    private func createPanel() {
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.nonactivatingPanel, .fullSizeContentView, .borderless],
            backing: .buffered,
            defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // 阴影交给系统按内容轮廓绘制，避免 SwiftUI 阴影被窗口裁切后残留灰边
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .utilityWindow

        let hosting = NSHostingView(rootView: makeView())
        panel.contentView = hosting
        self.hosting = hosting
        self.panel = panel
    }

    private func makeView() -> QuickActionMenuView {
        QuickActionMenuView(
            model: model,
            onPick: { [weak self] prompt in self?.onPick?(prompt) },
            onCopy: { [weak self] in self?.onCopy?() },
            onRetry: { [weak self] in self?.onRetry?() },
            onClose: { [weak self] in self?.close() })
    }

    private func resizeToFit() {
        guard let panel, let hosting, let screen = panel.screen else { return }

        // 关键：先给宿主视图一块足够大的画布再量尺寸。
        // 否则 SwiftUI 会按窗口上一次的尺寸布局，量出来的高度是错的（结果卡会变成空白）。
        let isCard = (model.phase == .result || model.phase == .error)
        let probe = isCard
            ? NSSize(width: QAStyle.cardWidth + QAStyle.shadowInset * 2, height: 900)
            : NSSize(width: 720, height: 200)
        hosting.frame = NSRect(origin: .zero, size: probe)
        hosting.layoutSubtreeIfNeeded()
        var size = hosting.fittingSize

        switch model.phase {
        case .menu, .loading:
            // 工具条 / 加载胶囊：矮而宽，随内容伸缩
            size.width = min(max(size.width, 120), 620)
            size.height = min(max(size.height, 40), 120)
        case .result, .error:
            // 结果卡：固定宽度，高度随内容
            size.width = min(max(size.width, 380), 620)
            size.height = min(max(size.height, 110), 600)
        }

        let visible = screen.visibleFrame
        var frame = panel.frame
        // 左边缘 + 顶部锚定：工具条切换成结果卡时向右下方展开
        let anchorX = frame.minX
        let anchorTop = frame.maxY

        frame.size = size
        frame.origin.x = anchorX
        frame.origin.y = anchorTop - size.height

        if frame.maxX > visible.maxX - 8 { frame.origin.x = visible.maxX - size.width - 8 }
        if frame.minX < visible.minX + 8 { frame.origin.x = visible.minX + 8 }
        if frame.maxY > visible.maxY - 8 { frame.origin.y = visible.maxY - size.height - 8 }
        if frame.minY < visible.minY + 8 { frame.origin.y = visible.minY + 8 }

        // 窗口直接到位，不做尺寸动画。
        // 这一阶段新内容还是透明的（FadeIn 从 0 开始），窗口变化本身不可见；
        // 系统窗口阴影也跟随内容透明度，不会提前露出一个空框。
        // 过渡完全由内容的淡入 + 上浮承担，避免窗口拉伸/裁切带来的生硬感。
        panel.setFrame(frame, display: true)
    }

    private func startMouseDownMonitor() {
        guard mouseDownMonitor == nil else { return }
        mouseDownMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, let panel = self.panel, panel.isVisible else { return }
                let location = NSEvent.mouseLocation
                if !panel.frame.contains(location) {
                    self.close()
                }
            }
        }
    }

    private func stopMouseDownMonitor() {
        if let monitor = mouseDownMonitor {
            NSEvent.removeMonitor(monitor)
            mouseDownMonitor = nil
        }
    }
}
