import SwiftUI
import AppKit

/// 面板的三个 tab。To-do 为主，用量和网络退到后面。
enum PanelTab: Hashable {
    case todo
    case usage
    case network
}

/// 菜单栏按钮点击后弹出的面板（320pt）。
///
/// 结构：品牌行 → Tab 分段控件 → 内容 → 分隔线 → 底部操作。
/// 底部操作行两个 tab 共用，位置固定。
struct MenuContentView: View {
    @EnvironmentObject private var viewModel: UsageViewModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    @StateObject private var todoStore = TodoStore()
    @ObservedObject private var birthdayStore = BirthdayStore.shared
    @ObservedObject private var networkStore = NetworkStore.shared
    @State private var tab: PanelTab = .todo
    @State private var showArchive = false
    @State private var draft = ""
    @State private var clearArchiveArmed = false
    @State private var hoveredChip: TodoFilter?
    @FocusState private var addFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            birthdayBanner
            tabBar
            content
            Rectangle()
                .fill(NBTheme.hairline)
                .frame(height: 0.5)
                .padding(.horizontal, -16)
                .padding(.top, 12)
                .padding(.bottom, 10)
            actions
        }
        .padding(16)
        .frame(width: 320)
        .background(NBTheme.panel)
        .background(OpaqueWindowBackground())
        .preferredColorScheme(.light)
        .onAppear {
            viewModel.refreshIfStale()
            todoStore.sweepArchive()
            networkStore.start(interval: tab == .network ? 2 : 30)
        }
        .onChange(of: tab) { _, newTab in
            // 只有网络 tab 可见时才高频采样，其余时间降回 30 秒
            networkStore.start(interval: newTab == .network ? 2 : 30)
        }
    }

    // MARK: 顶部

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "sparkles")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(NBTheme.accent)
            Text("NovaBar")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(NBTheme.textPrimary)

            Spacer(minLength: 8)

            if let last = viewModel.lastUpdated {
                Text(last, style: .relative)
                    .font(.system(size: 10.5))
                    .foregroundStyle(NBTheme.textTertiary)
            }

            Button {
                Task { await viewModel.refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .medium))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(NBTheme.textSecondary)
            .disabled(viewModel.state == .loading || !viewModel.hasSession)
        }
        .padding(.bottom, 12)
    }

    // MARK: Tab

    /// 7 天内有生日才渲染，平时完全不占高度
    @ViewBuilder
    private var birthdayBanner: some View {
        let upcoming = birthdayStore.upcomingWithinAWeek

        if let first = upcoming.first {
            Button {
                UserDefaults.standard.set("birthday", forKey: "novabar.settings.pendingTab")
                openSettings()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "birthday.cake")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(NBTheme.pink)

                    Text(bannerText(first))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(NBTheme.pinkText)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    if upcoming.count > 1 {
                        Text("等 \(upcoming.count) 人")
                            .font(.system(size: 10))
                            .foregroundStyle(NBTheme.pinkText.opacity(0.7))
                            .fixedSize()
                    }

                    Image(systemName: "chevron.right")
                        .font(.system(size: 7, weight: .semibold))
                        .foregroundStyle(NBTheme.pinkText.opacity(0.55))
                }
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(NBTheme.pink.opacity(0.08))
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.bottom, 10)
        }
    }

    private func bannerText(_ entry: (birthday: Birthday, date: Date, days: Int)) -> String {
        switch entry.days {
        case 0: return "今天是 \(entry.birthday.name) 的生日"
        case 1: return "明天是 \(entry.birthday.name) 的生日"
        default: return "\(entry.birthday.name) 的生日还有 \(entry.days) 天"
        }
    }

    private var tabBar: some View {
        HStack(spacing: 2) {
            tabButton(.todo, title: "To-do", badge: todoStore.openCount)
            tabButton(.usage, title: "用量", badge: nil)
            tabButton(.network, title: "网络", badge: nil)
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(NBTheme.fill)
        )
        .padding(.bottom, 12)
    }

    private func tabButton(_ target: PanelTab, title: String, badge: Int?) -> some View {
        let selected = tab == target

        return Button {
            guard tab != target else { return }
            showArchive = false
            clearArchiveArmed = false
            addFocused = false
            tab = target
        } label: {
            HStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? NBTheme.textPrimary : NBTheme.textSecondary)

                if let badge {
                    Text("\(badge)")
                        .font(.system(size: 10, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(badgeForeground(count: badge, selected: selected))
                        .padding(.horizontal, 5)
                        .frame(height: 15)
                        .background(
                            Capsule().fill(badgeBackground(count: badge, selected: selected))
                        )
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 26)
            .background(
                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                    .fill(selected ? NBTheme.card : Color.clear)
                    .shadow(color: selected ? .black.opacity(0.10) : .clear, radius: 1.2, y: 1)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                    .strokeBorder(selected ? Color.black.opacity(0.055) : Color.clear, lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func badgeForeground(count: Int, selected: Bool) -> Color {
        if count == 0 { return selected ? NBTheme.textSecondary : NBTheme.textTertiary }
        return selected ? .white : NBTheme.accent
    }

    private func badgeBackground(count: Int, selected: Bool) -> Color {
        if count == 0 {
            return selected ? Color.black.opacity(0.10) : Color.black.opacity(0.07)
        }
        return selected ? NBTheme.accent : NBTheme.accent.opacity(0.14)
    }

    // MARK: 内容

    @ViewBuilder
    private var content: some View {
        if tab == .todo {
            todoPane
                .transition(.opacity)
        } else if tab == .usage {
            usagePane
                .transition(.opacity)
        } else {
            networkPane
                .transition(.opacity)
        }
    }

    // MARK: - To-do

    @ViewBuilder
    private var todoPane: some View {
        if showArchive {
            archivePane
        } else {
            VStack(alignment: .leading, spacing: 0) {
                miniUsageBar
                    .padding(.bottom, 10)
                categoryChips
                addField
                openSection
                doneHeader
                doneSection
            }
        }
    }

    /// 紧凑用量条：金额 + 细进度条 + 百分比，点一下切到用量 tab
    @ViewBuilder
    private var miniUsageBar: some View {
        let pool = viewModel.summary?.planPool
        let percent = pool?.percent ?? 0
        let urgent = percent >= 85

        Button {
            showArchive = false
            tab = .usage
        } label: {
            HStack(spacing: 6) {
                if let pool {
                    Text(UsageFormat.money(pool.used))
                        .font(.system(size: 12.5, weight: .semibold))
                        .tracking(-0.3)
                        .monospacedDigit()
                        .foregroundStyle(NBTheme.textPrimary)

                    if let limit = pool.limit {
                        Text("/ \(UsageFormat.money(limit))")
                            .font(.system(size: 10.5))
                            .monospacedDigit()
                            .foregroundStyle(NBTheme.textTertiary)
                    }

                    miniBar(percent: percent, color: NBTheme.usageColor(pool.percent))
                        .padding(.horizontal, 1)

                    Text(UsageFormat.percentText(pool.percent))
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(NBTheme.usageColor(pool.percent))
                } else {
                    Text("用量暂不可用")
                        .font(.system(size: 11.5))
                        .foregroundStyle(NBTheme.textTertiary)
                    Spacer(minLength: 0)
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(NBTheme.textTertiary)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(urgent ? NBTheme.red.opacity(0.06) : NBTheme.fill)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func miniBar(percent: Double, color: Color) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(NBTheme.fillStrong)
                Capsule()
                    .fill(color)
                    .frame(width: geo.size.width * max(0, min(100, percent)) / 100)
            }
        }
        .frame(height: 3)
        .frame(maxWidth: .infinity)
    }

    /// 分类筛选 chips。
    ///
    /// 选中态用分类色编码（全部灰、Work 蓝、Personal 紫），
    /// 同时决定新任务的归属——所以「全部」以外不需要额外的分类选择器。
    private var categoryChips: some View {
        HStack(spacing: 5) {
            chip(.all, title: "全部", count: todoStore.openCount, category: nil)
            chip(.work, title: TodoCategory.work.title, count: todoStore.openCount(for: .work), category: .work)
            chip(.personal, title: TodoCategory.personal.title, count: todoStore.openCount(for: .personal), category: .personal)

            Spacer(minLength: 0)
        }
        .padding(.bottom, 8)
    }

    private func chip(
        _ target: TodoFilter,
        title: String,
        count: Int,
        category: TodoCategory?
    ) -> some View {
        let selected = todoStore.filter == target
        let hovered = hoveredChip == target

        return Button {
            guard todoStore.filter != target else { return }
            addFocused = false
            todoStore.filter = target
        } label: {
            HStack(spacing: 4) {
                if let category {
                    Circle()
                        .fill(NBTheme.categoryColor(category))
                        .frame(width: 5, height: 5)
                }

                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))

                Text("\(count)")
                    .font(.system(size: 9.5, weight: .semibold))
                    .monospacedDigit()
                    .opacity(0.68)
            }
            .foregroundStyle(chipForeground(target, selected: selected))
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(
                Capsule(style: .continuous)
                    .fill(chipBackground(target, selected: selected, hovered: hovered))
            )
            .contentShape(Capsule(style: .continuous))
            .opacity(count == 0 && !selected ? 0.5 : 1)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                hoveredChip = target
            } else if hoveredChip == target {
                hoveredChip = nil
            }
        }
    }

    private func chipForeground(_ target: TodoFilter, selected: Bool) -> Color {
        guard selected else { return NBTheme.textTertiary }
        switch target {
        case .all: return NBTheme.textPrimary
        case .work: return NBTheme.workText
        case .personal: return NBTheme.personalText
        }
    }

    private func chipBackground(_ target: TodoFilter, selected: Bool, hovered: Bool) -> Color {
        if selected {
            switch target {
            case .all: return Color.black.opacity(0.085)
            case .work: return NBTheme.work.opacity(0.13)
            case .personal: return NBTheme.personal.opacity(0.13)
            }
        }
        return hovered ? Color.black.opacity(0.045) : Color.clear
    }

    private var addField: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "plus")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(addFocused ? NBTheme.accent : NBTheme.textTertiary)

                TextField("添加任务，回车保存", text: $draft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(NBTheme.textPrimary)
                    .focused($addFocused)
                    .onSubmit(commitDraft)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(addFocused ? NBTheme.card : NBTheme.fill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(addFocused ? NBTheme.accent.opacity(0.5) : Color.clear, lineWidth: 1.5)
            )
            .contentShape(Rectangle())
            .onTapGesture { addFocused = true }

            // 只在「全部」视图出现：单类视图下筛选已经决定了归属，没得选。
            if todoStore.filter == .all {
                categoryPill
            }
        }
        .padding(.bottom, 8)
    }

    /// 「全部」视图下的分类胶囊，显示这次会归到哪一类，点一下切换。
    private var categoryPill: some View {
        let category = todoStore.lastCategory

        return Button {
            let next: TodoCategory = category == .work ? .personal : .work
            todoStore.setLastCategory(next)
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(NBTheme.categoryColor(category))
                    .frame(width: 5, height: 5)

                Text(category.title)
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(NBTheme.categoryTextColor(category))
            .padding(.horizontal, 9)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(NBTheme.categoryColor(category).opacity(0.12))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
    }

    private func commitDraft() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let category = todoStore.filter.category ?? todoStore.lastCategory
        todoStore.add(text, category: category)
        draft = ""
    }

    private var openSection: some View {
        let items = todoStore.filteredOpenItems
        let showsDot = todoStore.filter == .all

        return Group {
            if items.isEmpty {
                VStack(spacing: 2) {
                    Text(emptyTitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(NBTheme.textSecondary)

                    Text(emptySubtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(NBTheme.textTertiary)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 0) {
                        ForEach(items) { item in
                            TodoRow(
                                item: item,
                                style: .open,
                                showCategoryDot: showsDot,
                                onToggle: { todoStore.toggle(item.id) },
                                onDelete: { todoStore.delete(item.id) }
                            )
                        }
                    }
                }
                .frame(height: min(CGFloat(items.count) * TodoRow.rowHeight, 150))
            }
        }
    }

    private var emptyTitle: String {
        switch todoStore.filter {
        case .all: return "还没有任务"
        case .work: return "还没有工作类任务"
        case .personal: return "还没有生活类任务"
        }
    }

    private var emptySubtitle: String {
        switch todoStore.filter {
        case .all: return "在上面输入框敲回车就能加"
        case .work: return "在上面输入框加一条，会自动归到 Work"
        case .personal: return "在上面输入框加一条，会自动归到 Personal"
        }
    }

    private var doneHeader: some View {
        HStack(spacing: 8) {
            Text("已完成 · \(todoStore.filteredDoneItems.count)")
                .font(.system(size: 10.5))
                .foregroundStyle(NBTheme.textTertiary)
                .fixedSize()

            Rectangle()
                .fill(NBTheme.hairline)
                .frame(height: 0.5)

            Button {
                showArchive = true
                clearArchiveArmed = false
            } label: {
                HStack(spacing: 1) {
                    Text(todoStore.archivedItems.isEmpty
                         ? "归档"
                         : "归档 \(todoStore.archivedItems.count)")
                    Image(systemName: "chevron.right")
                        .font(.system(size: 7, weight: .semibold))
                }
                .font(.system(size: 10.5))
                .foregroundStyle(todoStore.archivedItems.isEmpty
                                 ? NBTheme.textTertiary.opacity(0.75)
                                 : NBTheme.textSecondary)
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.black.opacity(0.001))
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 10)
        .padding(.bottom, 4)
    }

    private var doneSection: some View {
        let items = todoStore.filteredDoneItems
        let showsDot = todoStore.filter == .all

        return Group {
            if !items.isEmpty {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 0) {
                        ForEach(items) { item in
                            TodoRow(
                                item: item,
                                style: .done,
                                showCategoryDot: showsDot,
                                onToggle: { todoStore.toggle(item.id) },
                                onDelete: { todoStore.delete(item.id) }
                            )
                        }
                    }
                }
                .frame(height: min(CGFloat(items.count) * TodoRow.rowHeight, 90))
            }
        }
    }

    // MARK: - 归档

    private var archivePane: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    showArchive = false
                    clearArchiveArmed = false
                } label: {
                    HStack(spacing: 1) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 9, weight: .semibold))
                        Text("返回")
                            .font(.system(size: 11.5))
                    }
                    .foregroundStyle(NBTheme.accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Text("归档 · \(todoStore.archivedItems.count)")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.4)
                    .foregroundStyle(NBTheme.textSecondary)

                Spacer(minLength: 0)
            }
            .padding(.bottom, 10)

            if todoStore.archivedItems.isEmpty {
                VStack(spacing: 7) {
                    Image(systemName: "archivebox")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(NBTheme.textTertiary.opacity(0.65))
                    Text("还没有归档的任务")
                        .font(.system(size: 11.5))
                        .foregroundStyle(NBTheme.textTertiary)
                    Text("勾选完成的任务会先留在「已完成」，\n满 \(TodoStore.archiveAfterDays) 天后自动移到这里。")
                        .font(.system(size: 11))
                        .foregroundStyle(NBTheme.textTertiary.opacity(0.85))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 0) {
                        ForEach(todoStore.archivedItems) { item in
                            TodoRow(item: item, style: .archived, onToggle: nil, onDelete: nil)
                        }
                    }
                }
                .frame(height: min(CGFloat(todoStore.archivedItems.count) * TodoRow.rowHeight, 196))

                Text("完成满 \(TodoStore.archiveAfterDays) 天的任务自动进来，不占 To-do 空间。")
                    .font(.system(size: 11))
                    .foregroundStyle(NBTheme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)

                Button {
                    handleClearArchive()
                } label: {
                    Text(clearArchiveArmed ? "再点一次确认清空" : "清空归档")
                        .font(.system(size: 11))
                        .foregroundStyle(clearArchiveArmed ? NBTheme.red : NBTheme.textTertiary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(clearArchiveArmed ? NBTheme.red.opacity(0.08) : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
            }
        }
    }

    private func handleClearArchive() {
        if clearArchiveArmed {
            todoStore.clearArchive()
            clearArchiveArmed = false
            return
        }

        clearArchiveArmed = true
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            clearArchiveArmed = false
        }
    }

    // MARK: - 用量

    @ViewBuilder
    private var usagePane: some View {
        VStack(alignment: .leading, spacing: 0) {
            mainSection

            if let summary = viewModel.summary, let pool = summary.planPool {
                detailSection(pool: pool, summary: summary)
            }
        }
    }

    private func detailSection(pool: UsagePool, summary: UsageSummary) -> some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(NBTheme.hairline)
                .frame(height: 0.5)
                .padding(.top, 14)
                .padding(.bottom, 8)

            detailRow("本月已用", UsageFormat.money(pool.used))

            if let limit = pool.limit {
                detailRow("剩余额度", UsageFormat.money(max(0, limit - pool.used)))
            }

            detailRow("重置日期", resetDateText(summary.billingCycleEnd))
            detailRow("套餐", summary.membershipType ?? "—")
        }
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(NBTheme.textSecondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(NBTheme.textPrimary)
        }
        .frame(height: 26)
    }

    private func resetDateText(_ date: Date?) -> String {
        guard let date else { return "—" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M 月 d 日"
        return formatter.string(from: date)
    }

    // MARK: 主体（用量）

    @ViewBuilder
    private var mainSection: some View {
        if !viewModel.hasSession {
            StateCard(
                icon: "person.crop.circle.badge.clock",
                title: "尚未登录 Cursor",
                message: "登录一次后自动显示用量。\n凭证只保存在本机钥匙串。",
                actionTitle: "登录 Cursor",
                tone: .ok,
                action: { openLogin() }
            )
        } else if viewModel.needsRelogin {
            StateCard(
                icon: "exclamationmark.triangle",
                title: "登录已过期",
                message: "请重新登录以继续显示用量。",
                actionTitle: "重新登录",
                tone: .warning,
                action: { openLogin() }
            )
        } else if case .failed(let message) = viewModel.state, viewModel.summary == nil {
            StateCard(
                icon: "wifi.exclamationmark",
                title: "获取用量失败",
                message: message,
                actionTitle: "重试",
                tone: .danger,
                action: { Task { await viewModel.refresh() } }
            )
        } else {
            usageBody
        }
    }

    @ViewBuilder
    private var usageBody: some View {
        if let summary = viewModel.summary {
            if let pool = summary.planPool {
                VStack(alignment: .leading, spacing: 0) {
                    if let percent = pool.percent, percent >= 85 {
                        warningBanner
                            .padding(.bottom, 10)
                    }
                    metricRow(pool: pool)
                        .padding(.bottom, 10)
                    NBProgressBar(percent: pool.percent ?? 0,
                                  color: NBTheme.usageColor(pool.percent))
                        .padding(.bottom, 9)
                    metaRow(pool: pool, summary: summary)
                    if let onDemand = summary.onDemandPool {
                        onDemandRow(onDemand)
                            .padding(.top, 5)
                    }
                }
                .padding(.bottom, 4)
            } else if summary.isUnlimited {
                HStack(spacing: 6) {
                    Image(systemName: "infinity")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(NBTheme.accent)
                    Text("账户额度不限量")
                        .font(.system(size: 13))
                        .foregroundStyle(NBTheme.textPrimary)
                    Spacer(minLength: 0)
                }
                .padding(.bottom, 12)
            } else {
                Text("暂无额度数据")
                    .font(.system(size: 12))
                    .foregroundStyle(NBTheme.textSecondary)
                    .padding(.bottom, 12)
            }
        } else {
            loadingRow
        }
    }

    private var loadingRow: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text("正在获取用量…")
                .font(.system(size: 12))
                .foregroundStyle(NBTheme.textSecondary)
            Spacer(minLength: 0)
        }
        .frame(height: 64)
        .padding(.bottom, 4)
    }

    // MARK: 数据区（用量）

    private func metricRow(pool: UsagePool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(UsageFormat.money(pool.used))
                .font(.system(size: 28, weight: .semibold))
                .tracking(-1.1)
                .monospacedDigit()
                .foregroundStyle(NBTheme.textPrimary)

            if let limit = pool.limit {
                Text("/ \(UsageFormat.money(limit))")
                    .font(.system(size: 13))
                    .monospacedDigit()
                    .foregroundStyle(NBTheme.textSecondary)
            }

            Spacer(minLength: 6)

            Text(UsageFormat.percentText(pool.percent))
                .font(.system(size: 14, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(NBTheme.usageColor(pool.percent))
        }
    }

    private func metaRow(pool: UsagePool, summary: UsageSummary) -> some View {
        HStack(spacing: 6) {
            Text(metaText(resetsAt: summary.billingCycleEnd, membership: summary.membershipType))
                .font(.system(size: 11))
                .foregroundStyle(NBTheme.textSecondary)
                .lineLimit(1)

            Spacer(minLength: 6)

            if let limit = pool.limit {
                Text("剩余 \(UsageFormat.money(max(0, limit - pool.used)))")
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(NBTheme.textSecondary)
                    .lineLimit(1)
            }
        }
    }

    /// "12 月 1 日重置 · enterprise"
    private func metaText(resetsAt: Date?, membership: String?) -> String {
        var parts: [String] = []
        if let resetsAt {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.dateFormat = "M 月 d 日"
            parts.append("\(formatter.string(from: resetsAt))重置")
        }
        if let membership, !membership.isEmpty {
            parts.append(membership)
        }
        return parts.joined(separator: " · ")
    }

    private func onDemandRow(_ pool: UsagePool) -> some View {
        HStack(spacing: 6) {
            Text("按量额度")
                .font(.system(size: 11))
                .foregroundStyle(NBTheme.textTertiary)
            Spacer(minLength: 6)
            Text(UsageFormat.money(pool.used) + (pool.limit.map { " / \(UsageFormat.money($0))" } ?? ""))
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(NBTheme.textSecondary)
            Text(UsageFormat.percentText(pool.percent))
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(NBTheme.usageColor(pool.percent))
                .frame(minWidth: 34, alignment: .trailing)
        }
    }

    private var warningBanner: some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 9.5))
            Text("额度即将用尽")
                .font(.system(size: 11))
            Spacer(minLength: 0)
        }
        .foregroundStyle(NBTheme.orangeText)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(NBTheme.orange.opacity(0.14))
        )
    }

    // MARK: - 网络

    /// 网络监测。上半屏回答「现在谁在跑」，下半屏回答「这一小时谁用得多」。
    ///
    /// 同一个 App 在两段里各出现一次是刻意的：速率高的不一定用量大
    /// （视频会议一直占着 2 MB/s，一小时可能不如一次系统更新），
    /// 挤成一行就只能二选一。
    private var networkPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            if networkStore.topRates.isEmpty, networkStore.topHourly.isEmpty {
                networkEmptyState
            } else {
                networkGroup(
                    title: "当前",
                    trailing: networkStore.isWarmingUp
                        ? nil
                        : NetworkFormat.speed(networkStore.downRate + networkStore.upRate)
                ) {
                    ForEach(networkStore.topRates) { app in
                        networkRateRow(app)
                    }
                }

                networkGroup(
                    title: networkStore.isWarmingUp
                        ? "最近 \(max(1, networkStore.minutesCovered)) 分钟"
                        : "最近 1 小时",
                    trailing: networkStore.hourTotal > 0
                        ? NetworkFormat.bytes(networkStore.hourTotal)
                        : nil
                ) {
                    ForEach(networkStore.topHourly) { app in
                        networkUsageRow(app)
                    }
                }
                .padding(.top, 12)
            }

            networkFoot
        }
    }

    private func networkGroup<Content: View>(
        title: String,
        trailing: String?,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 9.5, weight: .semibold))
                    .tracking(0.3)
                    .foregroundStyle(NBTheme.textTertiary)
                Spacer(minLength: 4)
                if let trailing {
                    Text(trailing)
                        .font(.system(size: 9.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(NBTheme.textTertiary)
                }
            }
            .padding(.bottom, 3)

            content()
        }
    }

    private func networkRateRow(_ app: NetworkApp) -> some View {
        HStack(spacing: 6) {
            networkIcon(app.name)
            Text(app.name)
                .font(.system(size: 11.5))
                .foregroundStyle(NBTheme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 6)
            Text(NetworkFormat.dominant(app))
                .font(.system(size: 10.5))
                .monospacedDigit()
                .foregroundStyle(NBTheme.accent)
                .lineLimit(1)
        }
        .frame(height: 24)
    }

    /// 用量行不重复画图标，靠缩进和上一段对齐——同一批 App 出现两次，
    /// 图标再来一遍只会让两段看起来像两个不同的列表
    private func networkUsageRow(_ app: NetworkApp) -> some View {
        HStack(spacing: 6) {
            Text(app.name)
                .font(.system(size: 11.5))
                .foregroundStyle(NBTheme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 6)
            Text(NetworkFormat.bytes(app.hourTotal))
                .font(.system(size: 10.5))
                .monospacedDigit()
                .foregroundStyle(NBTheme.textSecondary)
                .lineLimit(1)
        }
        .frame(height: 24)
        .padding(.leading, 23)
    }

    private func networkIcon(_ name: String) -> some View {
        let palette: [Color] = [
            NBTheme.accent, NBTheme.personal, NBTheme.orange, NBTheme.green, NBTheme.pink,
        ]
        let tint = palette[Self.stableIndex(name, count: palette.count)]
        // 系统进程没有像样的首字，用齿轮代替
        let glyph = name == "系统进程" ? "⚙" : String(name.prefix(1)).uppercased()

        return RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(tint)
            .frame(width: 17, height: 17)
            .overlay(
                Text(glyph)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
            )
    }

    /// String.hashValue 每次启动都变，颜色会跟着跳，用固定的 djb2
    private static func stableIndex(_ text: String, count: Int) -> Int {
        var hash = 5381
        for byte in text.utf8 {
            hash = (hash &* 33) &+ Int(byte)
        }
        return abs(hash) % count
    }

    private var networkFoot: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(networkStore.running ? NBTheme.green : NBTheme.textTertiary)
                .frame(width: 5, height: 5)
            Text(networkStore.isWarmingUp
                ? "采样中 \(networkStore.minutesCovered)/60 分 · 仅存内存"
                : "每 2 秒采样 · 仅存内存")
                .font(.system(size: 9.5))
                .foregroundStyle(NBTheme.textTertiary)
                .lineLimit(1)
        }
        .padding(.top, 9)
    }

    private var networkEmptyState: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("还没有网络活动")
                .font(.system(size: 11.5))
                .foregroundStyle(NBTheme.textSecondary)
            Text("打开几个网页或同步一下文件，这里就会开始记录。")
                .font(.system(size: 10.5))
                .foregroundStyle(NBTheme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 20)
    }

    // MARK: 底部操作

    private var actions: some View {
        HStack(spacing: 4) {
            NBTextButton(title: "Dashboard", systemImage: "arrow.up.right", accent: true) {
                if let url = URL(string: "https://cursor.com/dashboard?tab=usage") {
                    NSWorkspace.shared.open(url)
                }
            }
            NBTextButton(title: "设置") {
                // 菜单栏 App 是 accessory 策略，必须先激活，否则设置窗口会被压在后面
                NSApp.activate(ignoringOtherApps: true)
                openSettings()
            }
            Spacer(minLength: 0)
            NBTextButton(title: "退出") {
                NSApp.terminate(nil)
            }
        }
        .padding(.horizontal, -6)
    }

    // MARK: 行为

    private func openLogin() {
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: "login")
    }
}

