import Foundation

// MARK: - 活动

/// 从 MyWhoosh 读到的一条骑行记录。
struct RideActivity: Identifiable, Equatable {
    /// MyWhoosh 的活动文件 ID，也是「这条同步过没有」的去重依据。
    ///
    /// 高驰侧没有可靠的活动标记，本地只能存一份已同步 ID 来比对。
    /// 用平台的 fileID 比用「时间 + 标题」算指纹稳，活动改名也不会被当成新记录。
    let fileID: String
    let title: String
    let start: Date
    let duration: TimeInterval
    let distanceMeters: Double
    /// 骑行以外的活动（跑步、划船）要不要一起同步，由「只同步骑行」开关决定
    let isRide: Bool

    var id: String { fileID }

    var durationText: String {
        let total = max(0, Int(duration.rounded()))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        if hours > 0 { return String(format: "%d:%02d", hours, minutes) }
        if minutes > 0 { return "\(minutes) 分钟" }
        return "\(total) 秒"
    }

    var dateText: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd"
        return formatter.string(from: start)
    }

    var distanceText: String {
        String(format: "%.1f km", distanceMeters / 1000)
    }
}

/// 清单里的一行。勾选状态、失败原因都挂在这里，不污染活动本身。
struct PendingRide: Identifiable, Equatable {
    let activity: RideActivity
    var isSelected = true
    /// 上传失败的原因。有值时不参与「同步选中」，单条重试。
    var failure: String?

    var id: String { activity.id }
}

// MARK: - 错误

/// 同步链路上的错误。
///
/// 这里刻意把 HTTP 状态码和响应片段带进错误描述：两个平台都没有公开 API，
/// 出问题时用户能直接把这句话贴回来，比「同步失败」四个字有用得多。
enum SportsError: LocalizedError {
    case notConnected(String)
    case http(code: Int, body: String)
    case badData(String)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .notConnected(let what):
            return "\(what) 还没连接，先在「数据管道」里填凭证"
        case .http(let code, let body):
            let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
            let snippet = trimmed.isEmpty ? "（响应体为空）" : String(trimmed.prefix(140))
            return "HTTP \(code)：\(snippet)"
        case .badData(let why):
            return why
        case .network(let why):
            return why
        }
    }
}

// MARK: - 账号

enum SportsAccountKind: String, CaseIterable, Identifiable {
    case myWhoosh
    case coros

    var id: String { rawValue }

    var title: String {
        switch self {
        case .myWhoosh: return "MyWhoosh"
        case .coros: return "高驰 COROS"
        }
    }

    var subtitle: String {
        switch self {
        case .myWhoosh: return "账号密码登录，读取骑行记录"
        case .coros: return "账号密码登录，接收 FIT 文件"
        }
    }

    var badgeLetter: String {
        switch self {
        case .myWhoosh: return "W"
        case .coros: return "C"
        }
    }

    var emailLabel: String {
        switch self {
        case .myWhoosh: return "邮箱"
        case .coros: return "邮箱"
        }
    }

    var emailPlaceholder: String {
        switch self {
        case .myWhoosh: return "name@example.com"
        case .coros: return "name@example.com"
        }
    }

    var loginHint: String {
        switch self {
        case .myWhoosh:
            return "用 MyWhoosh 官网或 App 登录的邮箱和密码。密码只保存在本机钥匙串。"
        case .coros:
            return "用高驰 App 登录的邮箱和密码。密码只保存在本机钥匙串。"
        }
    }
}
