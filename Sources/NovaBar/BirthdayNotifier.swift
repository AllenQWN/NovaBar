import Foundation
import UserNotifications

/// 生日提醒的通知排程。
///
/// 不挂定时器：每次数据变化或 App 启动时，把未来两次生日一次性排进系统，
/// 之后交给 `UNUserNotificationCenter` 托管。App 没开也能按时提醒。
@MainActor
enum BirthdayNotifier {
    private static let prefix = "birthday."

    /// 请求（或检查）通知权限
    static func requestAuthorization() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()

        switch settings.authorizationStatus {
        case .authorized, .provisional:
            return true
        case .denied:
            return false
        case .notDetermined:
            do {
                return try await center.requestAuthorization(options: [.alert, .sound])
            } catch {
                return false
            }
        @unknown default:
            return false
        }
    }

    /// 重排全部生日通知。只清理 `birthday.` 前缀的请求，不动其他来源。
    static func reschedule(items: [Birthday], enabled: Bool) async {
        let center = UNUserNotificationCenter.current()

        let pending = await center.pendingNotificationRequests()
        let stale = pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
        if !stale.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: stale)
        }

        guard enabled, !items.isEmpty else { return }
        guard await requestAuthorization() else { return }

        for item in items {
            await schedule(item, center: center)
        }
    }

    private static func schedule(_ birthday: Birthday, center: UNUserNotificationCenter) async {
        let calendar = Calendar.current
        var slot = 0
        var seenFireDays = Set<Date>()

        // 阳历、农历生日往往不是同一天，两个历法各自排；
        // 万一撞在同一天，只提醒一次，不重复打扰
        for kind in BirthdayCalendarType.allCases {
            var cursor = Date.now

            // 每个历法排未来两次：足够覆盖一整年，下次启动会再续
            for _ in 0..<2 {
                guard let occurrence = birthday.nextOccurrence(of: kind, after: cursor) else { break }

                let fireDate = reminderDate(for: occurrence, birthday: birthday)
                if fireDate > .now {
                    let fireDay = calendar.startOfDay(for: fireDate)
                    if seenFireDays.insert(fireDay).inserted {
                        let components = calendar.dateComponents(
                            [.year, .month, .day, .hour, .minute],
                            from: fireDate
                        )

                        let content = UNMutableNotificationContent()
                        content.title = "\(birthday.name) 的生日"
                        content.body = bodyText(
                            birthday: birthday,
                            occurrence: occurrence,
                            fireDate: fireDate,
                            kind: kind
                        )
                        content.sound = .default

                        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
                        let request = UNNotificationRequest(
                            identifier: "\(prefix)\(birthday.id.uuidString).\(slot)",
                            content: content,
                            trigger: trigger
                        )
                        slot += 1

                        try? await center.add(request)
                    }
                }

                // 往后挪一天，避免下一轮又算到同一次
                cursor = occurrence.addingTimeInterval(86400)
            }
        }
    }

    /// 生日当天 0 点往前推 `advanceDays` 天，再落到设定的时刻。
    ///
    /// 生日临近时「提前 7 天」会落到过去，那样整条通知会被跳过、当天什么都收不到，
    /// 所以提前量按剩余天数夹一下，最晚退到生日当天。
    private static func reminderDate(for occurrence: Date, birthday: Birthday) -> Date {
        let calendar = Calendar.current
        let daysUntil = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: .now),
            to: calendar.startOfDay(for: occurrence)
        ).day
        let advance = birthday.clampedAdvanceDays(daysUntil: daysUntil)
        let base = calendar.date(byAdding: .day, value: -advance, to: occurrence) ?? occurrence

        var components = calendar.dateComponents([.year, .month, .day], from: base)
        components.hour = birthday.hour
        components.minute = birthday.minute

        return calendar.date(from: components) ?? base
    }

    private static func bodyText(
        birthday: Birthday,
        occurrence: Date,
        fireDate: Date,
        kind: BirthdayCalendarType
    ) -> String {
        let calendar = Calendar.current
        let from = calendar.startOfDay(for: fireDate)
        let to = calendar.startOfDay(for: occurrence)
        let days = calendar.dateComponents([.day], from: from, to: to).day ?? 0

        let dateText = BirthdayDate.monthDay(occurrence)
        let label = kind == .solar ? "阳历" : "农历"
        if days <= 0 {
            return "今天生日（\(label) \(dateText)），记得说一声"
        }
        return "还有 \(days) 天（\(label) \(dateText)）"
    }
}