// MARK: - 待办行

/// 一条待办：checkbox + 文字 + 时间 + hover 删除。
private struct TodoRow: View {
    enum Style {
        case open
        case done
        case archived
    }

    static let rowHeight: CGFloat = 30

    let item: TodoItem
    let style: Style
    /// 只在「全部」视图显示分类圆点；单类视图里分类是已知的，画出来是冗余。
    var showCategoryDot: Bool = false
    var onToggle: (() -> Void)?
    var onDelete: (() -> Void)?

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 9) {
            if showCategoryDot {
                Circle()
                    .fill(NBTheme.categoryColor(item.category))
                    .frame(width: 5, height: 5)
            }

            checkbox

            Text(item.text)
                .font(.system(size: 12.5))
                .foregroundStyle(style == .open ? NBTheme.textPrimary : NBTheme.textTertiary)
                .strikethrough(style != .open, color: NBTheme.textTertiary.opacity(0.7))
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 6)

            trailingTime

            if let onDelete {
                Button(action: onDelete) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(NBTheme.textTertiary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(hovering ? 1 : 0)
            }
        }
        .padding(.horizontal, 2)
        .frame(height: Self.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(hovering ? Color.black.opacity(0.028) : Color.clear)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }

    private var checkbox: some View {
        Button {
            onToggle?()
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(style == .open ? Color.clear : NBTheme.accent)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(
                        style == .open ? Color.black.opacity(0.22) : NBTheme.accent,
                        lineWidth: 1.5
                    )
                if style != .open {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 14, height: 14)
            .frame(width: 18, height: 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(onToggle == nil)
    }

    @ViewBuilder
    private var trailingTime: some View {
        switch style {
        case .open:
            EmptyView()
        case .done:
            if let doneAt = item.doneAt {
                Text(TodoDate.relativeDay(doneAt))
                    .font(.system(size: 10.5))
                    .monospacedDigit()
                    .foregroundStyle(NBTheme.textTertiary)
                    .fixedSize()
            }
        case .archived:
            if let archivedAt = item.archivedAt {
                Text(TodoDate.monthDay(archivedAt))
                    .font(.system(size: 10.5))
                    .monospacedDigit()
                    .foregroundStyle(NBTheme.textTertiary)
                    .fixedSize()
            }
        }
    }
}

// MARK: - 窗口底色

/// 把承载面板的窗口改成不透明纯白。
///
/// `.menuBarExtraStyle(.window)` 的窗口自带一层 `NSVisualEffectView` 材质，
/// 内容即使铺了白色底，边缘和圆角处仍会透出桌面，看起来「灰且半透明」。
/// 这里在挂上窗口后把窗口设为不透明并关掉材质。
private struct OpaqueWindowBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.isOpaque = true
            window.backgroundColor = .white
            stripVisualEffect(in: window.contentView)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    private func stripVisualEffect(in view: NSView?) {
        guard let view else { return }
        for subview in view.subviews {
            if let effect = subview as? NSVisualEffectView {
                effect.material = .contentBackground
                effect.blendingMode = .behindWindow
                effect.state = .active
            }
            stripVisualEffect(in: subview)
        }
    }
}

