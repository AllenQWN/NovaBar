import Foundation
import SwiftUI

/// 运动同步的全部状态。
///
/// 设计上只有「手动触发」一条路：没有定时器、没有后台任务，
/// 用户不点检测就什么都不会发生。这样既省电，也不会在凭证过期后
/// 悄悄失败好几天没人知道。
@MainActor
final class SportsSyncStore: ObservableObject {
    static let shared = SportsSyncStore()

    enum Phase: Equatable {
        case idle
        case detecting
        case detected
        case syncing(current: Int, total: Int, title: String)
        case finished
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var pending: [PendingRide] = []
    @Published private(set) var lastCheckedAt: Date?
    @Published private(set) var totalSynced: Int = 0
    @Published private(set) var lastSyncedAt: Date?
    @Published private(set) var myWhooshConnected = false
    /// 正在上传的那一条，用来在清单里单独显示「上传中」
    @Published private(set) var syncingID: String?
    @Published private(set) var corosConnected = false

    /// 检测范围。范围越大检测越慢，首次可以调大一次把历史补齐。
    @Published var rangeDays: Int = 30 {
        didSet { defaults.set(rangeDays, forKey: Keys.rangeDays) }
    }

    /// 关掉之后跑步、划船也会一起列出来
    @Published var rideOnly: Bool = true {
        didSet { defaults.set(rideOnly, forKey: Keys.rideOnly) }
    }

    private enum Keys {
        static let rangeDays = "sports.rangeDays"
        static let rideOnly = "sports.rideOnly"
        static let synced = "sports.syncedFingerprints"
        static let totalSynced = "sports.totalSynced"
        static let lastSyncedAt = "sports.lastSyncedAt"
    }

    private let defaults = UserDefaults.standard
    private var syncedList: [String] = []
    private var workTask: Task<Void, Never>?
    private var cancelRequested = false

    private init() {
        rangeDays = defaults.object(forKey: Keys.rangeDays) as? Int ?? 30
        rideOnly = defaults.object(forKey: Keys.rideOnly) as? Bool ?? true
        totalSynced = defaults.integer(forKey: Keys.totalSynced)
        lastSyncedAt = defaults.object(forKey: Keys.lastSyncedAt) as? Date
        syncedList = defaults.stringArray(forKey: Keys.synced) ?? []
        refreshConnections()
    }

    // MARK: 派生状态

    var isBusy: Bool { workTask != nil }

    var selectedCount: Int {
        pending.filter { $0.isSelected && $0.failure == nil }.count
    }

    var allSelected: Bool {
        let selectable = pending.filter { $0.failure == nil }
        return !selectable.isEmpty && selectable.allSatisfy(\.isSelected)
    }

    var canSync: Bool {
        !isBusy && selectedCount > 0 && myWhooshConnected && corosConnected
    }

    // MARK: 账号

    func refreshConnections() {
        myWhooshConnected = SportsCredentials.hasAccount(.myWhoosh)
        corosConnected = SportsCredentials.hasAccount(.coros)
    }

    func isConnected(_ kind: SportsAccountKind) -> Bool {
        switch kind {
        case .myWhoosh: return myWhooshConnected
        case .coros: return corosConnected
        }
    }

    /// 网页登录成功后清掉旧结果，避免拿过期的清单去同步
    func clearPendingAfterConnect() {
        phase = .idle
        pending = []
    }

    func disconnect(_ kind: SportsAccountKind) {
        SportsCredentials.delete(for: kind)
        refreshConnections()
        phase = .idle
        pending = []
    }

    private func myWhooshSession() async throws -> MyWhooshSession {
        if let session = SportsCredentials.loadMyWhooshSession() { return session }
        guard let email = SportsCredentials.loadEmail(.myWhoosh),
              let password = SportsCredentials.loadPassword(.myWhoosh)
        else { throw SportsError.notConnected("MyWhoosh") }
        let session = try await MyWhooshClient.login(email: email, password: password)
        SportsCredentials.saveMyWhooshSession(session)
        return session
    }

    private func corosSession() async throws -> CorosSession {
        if let session = SportsCredentials.loadCorosSession() { return session }
        guard let email = SportsCredentials.loadEmail(.coros),
              let password = SportsCredentials.loadPassword(.coros)
        else { throw SportsError.notConnected("高驰") }
        let session = try await CorosClient.login(email: email, password: password)
        SportsCredentials.saveCorosSession(session)
        return session
    }

    // MARK: 检测

