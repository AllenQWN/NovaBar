import Foundation
import Combine

// MARK: - 分类

/// 待办的分类。只有两类，不开放自定义。
enum TodoCategory: String, Codable, CaseIterable {
    case work
    case personal

    var title: String {
        switch self {
        case .work: return "Work"
        case .personal: return "Personal"
        }
    }
}

/// 面板上的筛选状态。`all` 是默认视图。
///
/// 筛选同时决定新任务的归属：筛在 `work` 时加的任务必然进 Work，
/// 所以只有 `all` 视图需要额外的分类选择器。
enum TodoFilter: String {
    case all
    case work
    case personal

    var category: TodoCategory? {
        switch self {
        case .all: return nil
        case .work: return .work
        case .personal: return .personal
        }
    }
}

// MARK: - 数据模型

/// 一条待办。
///
/// 三种状态靠时间戳区分，不引入独立枚举，方便序列化：
/// - `doneAt == nil`                → 未完成
/// - `doneAt != nil, archivedAt == nil` → 已完成（仍在面板显示）
/// - `archivedAt != nil`            → 已归档（面板不显示）
struct TodoItem: Identifiable, Codable, Equatable {
    let id: UUID
    var text: String
    /// 详情描述。面板一行放不下，只在详情弹窗里编辑和查看
    var note: String
    var category: TodoCategory
    var createdAt: Date
    var doneAt: Date?
    var archivedAt: Date?

    init(
        id: UUID = UUID(),
        text: String,
        note: String = "",
        category: TodoCategory = .work,
        createdAt: Date = .now,
        doneAt: Date? = nil,
        archivedAt: Date? = nil
    ) {
        self.id = id
        self.text = text
        self.note = note
        self.category = category
        self.createdAt = createdAt
        self.doneAt = doneAt
        self.archivedAt = archivedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, text, note, category, createdAt, doneAt, archivedAt
    }

    /// 旧数据没有 `category` 字段，缺失时归到 `.work`。
    ///
    /// 用 `decodeIfPresent` 兜底，避免一条历史数据解码失败导致整份列表清空。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        text = try container.decode(String.self, forKey: .text)
        note = try container.decodeIfPresent(String.self, forKey: .note) ?? ""
        category = try container.decodeIfPresent(TodoCategory.self, forKey: .category) ?? .work
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        doneAt = try container.decodeIfPresent(Date.self, forKey: .doneAt)
        archivedAt = try container.decodeIfPresent(Date.self, forKey: .archivedAt)
    }

    var isDone: Bool { doneAt != nil }
    var isArchived: Bool { archivedAt != nil }
}

// MARK: - 存储

/// 待办的本地存储。
///
/// 数据量很小（几十条），直接用 UserDefaults 存 JSON，
/// 不引入 SwiftData / CoreData，也不建文件。
@MainActor
final class TodoStore: ObservableObject {
    /// 面板和详情弹窗是两个独立 scene，必须共用同一份数据，
    /// 否则弹窗里改的东西面板看不见
    static let shared = TodoStore()

    /// 完成满 7 天后归档
    static let archiveAfterDays = 7

    @Published private(set) var items: [TodoItem] = []

    /// 当前筛选。改动即写入 UserDefaults，下次打开面板保持。
    @Published var filter: TodoFilter = .all {
        didSet {
            guard oldValue != filter else { return }
            defaults.set(filter.rawValue, forKey: filterKey)
        }
    }

    /// 「全部」视图下新任务默认归到哪一类，记住上次选择。
    @Published private(set) var lastCategory: TodoCategory = .work