// MARK: - 空态 / 错误态

/// 未登录、登录过期、请求失败共用的一屏
private struct StateCard: View {
    let icon: String
    let title: String
    let message: String
    var actionTitle: String?
    var tone: NBPill.Tone = .ok
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(tone.color)

            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(NBTheme.textPrimary)

            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(NBTheme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(NBTheme.accent))
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .padding(.bottom, 8)
    }
}

/// 网络数值的显示格式。
///
/// 速率只给主导方向的箭头，不并排堆上下行两个数字——面板一行只有 288pt，
/// 两个数字会把 App 名挤掉，而人一眼要判断的是「谁在吃带宽」。
private enum NetworkFormat {
    static func speed(_ bytesPerSecond: Double) -> String {
        let value = max(0, bytesPerSecond)
        if value < 1 { return "0 B/s" }
        if value < 1024 { return String(format: "%.0f B/s", value) }
        if value < 1_048_576 { return String(format: "%.0f KB/s", value / 1024) }
        if value < 1_073_741_824 { return String(format: "%.1f MB/s", value / 1_048_576) }
        return String(format: "%.2f GB/s", value / 1_073_741_824)
    }

    static func dominant(_ app: NetworkApp) -> String {
        if app.downRate >= app.upRate {
            return "↓ " + speed(app.downRate)
        }
        return "↑ " + speed(app.upRate)
    }

    static func bytes(_ count: UInt64) -> String {
        let value = Double(count)
        if value < 1024 { return "\(count) B" }
        if value < 1_048_576 { return String(format: "%.0f KB", value / 1024) }
        if value < 1_073_741_824 { return String(format: "%.0f MB", value / 1_048_576) }
        return String(format: "%.1f GB", value / 1_073_741_824)
    }
}
