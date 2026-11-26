import SwiftUI

// MARK: - 主题

/// 固定浅色主题。
///
/// 应用只做浅色外观、不跟随系统深色模式，所以这里全部用明确色值，
/// 不依赖 `.primary` / `.secondary` 这类会随外观翻转的语义色 ——
/// 否则系统处于深色时，白色卡片上会出现白字。
enum NBTheme {
    static func rgb(_ hex: UInt32, _ alpha: Double = 1) -> Color {
        Color(.sRGB,
              red: Double((hex >> 16) & 0xFF) / 255,
              green: Double((hex >> 8) & 0xFF) / 255,
              blue: Double(hex & 0xFF) / 255,
              opacity: alpha)
    }

    // 背景
    static let window = rgb(0xEDEDEF)       // 设置窗口底
    static let sidebar = rgb(0xF4F4F6)      // 设置侧栏
    static let panel = rgb(0xFFFFFF)        // 菜单栏面板底（纯白，不透出桌面）
    static let card = rgb(0xFFFFFF)         // 卡片

    // 文字
    static let textPrimary = rgb(0x1D1D1F)
    static let textSecondary = rgb(0x86868B)
    static let textTertiary = rgb(0xAEAEB2)

    // 分隔与填充
    static let hairline = rgb(0x000000, 0.075)
    static let fill = rgb(0x000000, 0.055)
    static let fillStrong = rgb(0x000000, 0.09)

    // 强调色
    static let accent = rgb(0x0A84FF)
    static let green = rgb(0x34C759)
    static let orange = rgb(0xFF9F0A)
    static let red = rgb(0xFF3B30)

    // 浅底上的文字色（同色系压暗，保证对比度）
    static let greenText = rgb(0x1B8A3A)
    static let orangeText = rgb(0xB45309)
    static let redText = rgb(0xDC2626)

    // 待办分类色。只用在 5pt 圆点和浅底胶囊上，文字另配压暗色。
    static let work = rgb(0x0A84FF)
    static let workText = rgb(0x0A6FD8)
    static let personal = rgb(0xAF52DE)
    static let personalText = rgb(0x8E3EB8)

    // 生日主题色
    static let pink = rgb(0xFF375F)
    static let pinkText = rgb(0xD31B42)

    /// 分类色，用于圆点
    static func categoryColor(_ category: TodoCategory) -> Color {
        category == .work ? work : personal
    }

    /// 分类的压暗文字色，用于胶囊和选中 chip
    static func categoryTextColor(_ category: TodoCategory) -> Color {
        category == .work ? workText : personalText
    }

    /// 用量阈值色：< 60% 绿，< 85% 橙，其余红
    static func usageColor(_ percent: Double?) -> Color {
        guard let percent else { return accent }
        if percent < 60 { return green }
        if percent < 85 { return orange }
        return red
    }
}

// MARK: - 通用组件

/// 设置页卡片：白底 + 10pt 圆角 + 0.5pt 描边
struct NBCard<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) { content() }
            .background(NBTheme.card)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(NBTheme.hairline, lineWidth: 0.5)
            )
    }
}

/// 0.5pt 分隔线，可指定左侧缩进（有图标时缩进 40pt，避免切断图标）
struct NBDivider: View {
    var inset: CGFloat = 12

    var body: some View {
        Rectangle()
            .fill(NBTheme.hairline)
            .frame(height: 0.5)
            .padding(.leading, inset)
    }
}

/// 设置行：可选行首图标 + 标题（可带副标题）+ 右侧控件
struct NBRow<Trailing: View>: View {
    var icon: String?
    let title: String
    var subtitle: String?
    var divider = false
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        VStack(spacing: 0) {
            if divider {
                NBDivider(inset: icon == nil ? 12 : 40)
            }
            HStack(spacing: 10) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11.5))
                        .foregroundStyle(NBTheme.textSecondary)
                        .frame(width: 18, height: 18)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12.5))
                        .foregroundStyle(NBTheme.textPrimary)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 10.5))
                            .foregroundStyle(NBTheme.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                trailing()
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 42)
        }
    }
}

extension NBRow where Trailing == EmptyView {
    init(icon: String? = nil, title: String, subtitle: String? = nil, divider: Bool = false) {
        self.init(icon: icon, title: title, subtitle: subtitle, divider: divider, trailing: { EmptyView() })
    }
}

/// 分组小标题
struct NBGroupTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(NBTheme.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 3)
            .padding(.bottom, 6)
    }
}

/// 状态徽章（圆点 + 文字）
struct NBPill: View {
    enum Tone {
        case ok, warning, danger

        var color: Color {
            switch self {
            case .ok: return NBTheme.greenText
            case .warning: return NBTheme.orangeText
            case .danger: return NBTheme.redText
            }
        }
    }

    let text: String
    var tone: Tone = .ok

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(tone.color)
                .frame(width: 7, height: 7)
            Text(text)
                .font(.system(size: 11, weight: .semibold))
        }
        .foregroundStyle(tone.color)
        .padding(.horizontal, 8)
        .padding(.vertical, 2.5)
        .background(Capsule().fill(tone.color.opacity(0.14)))
    }
}

/// 4pt 细进度条
struct NBProgressBar: View {
    let percent: Double
    let color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(NBTheme.fill)
                Capsule()
                    .fill(color)
                    .frame(width: geo.size.width * max(0, min(100, percent)) / 100)
            }
        }
        .frame(height: 4)
    }
}

/// 面板底部的文字按钮
struct NBTextButton: View {
    let title: String
    var systemImage: String?
    var accent = false
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 9, weight: .semibold))
                }
            }
            .foregroundStyle(accent ? NBTheme.accent : NBTheme.textSecondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(hovering ? (accent ? NBTheme.accent.opacity(0.10) : NBTheme.fill) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// 设置分页容器：大标题 + 说明 + 可滚动内容
struct NBPaneScaffold<Content: View>: View {
    let title: String
    let desc: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(NBTheme.textPrimary)
                    Text(desc)
                        .font(.system(size: 11.5))
                        .foregroundStyle(NBTheme.textSecondary)
                }
                content()
            }
            .padding(.top, 18)
            .padding(.horizontal, 22)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
        .background(NBTheme.window)
    }
}
