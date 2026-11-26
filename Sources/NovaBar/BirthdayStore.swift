import Foundation
import Combine

// MARK: - 生日类型

enum BirthdayCalendarType: String, Codable, CaseIterable, Identifiable {
    case solar
    case lunar

    var id: String { rawValue }

    var title: String {
        switch self {
        case .solar: return "阳历"
        case .lunar: return "农历"
        }
    }
}

// MARK: - 数据模型

/// 一个人的生日。
///
/// 农历生日只存「月 / 日」，不存农历年——每年的公历日期都要重算，
/// 存农历年没有意义，反而会让人误以为日期是固定的。
struct Birthday: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var calendarType: BirthdayCalendarType

    /// 出生年份，`nil` 表示不知道（不影响提醒）
    var year: Int?

    /// 阳历 1-12 / 农历 1-12
    var month: Int

    /// 阳历 1-31 / 农历 1-30
    var day: Int

    /// 仅农历有效：这条记录是不是闰月
    var isLeapMonth: Bool

    /// 提前几天提醒，0 表示当天
    var advanceDays: Int

    /// 提醒时刻
    var hour: Int
    var minute: Int

    var createdAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        calendarType: BirthdayCalendarType,
        year: Int? = nil,
        month: Int,
        day: Int,
        isLeapMonth: Bool = false,
        advanceDays: Int = 3,
        hour: Int = 9,
        minute: Int = 0,
        createdAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.calendarType = calendarType
        self.year = year
        self.month = month
        self.day = day
        self.isLeapMonth = isLeapMonth
        self.advanceDays = advanceDays
        self.hour = hour
        self.minute = minute
        self.createdAt = createdAt
    }
}

// MARK: - 日期计算

extension Birthday {
    /// 下一次生日（公历当天 0 点）。今天就是生日时返回今天。
    func nextOccurrence(after reference: Date = .now) -> Date? {
        switch calendarType {
        case .solar: return nextSolar(month: month, day: day, after: reference)
        case .lunar: return nextLunar(month: month, day: day, isLeap: isLeapMonth, after: reference)
        }
    }

    /// 周岁。没填出生年份时返回 nil。
    ///
    /// 关键在判断「今年生日过没过」：如果下一次生日落在明年，说明今年已经过了，
    /// 直接用年份差；落在今年且不是今天，说明还没到，要减一岁。
    func age(on reference: Date = .now) -> Int? {
        guard let year else { return nil }

        let calendar = Calendar(identifier: .gregorian)
        let currentYear = calendar.component(.year, from: reference)
        let base = currentYear - year

        guard let next = nextOccurrence(after: reference) else { return base }
        guard calendar.component(.year, from: next) == currentYear else { return base }

        let today = calendar.startOfDay(for: reference)
        let target = calendar.startOfDay(for: next)
        let days = calendar.dateComponents([.day], from: today, to: target).day ?? 0

        // 今天就是生日时不再减一岁
        return days == 0 ? base : base - 1
    }

    /// 提前提醒的天数超过倒计时时会显得奇怪，这里夹一下
    func clampedAdvanceDays(daysUntil: Int?) -> Int {
        guard let daysUntil else { return advanceDays }
        return min(advanceDays, max(daysUntil, 0))
    }

    // MARK: 另一历法

    /// 公历月日。填的是农历时按出生年换算，没填年份返回 nil。
    func solarMonthDay() -> (month: Int, day: Int)? {
        switch calendarType {
        case .solar:
            return (month, day)
        case .lunar:
            guard let year,
                  let date = BirthdayDate.solarDate(
                      forLunar: (month: month, day: day, isLeap: isLeapMonth),
                      inYear: year
                  ) else { return nil }

            let calendar = Calendar(identifier: .gregorian)
            return (calendar.component(.month, from: date), calendar.component(.day, from: date))
        }
    }

    /// 农历月日。填的是阳历时按出生年换算，没填年份返回 nil。
    func lunarMonthDay() -> (month: Int, day: Int, isLeap: Bool)? {
        switch calendarType {
        case .lunar:
            return (month, day, isLeapMonth)
        case .solar:
            guard let year else { return nil }
            return BirthdayDate.lunarComponents(forSolar: (month: month, day: day), inYear: year)
        }
    }

    /// 按阳历算的下一次生日与倒计时
    var solarCountdown: (date: Date, days: Int)? {
        guard let target = solarMonthDay(),
              let next = nextSolar(month: target.month, day: target.day, after: .now) else { return nil }
        return (next, BirthdayDate.daysBetween(.now, next))
    }

    /// 按农历算的下一次生日与倒计时
    var lunarCountdown: (date: Date, days: Int)? {
        guard let target = lunarMonthDay(),
              let next = nextLunar(month: target.month, day: target.day, isLeap: target.isLeap, after: .now) else {
            return nil
        }
        return (next, BirthdayDate.daysBetween(.now, next))
    }