    func detect() {
        guard workTask == nil else { return }
        phase = .detecting
        pending = []
        workTask = Task { [weak self] in
            guard let self else { return }
            await self.performDetect()
            self.workTask = nil
        }
    }

    private func performDetect() async {
        do {
            guard myWhooshConnected else {
                throw SportsError.notConnected("MyWhoosh")
            }
            let since = Calendar.current.date(byAdding: .day, value: -rangeDays, to: Date())
                ?? Date().addingTimeInterval(-Double(rangeDays) * 86400)

            var activities: [RideActivity]
            do {
                let session = try await myWhooshSession()
                activities = try await MyWhooshClient.fetchActivities(session: session, since: since)
            } catch {
                // 存着的 token 可能过期了，清掉后用密码重登一次再试
                SportsCredentials.clearSession(.myWhoosh)
                let session = try await myWhooshSession()
                activities = try await MyWhooshClient.fetchActivities(session: session, since: since)
            }

            let synced = Set(syncedList)
            let fresh = activities.filter { activity in
                guard !synced.contains(activity.id) else { return false }
                return rideOnly ? activity.isRide : true
            }

            pending = fresh.map { PendingRide(activity: $0) }
            lastCheckedAt = Date()
            phase = fresh.isEmpty ? .finished : .detected
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    // MARK: 勾选

    func toggle(_ id: String) {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return }
        guard pending[index].failure == nil else { return }
        pending[index].isSelected.toggle()
    }

    func toggleAll() {
        let target = !allSelected
        for index in pending.indices where pending[index].failure == nil {
            pending[index].isSelected = target
        }
    }

    // MARK: 同步

    func syncSelected() {
        startSync(pending.filter { $0.isSelected && $0.failure == nil })
    }

    /// 单条重试：只传这一条，不碰其它勾选
    func retry(_ id: String) {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return }
        pending[index].failure = nil
        pending[index].isSelected = false
        startSync([pending[index]])
    }

    func cancelSync() {
        cancelRequested = true
    }

    private func startSync(_ targets: [PendingRide]) {
        guard workTask == nil, !targets.isEmpty else { return }
        cancelRequested = false
        workTask = Task { [weak self] in
            guard let self else { return }
            await self.performSync(targets)
            self.workTask = nil
        }
    }

    private func performSync(_ targets: [PendingRide]) async {
        var myWhoosh: MyWhooshSession
        var coros: CorosSession
        do {
            myWhoosh = try await myWhooshSession()
            coros = try await corosSession()
        } catch {
            phase = .failed(error.localizedDescription)
            return
        }

        let total = targets.count
        for (index, item) in targets.enumerated() {
            if cancelRequested { break }
            syncingID = item.id
            phase = .syncing(current: index + 1, total: total, title: item.activity.title)
            do {
                let data = try await MyWhooshClient.downloadFIT(item.activity, session: myWhoosh)
                let filename = "\(item.activity.dateText.replacingOccurrences(of: "-", with: ""))-\(index + 1).fit"
                _ = try await CorosClient.upload(data, filename: filename, session: coros)
                markSynced(item.activity)
                pending.removeAll { $0.id == item.id }
            } catch {
                if let position = pending.firstIndex(where: { $0.id == item.id }) {
                    pending[position].failure = error.localizedDescription
                    pending[position].isSelected = false
                }
                // 高驰 token 过期：清掉会话，下一条开始前会重新登录
                if case SportsError.http(let code, _) = error, code == 401 || code == 403 {
                    SportsCredentials.clearSession(.coros)
                    if let fresh = try? await corosSession() { coros = fresh }
                }
            }
        }

        syncingID = nil
        if cancelRequested {
            cancelRequested = false
            phase = .detected
        } else {
            phase = pending.isEmpty ? .finished : .detected
        }
    }

    private func markSynced(_ activity: RideActivity) {
        syncedList.append(activity.id)
        // 只留最近 800 条，够覆盖任何合理的检测范围
        if syncedList.count > 800 {
            syncedList.removeFirst(syncedList.count - 800)
        }
        defaults.set(syncedList, forKey: Keys.synced)

        totalSynced += 1
        lastSyncedAt = Date()
        defaults.set(totalSynced, forKey: Keys.totalSynced)
        defaults.set(lastSyncedAt, forKey: Keys.lastSyncedAt)
    }

    // MARK: 文案

    var lastSyncedText: String {
        guard let lastSyncedAt else { return "还没同步过" }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .short
        return "上次 \(formatter.localizedString(for: lastSyncedAt, relativeTo: Date()))"
    }
}