    private let defaults: UserDefaults
    private let storageKey = "novabar.todo.items"
    private let filterKey = "novabar.todo.filter"
    private let lastCategoryKey = "novabar.todo.lastCategory"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
        loadPreferences()
        sweepArchive()
    }

    // MARK: 派生列表

    /// 未完成，新的在上
    var openItems: [TodoItem] {
        items.filter { !$0.isDone }.sorted { $0.createdAt > $1.createdAt }
    }

    /// 未完成 + 当前筛选
    var filteredOpenItems: [TodoItem] {
        guard let category = filter.category else { return openItems }
        return openItems.filter { $0.category == category }
    }

    /// 已完成但未归档，最近完成的在上
    var doneItems: [TodoItem] {
        items
            .filter { $0.isDone && !$0.isArchived }
            .sorted { ($0.doneAt ?? .distantPast) > ($1.doneAt ?? .distantPast) }
    }

    /// 已完成 + 当前筛选
    var filteredDoneItems: [TodoItem] {
        guard let category = filter.category else { return doneItems }
        return doneItems.filter { $0.category == category }
    }

    /// 已归档，最近归档的在上。归档不分分类，不跟随筛选。
    var archivedItems: [TodoItem] {
        items
            .filter { $0.isArchived }
            .sorted { ($0.archivedAt ?? .distantPast) > ($1.archivedAt ?? .distantPast) }
    }

    /// 全部未完成数，用于 tab 角标
    var openCount: Int { openItems.count }

    /// 某一类的未完成数，用于 chip 上的计数
    func openCount(for category: TodoCategory) -> Int {
        items.reduce(0) { partial, item in
            (!item.isDone && item.category == category) ? partial + 1 : partial
        }
    }

    /// 未完成 + 已完成（不含归档），用于「已完成 1 / 4」里的分母
    var activeCount: Int { openCount + doneItems.count }

    // MARK: 操作

    func add(_ text: String, category: TodoCategory) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        items.append(TodoItem(text: trimmed, category: category))
        persist()
    }

    /// 勾选 / 取消勾选。取消时如果原本已归档，也一并拉回未完成。
    func toggle(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        if items[index].isDone {
            items[index].doneAt = nil
            items[index].archivedAt = nil
        } else {
            items[index].doneAt = .now
        }
        persist()
    }

    /// 详情弹窗里的编辑，边改边存。
    ///
    /// 标题留空时保留原值：用户清空输入框是想重写，中途那一瞬间的空值
    /// 不该让任务从列表里消失。
    func update(_ id: UUID, text: String, note: String, category: TodoCategory) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            items[index].text = trimmed
        }
        items[index].note = note
        items[index].category = category
        persist()
    }

    func delete(_ id: UUID) {
        items.removeAll { $0.id == id }
        persist()
    }

    func clearArchive() {
        items.removeAll { $0.isArchived }
        persist()
    }

    func setLastCategory(_ category: TodoCategory) {
        guard lastCategory != category else { return }
        lastCategory = category
        defaults.set(category.rawValue, forKey: lastCategoryKey)
    }

    /// 把完成满 7 天的任务标记为归档。
    ///
    /// 不挂定时器：面板每次打开时调一次即可，成本可以忽略。
    func sweepArchive() {
        let calendar = Calendar.current
        var changed = false

        for index in items.indices {
            guard let doneAt = items[index].doneAt, items[index].archivedAt == nil else { continue }
            guard let due = calendar.date(byAdding: .day, value: Self.archiveAfterDays, to: doneAt) else { continue }
            if Date.now >= due {
                items[index].archivedAt = due
                changed = true
            }
        }

        if changed { persist() }
    }

    // MARK: 持久化

    private func load() {
        guard let data = defaults.data(forKey: storageKey) else { return }
        do {
            items = try JSONDecoder().decode([TodoItem].self, from: data)
        } catch {
            items = []
        }
    }

    private func loadPreferences() {
        if let raw = defaults.string(forKey: filterKey), let stored = TodoFilter(rawValue: raw) {
            filter = stored
        }
        if let raw = defaults.string(forKey: lastCategoryKey), let stored = TodoCategory(rawValue: raw) {
            lastCategory = stored
        }
    }

    private func persist() {
        do {
            let data = try JSONEncoder().encode(items)
            defaults.set(data, forKey: storageKey)
        } catch {
            // 编码失败不阻塞交互，下次操作会再写一次
        }
    }
}

// MARK: - 日期文案

enum TodoDate {
    private static let monthDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M 月 d 日"
        return formatter
    }()

    /// 「刚刚」「昨天」「3 天前」
    static func relativeDay(_ date: Date) -> String {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: date)
        let today = calendar.startOfDay(for: .now)
        let days = calendar.dateComponents([.day], from: start, to: today).day ?? 0

        if days <= 0 { return "刚刚" }
        if days == 1 { return "昨天" }
        return "\(days) 天前"
    }

    /// 「11 月 8 日」
    static func monthDay(_ date: Date) -> String {
        monthDayFormatter.string(from: date)
    }
}