    /// 两个历法里更近的那次生日，用于排序和面板提示条
    var soonestCountdown: (date: Date, days: Int)? {
        [solarCountdown, lunarCountdown]
            .compactMap { $0 }
            .min { $0.date < $1.date }
    }

    /// 指定历法的下一次生日。阳历、农历各算一遍，两者往往不在同一天。
    func nextOccurrence(of kind: BirthdayCalendarType, after reference: Date) -> Date? {
        switch kind {
        case .solar:
            guard let target = solarMonthDay() else { return nil }
            return nextSolar(month: target.month, day: target.day, after: reference)
        case .lunar:
            guard let target = lunarMonthDay() else { return nil }
            return nextLunar(month: target.month, day: target.day, isLeap: target.isLeap, after: reference)
        }
    }

    // MARK: 阳历

    private func nextSolar(month targetMonth: Int, day targetDay: Int, after reference: Date) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current

        let today = calendar.startOfDay(for: reference)
        let currentYear = calendar.component(.year, from: today)

        for offset in 0...2 {
            let year = currentYear + offset

            var components = DateComponents()
            components.year = year
            components.month = targetMonth
            components.day = targetDay

            if let date = calendar.date(from: components),
               calendar.component(.day, from: date) == targetDay,
               calendar.component(.month, from: date) == targetMonth {
                if date >= today { return date }
            } else if targetMonth == 2, targetDay == 29 {
                // 平年没有 2 月 29 日，退到 2 月 28 日
                var fallback = DateComponents()
                fallback.year = year
                fallback.month = 2
                fallback.day = 28
                if let date = calendar.date(from: fallback), date >= today {
                    return date
                }
            }
        }

        return nil
    }

    // MARK: 农历

    private func nextLunar(
        month targetMonth: Int,
        day targetDay: Int,
        isLeap: Bool,
        after reference: Date
    ) -> Date? {
        var chinese = Calendar(identifier: .chinese)
        chinese.timeZone = .current

        let gregorian = Calendar(identifier: .gregorian)
        let today = gregorian.startOfDay(for: reference)

        // 设的是闰月：先找闰月，找不到退到同月平月
        if isLeap,
           let leap = searchLunar(month: targetMonth, day: targetDay, leap: true, from: today, chinese: chinese, gregorian: gregorian) {
            return leap
        }

        if let flat = searchLunar(month: targetMonth, day: targetDay, leap: false, from: today, chinese: chinese, gregorian: gregorian) {
            return flat
        }

        // 农历三十遇到小月（该月只有廿九）
        if targetDay == 30,
           let shorter = searchLunar(month: targetMonth, day: 29, leap: false, from: today, chinese: chinese, gregorian: gregorian) {
            return shorter
        }

        return nil
    }

    /// 逐日扫描找下一个匹配的农历月日。
    ///
    /// 400 天足够覆盖一整年；逐日比对只做几十次 `dateComponents`，
    /// 成本远低于维护一张农历表，也不会因为表过期而出错。
    private func searchLunar(
        month: Int,
        day: Int,
        leap: Bool,
        from date: Date,
        chinese: Calendar,
        gregorian: Calendar
    ) -> Date? {
        guard var cursor = gregorian.date(byAdding: .day, value: -1, to: date) else { return nil }

        for _ in 0..<400 {
            guard let next = gregorian.date(byAdding: .day, value: 1, to: cursor) else { return nil }
            cursor = next

            let components = chinese.dateComponents([.month, .day, .isLeapMonth], from: cursor)
            guard components.month == month, components.day == day else { continue }
            guard (components.isLeapMonth ?? false) == leap else { continue }

            return gregorian.startOfDay(for: cursor)
        }

        return nil
    }
}

// MARK: - 文案

extension Birthday {
    /// 右侧第一行：用户填的那个历法的日期表示
    var primaryDateText: String {
        switch calendarType {
        case .solar:
            return "阳历 \(month) 月 \(day) 日"
        case .lunar:
            let leap = isLeapMonth ? "闰" : ""
            return "农历\(leap)\(BirthdayDate.lunarMonthName(month))\(BirthdayDate.lunarDayName(day))"
        }
    }

    /// 副行：另一个历法的日期 + 周岁
    ///
    /// 填阳历就显示对应的农历，填农历就显示对应的阳历。没填出生年份时
    /// 无法换算，这一段留空，不硬凑一个可能错的日期。
    var settingText: String {
        var parts: [String] = []

        if let other = otherCalendarText {
            parts.append(other)
        }

        if let age = age() {
            parts.append("\(age) 岁")
        }

        return parts.joined(separator: " · ")
    }

