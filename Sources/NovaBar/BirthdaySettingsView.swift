import SwiftUI
import AppKit

// MARK: - 设置页

struct BirthdaySettingsView: View {
    @ObservedObject private var store = BirthdayStore.shared

    @State private var showForm = false
    @State private var editing: Birthday?
    @State private var pendingDelete: Birthday?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                listSection
                reminderSection
            }
            .padding(.bottom, 4)
        }
        .sheet(isPresented: $showForm) {
            BirthdayFormView(
                original: editing,
                onSave: { birthday in
                    if editing == nil {
                        store.add(birthday)
                    } else {
                        store.update(birthday)
                    }
                    closeForm()
                },
                onCancel: closeForm
            )
        }
        .alert(
            "删除生日",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            )
        ) {
            Button("取消", role: .cancel) { pendingDelete = nil }
            Button("删除", role: .destructive) {
                if let item = pendingDelete {
                    store.delete(item.id)
                }
                pendingDelete = nil
            }
        } message: {
            Text("删除后需要重新录入，确认删除「\(pendingDelete?.name ?? "")」？")
        }
        .task {
            await refreshAuthorizationState()
        }
    }

    // MARK: 列表

    private var listSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            NBGroupTitle(text: "即将到来")

            NBCard {
                if store.items.isEmpty {
                    emptyState
                } else {
                    ForEach(Array(store.sortedItems.enumerated()), id: \.element.birthday.id) { index, entry in
                        if index > 0 {
                            NBDivider(inset: 46)
                        }
                        BirthdayRow(
                            birthday: entry.birthday,
                            onEdit: {
                                editing = entry.birthday
                                showForm = true
                            },
                            onDelete: { pendingDelete = entry.birthday }
                        )
                    }
                }
            }

            footerBar
        }
    }

    private var emptyState: some View {
        VStack(spacing: 5) {
            Image(systemName: "birthday.cake")
                .font(.system(size: 20, weight: .light))
                .foregroundStyle(NBTheme.pink.opacity(0.55))

            Text("还没有添加生日")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(NBTheme.textSecondary)

            Text("支持农历和阳历，到点发系统通知")
                .font(.system(size: 10.5))
                .foregroundStyle(NBTheme.textTertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
    }

    private var footerBar: some View {
        HStack(spacing: 10) {
            Text(store.summaryText)
                .font(.system(size: 10.5))
                .foregroundStyle(NBTheme.textTertiary)
                .lineLimit(1)

            Spacer(minLength: 8)

            Button {
                editing = nil
                showForm = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus")
                        .font(.system(size: 9, weight: .bold))
                    Text("添加生日")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 11)
                .frame(height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(NBTheme.accent)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 8)
        .padding(.horizontal, 3)
    }

    // MARK: 提醒方式

    private var reminderSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            NBGroupTitle(text: "提醒方式")

            NBCard {
                NBRow(
                    icon: "bell",
                    title: "系统通知",
                    subtitle: "到点弹出横幅，App 不开也会提醒"
                ) {
                    Toggle("", isOn: $store.notificationsEnabled)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .controlSize(.small)
                        .onChange(of: store.notificationsEnabled) { _, _ in
                            store.rescheduleNotifications()
                            Task { await refreshAuthorizationState() }
                        }
                }
            }

            if store.authorizationDenied {
                Text("系统通知权限未开启，去「系统设置 → 通知」里允许 NovaBar。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(NBTheme.orangeText)
                    .padding(.top, 6)
                    .padding(.leading, 3)
            }
        }
    }

    // MARK: 辅助

    private func closeForm() {
        showForm = false
        editing = nil
    }

    private func refreshAuthorizationState() async {
        guard store.notificationsEnabled, !store.items.isEmpty else {
            store.authorizationDenied = false
            return
        }
        let granted = await BirthdayNotifier.requestAuthorization()
        store.authorizationDenied = !granted
        if granted {
            store.rescheduleNotifications()
        }
    }
}

// MARK: - 列表行

private struct BirthdayRow: View {
    let birthday: Birthday
    let onEdit: () -> Void
    let onDelete: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(NBTheme.pink.opacity(0.10))
                .frame(width: 26, height: 26)
                .overlay(
                    Image(systemName: "birthday.cake")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(NBTheme.pink)
                )

            VStack(alignment: .leading, spacing: 1) {
                Text(birthday.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(NBTheme.textPrimary)
                    .lineLimit(1)

                Text(birthday.settingText)
                    .font(.system(size: 10.5))
                    .foregroundStyle(NBTheme.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            VStack(alignment: .trailing, spacing: 1) {
                Text(birthday.primaryDateText)
                    .font(.system(size: 11.5))
                    .monospacedDigit()
                    .foregroundStyle(NBTheme.textSecondary)
                    .lineLimit(1)

                Text(birthday.dualCountdownText)
                    .font(.system(size: 10))
                    .monospacedDigit()
                    .foregroundStyle(soonestDays <= 7 ? NBTheme.pinkText : NBTheme.textTertiary)
                    .lineLimit(1)
            }
            .fixedSize()

            HStack(spacing: 2) {
                iconButton("pencil", action: onEdit)
                iconButton("trash", action: onDelete)
            }
            .opacity(hovering ? 1 : 0)
        }
        .padding(.horizontal, 11)
        .frame(height: 46)
        .background(hovering ? Color.black.opacity(0.022) : Color.clear)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }

    /// 两个历法里更近的那个，用来决定倒计时是否标红
    private var soonestDays: Int {
        birthday.soonestCountdown?.days ?? Int.max
    }

    private func iconButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(NBTheme.textTertiary)
                .frame(width: 20, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 表单

struct BirthdayFormView: View {
    let original: Birthday?
    let onSave: (Birthday) -> Void
    let onCancel: () -> Void

    @State private var name: String = ""
    @State private var type: BirthdayCalendarType = .solar
    @State private var year: Int = 0
    @State private var month: Int = 1
    @State private var day: Int = 1
    @State private var isLeapMonth = false
    @State private var advanceDays = 3
    @State private var hour = 9
    @State private var minute = 0

    private let currentYear = Calendar.current.component(.year, from: .now)
    private let advanceOptions = [0, 1, 3, 7]

    init(original: Birthday?, onSave: @escaping (Birthday) -> Void, onCancel: @escaping () -> Void) {
        self.original = original
        self.onSave = onSave
        self.onCancel = onCancel

        guard let original else { return }

        _name = State(initialValue: original.name)
        _type = State(initialValue: original.calendarType)
        _year = State(initialValue: original.year ?? 0)
        _month = State(initialValue: original.month)
        _day = State(initialValue: original.day)
        _isLeapMonth = State(initialValue: original.isLeapMonth)
        _advanceDays = State(initialValue: [0, 1, 3, 7].contains(original.advanceDays) ? original.advanceDays : 3)
        _hour = State(initialValue: original.hour)
        _minute = State(initialValue: original.minute)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().opacity(0.45)
            form
            Divider().opacity(0.45)
            footer
        }
        .frame(width: 430)
        .background(NBTheme.card)
        .preferredColorScheme(.light)
        .onChange(of: month) { _, _ in clampDay() }
        .onChange(of: type) { _, _ in clampDay() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(original == nil ? "添加生日" : "编辑生日")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(NBTheme.textPrimary)

            Text("农历生日会按每年的农历日期自动换算成公历")
                .font(.system(size: 10.5))
                .foregroundStyle(NBTheme.textTertiary)
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 14)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 14) {
            formRow("姓名") {
                TextField("例如：妈妈", text: $name)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(NBTheme.textPrimary)
                    .padding(.horizontal, 9)
                    .frame(height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(NBTheme.fill)
                    )
                    .frame(width: 200)
            }

            formRow("生日类型") {
                Picker("", selection: $type) {
                    ForEach(BirthdayCalendarType.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 160)
            }

            formRow("日期") {
                HStack(spacing: 5) {
                    Picker("", selection: $year) {
                        Text("不知道").tag(0)
                        ForEach((max(currentYear - 110, 1900)...currentYear).reversed(), id: \.self) { value in
                            Text("\(value)").tag(value)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 84)

                    unitLabel("年")

                    Picker("", selection: $month) {
                        ForEach(1...12, id: \.self) { value in
                            Text(monthTitle(value)).tag(value)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 74)

                    if type == .solar {
                        unitLabel("月")
                    }

                    Picker("", selection: $day) {
                        ForEach(1...dayUpperBound, id: \.self) { value in
                            Text(dayTitle(value)).tag(value)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 66)

                    if type == .solar {
                        unitLabel("日")
                    }
                }
            }

            if type == .lunar {
                formRow("") {
                    Toggle("这是闰月（非闰年按平月提醒）", isOn: $isLeapMonth)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11))
                        .foregroundStyle(NBTheme.textSecondary)
                }
            }

            formRow("提前提醒") {
                Picker("", selection: $advanceDays) {
                    ForEach(advanceOptions, id: \.self) { value in
                        Text(value == 0 ? "当天" : "提前 \(value) 天").tag(value)
                    }
                }
                .labelsHidden()
                .frame(width: 120)
            }

            formRow("提醒时间") {
                HStack(spacing: 4) {
                    Picker("", selection: $hour) {
                        ForEach(0..<24, id: \.self) { value in
                            Text(String(format: "%02d", value)).tag(value)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 62)

                    unitLabel(":")

                    Picker("", selection: $minute) {
                        ForEach(0..<60, id: \.self) { value in
                            Text(String(format: "%02d", value)).tag(value)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 62)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text(previewText)
                .font(.system(size: 10.5))
                .foregroundStyle(NBTheme.textTertiary)
                .lineLimit(1)

            Spacer(minLength: 8)

            Button("取消", action: onCancel)
                .buttonStyle(.plain)
                .font(.system(size: 11.5))
                .foregroundStyle(NBTheme.textSecondary)
                .padding(.horizontal, 13)
                .frame(height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(NBTheme.fill)
                )

            Button("保存") { onSave(buildBirthday()) }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 15)
                .frame(height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(canSave ? NBTheme.accent : NBTheme.accent.opacity(0.35))
                )
                .disabled(!canSave)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 13)
    }

    // MARK: 辅助

    private func formRow<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(NBTheme.textSecondary)
                .frame(width: 62, alignment: .leading)

            content()

            Spacer(minLength: 0)
        }
    }

    private func unitLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(NBTheme.textTertiary)
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var dayUpperBound: Int {
        guard type == .solar else { return 30 }
        return month == 2 ? 29 : maxDayForSolar(month: month)
    }

    private func maxDayForSolar(month: Int) -> Int {
        var components = DateComponents()
        components.year = 2024
        components.month = month
        components.day = 1
        guard let date = Calendar.current.date(from: components),
              let range = Calendar.current.range(of: .day, in: .month, for: date) else {
            return 31
        }
        return range.count
    }

    private func monthTitle(_ value: Int) -> String {
        switch type {
        case .solar: return "\(value)"
        case .lunar: return BirthdayDate.lunarMonthName(value)
        }
    }

    private func dayTitle(_ value: Int) -> String {
        switch type {
        case .solar: return "\(value)"
        case .lunar: return BirthdayDate.lunarDayName(value)
        }
    }

    private func clampDay() {
        if day > dayUpperBound {
            day = dayUpperBound
        }
    }

    private func buildBirthday() -> Birthday {
        Birthday(
            id: original?.id ?? UUID(),
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            calendarType: type,
            year: year == 0 ? nil : year,
            month: month,
            day: day,
            isLeapMonth: type == .lunar ? isLeapMonth : false,
            advanceDays: advanceDays,
            hour: hour,
            minute: minute,
            createdAt: original?.createdAt ?? .now
        )
    }

    private var previewText: String {
        let draft = buildBirthday()
        var cursor = Date.now
        var parts: [String] = []

        for _ in 0..<2 {
            guard let next = draft.nextOccurrence(after: cursor) else { break }
            parts.append(BirthdayDate.monthDay(next))
            cursor = next.addingTimeInterval(86_400)
        }

        guard let first = parts.first else { return "日期无效" }
        if parts.count == 1 { return "下次 \(first)" }
        return "下次 \(first) · 再下次 \(parts[1])"
    }
}