    /// 另一个历法的表示，算不出来时返回 nil
    var otherCalendarText: String? {
        switch calendarType {
        case .solar:
            guard let lunar = lunarMonthDay() else { return nil }
            let leap = lunar.isLeap ? "闰" : ""
            return "农历\(leap)\(BirthdayDate.lunarMonthName(lunar.month))\(BirthdayDate.lunarDayName(lunar.day))"
        case .lunar:
            guard let solar = solarMonthDay() else { return nil }
            return "阳历 \(solar.month) 月 \(solar.day) 日"
        }
    }

    /// 右侧第二行：两个历法各自的倒计时
    var dualCountdownText: String {
        var parts: [String] = []

        if let solar = solarCountdown {
            parts.append("阳历 \(BirthdayDate.shortDays(solar.days))")
        }

        if let lunar = lunarCountdown {
            parts.append("农历 \(BirthdayDate.shortDays(lunar.days))")
        }

        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }
}

enum BirthdayDate {
    private static let monthDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M 月 d 日"
        return formatter
    }()

    static func monthDay(_ date: Date) -> String {
        monthDayFormatter.string(from: date)
    }

    static func lunarMonthName(_ month: Int) -> String {
        let names = ["正月", "二月", "三月", "四月", "五月", "六月",
                     "七月", "八月", "九月", "十月", "冬月", "腊月"]
        guard month >= 1, month <= 12 else { return "\(month) 月" }
        return names[month - 1]
    }

    static func lunarDayName(_ day: Int) -> String {
        let names = ["初一", "初二", "初三", "初四", "初五", "初六", "初七", "初八", "初九", "初十",
                     "十一", "十二", "十三", "十四", "十五", "十六", "十七", "十八", "十九", "二十",
                     "廿一", "廿二", "廿三", "廿四", "廿五", "廿六", "廿七", "廿八", "廿九", "三十"]
        guard day >= 1, day <= 30 else { return "\(day)" }
        return names[day - 1]
    }

    /// 双历法并排时的短文案：今天 / 明天 / 38 天
    static func shortDays(_ days: Int) -> String {
        switch days {
        case 0: return "今天"
        case 1: return "明天"
        default: return "\(days) 天"
        }
    }

    static func daysBetween(_ from: Date, _ to: Date) -> Int {
        let calendar = Calendar(identifier: .gregorian)
        let start = calendar.startOfDay(for: from)
        let target = calendar.startOfDay(for: to)
        return calendar.dateComponents([.day], from: start, to: target).day ?? 0
    }

    // MARK: 历法互转（都以出生年份为锚点）

    /// 农历月日对应的公历日期。
    ///
    /// 农历年跨公历年——腊月会落到次年 1 月，正月初一也可能在 2 月，
    /// 所以不能按公历年逐日扫描：公历年初那些天其实属于上一个农历年，
    /// 会先撞上同月日而算错一年。改用该公历年年中（7 月 1 日）定位农历年，
    /// 再按农历 components 直接构造。
    static func solarDate(
        forLunar lunar: (month: Int, day: Int, isLeap: Bool),
        inYear year: Int
    ) -> Date? {
        var chinese = Calendar(identifier: .chinese)
        chinese.timeZone = .current

        let gregorian = Calendar(identifier: .gregorian)
        guard let anchor = gregorian.date(from: DateComponents(year: year, month: 7, day: 1)) else {
            return nil
        }
        let era = chinese.component(.era, from: anchor)
        let lunarYear = chinese.component(.year, from: anchor)

        func construct(day: Int, leap: Bool) -> Date? {
            var components = DateComponents()
            components.era = era
            components.year = lunarYear
            components.month = lunar.month
            components.day = day
            components.isLeapMonth = leap
            guard let date = chinese.date(from: components) else { return nil }
            // date(from:) 遇到该农历年不存在的日期会静默进位
            // （腊月三十遇小月变成正月初一），必须回读校验
            let check = chinese.dateComponents([.month, .day, .isLeapMonth], from: date)
            guard check.month == lunar.month,
                  check.day == day,
                  (check.isLeapMonth ?? false) == leap else { return nil }
            return gregorian.startOfDay(for: date)
        }

        if let exact = construct(day: lunar.day, leap: lunar.isLeap) { return exact }
        // 该农历年没有这个闰月，退到同名平月
        if lunar.isLeap, let flat = construct(day: lunar.day, leap: false) { return flat }
        // 农历三十遇小月只有廿九
        if lunar.day == 30, let shorter = construct(day: 29, leap: lunar.isLeap) { return shorter }
        if lunar.day == 30, let shorter = construct(day: 29, leap: false) { return shorter }
        return nil
    }

    /// 公历月日对应哪个农历月日
    static func lunarComponents(
        forSolar solar: (month: Int, day: Int),
        inYear year: Int
    ) -> (month: Int, day: Int, isLeap: Bool)? {
        var chinese = Calendar(identifier: .chinese)
        chinese.timeZone = .current

        let gregorian = Calendar(identifier: .gregorian)
        var components = DateComponents()
        components.year = year
        components.month = solar.month
        components.day = solar.day

        guard let date = gregorian.date(from: components),
              gregorian.component(.month, from: date) == solar.month,
              gregorian.component(.day, from: date) == solar.day else {
            // 2 月 29 日在平年不存在，退到 2 月 28 日
            guard solar.month == 2, solar.day == 29 else { return nil }
            var fallback = DateComponents()
            fallback.year = year
            fallback.month = 2
            fallback.day = 28
            guard let date = gregorian.date(from: fallback) else { return nil }
            let c = chinese.dateComponents([.month, .day, .isLeapMonth], from: date)
            guard let month = c.month, let day = c.day else { return nil }
            return (month, day, c.isLeapMonth ?? false)
        }

        let c = chinese.dateComponents([.month, .day, .isLeapMonth], from: date)
        guard let month = c.month, let day = c.day else { return nil }
        return (month, day, c.isLeapMonth ?? false)
    }
}

// MARK: - 存储

@MainActor
final class BirthdayStore: ObservableObject {
    static let shared = BirthdayStore()

    @Published private(set) var items: [Birthday] = []

    /// 系统通知总开关
    @Published var notificationsEnabled: Bool {
        didSet {
            guard oldValue != notificationsEnabled else { return }
            defaults.set(notificationsEnabled, forKey: notificationsKey)
        }
    }

    /// 通知权限是否已拿到，用于界面上给个提示
    @Published var authorizationDenied = false

    private let defaults: UserDefaults
    private let storageKey = "novabar.birthdays"
    private let notificationsKey = "novabar.birthdays.notifications"

    private init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        if defaults.object(forKey: notificationsKey) == nil {
            self.notificationsEnabled = true
        } else {
            self.notificationsEnabled = defaults.bool(forKey: notificationsKey)
        }

        load()
    }

    // MARK: 派生

    /// 按「还有几天」升序，最近的在最前
    var sortedItems: [(birthday: Birthday, date: Date?, days: Int?)] {
        items
            .map { item -> (Birthday, Date?, Int?) in
                // 取两个历法里更近的那次，否则农历生日会排在后面、提示条也会漏
                let soonest = item.soonestCountdown
                return (item, soonest?.date, soonest?.days)
            }
            .sorted { lhs, rhs in
                let left = lhs.2 ?? Int.max
                let right = rhs.2 ?? Int.max
                if left == right { return lhs.0.name < rhs.0.name }
                return left < right
            }
    }

    /// 7 天内（含今天）的生日，用于面板提示条
    var upcomingWithinAWeek: [(birthday: Birthday, date: Date, days: Int)] {
        sortedItems.compactMap { entry in
            guard let date = entry.date, let days = entry.days, days <= 7 else { return nil }
            return (entry.birthday, date, days)
        }
    }

    /// 列表底部的一行摘要
    var summaryText: String {
        guard !items.isEmpty else { return "还没有添加生日" }
        guard let first = sortedItems.first, let days = first.2 else {
            return "共 \(items.count) 人"
        }
        if days == 0 {
            return "共 \(items.count) 人 · 今天是 \(first.0.name) 的生日"
        }
        return "共 \(items.count) 人 · 下次是 \(first.0.name)，还有 \(days) 天"
    }

    // MARK: 操作

    func add(_ birthday: Birthday) {
        items.append(birthday)
        persist()
        Task { await BirthdayNotifier.reschedule(items: items, enabled: notificationsEnabled) }
    }

    func update(_ birthday: Birthday) {
        guard let index = items.firstIndex(where: { $0.id == birthday.id }) else { return }
        items[index] = birthday
        persist()
        Task { await BirthdayNotifier.reschedule(items: items, enabled: notificationsEnabled) }
    }

    func delete(_ id: UUID) {
        items.removeAll { $0.id == id }
        persist()
        Task { await BirthdayNotifier.reschedule(items: items, enabled: notificationsEnabled) }
    }

    func rescheduleNotifications() {
        Task { await BirthdayNotifier.reschedule(items: items, enabled: notificationsEnabled) }
    }

    // MARK: 持久化

    private func load() {
        guard let data = defaults.data(forKey: storageKey) else { return }
        do {
            items = try JSONDecoder().decode([Birthday].self, from: data)
        } catch {
            items = []
        }
    }

    private func persist() {
        do {
            let data = try JSONEncoder().encode(items)
            defaults.set(data, forKey: storageKey)
        } catch {
            // 编码失败不阻塞交互
        }
    }
}
