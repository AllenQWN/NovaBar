import Foundation
import SwiftUI

/// 面板里展示的一个 App（同名进程和 helper 已合并）。
struct NetworkApp: Identifiable {
    let name: String
    var downRate: Double
    var upRate: Double
    var hourIn: UInt64
    var hourOut: UInt64

    var id: String { name }
    var totalRate: Double { downRate + upRate }
    var hourTotal: UInt64 { hourIn + hourOut }
}

/// 按进程采样网络流量，维护速率和最近一小时的滚动用量。
///
/// 系统不提供任何按时间窗口的历史接口（nettop 只给「从进程启动到现在」的累计值），
/// 所以一小时用量只能自己攒：每次采样和上一次做差，把增量写进 30 秒一格、
/// 共 120 格的桶里，超过 60 分钟自动淘汰。
@MainActor
final class NetworkStore: ObservableObject {
    static let shared = NetworkStore()

    /// 面板里按 App 聚合后的结果，按一小时用量降序
    @Published private(set) var apps: [NetworkApp] = []
    @Published private(set) var downRate: Double = 0
    @Published private(set) var upRate: Double = 0
    @Published private(set) var hourTotal: UInt64 = 0
    /// 已经攒了多少分钟的历史，不满 60 时界面要如实显示
    @Published private(set) var minutesCovered: Int = 0
    @Published private(set) var running = false

    /// 桶宽 30 秒，120 格刚好 60 分钟
    private static let bucketWidth: TimeInterval = 30
    private static let windowBuckets = 120

    /// 上一次采样的累计值，键是 "name.pid"
    private var previous: [String: (in: UInt64, out: UInt64, at: Date)] = [:]
    /// 最近一轮的速率，键是 App 名（helper 已合并）
    private var rates: [String: (down: Double, up: Double)] = [:]
    /// 30 秒一格的增量桶，键是时间戳除以桶宽
    private var buckets: [Int: [String: (in: UInt64, out: UInt64)]] = [:]
    private var firstSampleAt: Date?

    private var timer: Timer?
    private var interval: TimeInterval = 30

    private init() {}

    // MARK: 面板要用的切片

    /// 当前有流量的 App，最多三个——面板上半屏只回答「现在谁在跑」
    var topRates: [NetworkApp] {
        Array(
            apps.filter { $0.totalRate > 0 }
                .sorted { $0.totalRate > $1.totalRate }
                .prefix(3))
    }

    /// 一小时用量排行，最多四个
    var topHourly: [NetworkApp] {
        Array(
            apps.filter { $0.hourTotal > 0 }
                .sorted { $0.hourTotal > $1.hourTotal }
                .prefix(4))
    }

    /// 历史还没攒满时，界面要把这件事说出来，而不是显示一个偏小的数字
    var isWarmingUp: Bool { minutesCovered < 60 }

    // MARK: 生命周期

    /// 面板可见时用 2 秒，其余时间 30 秒。重复调用同一间隔是空操作。
    func start(interval: TimeInterval) {
        if running, self.interval == interval { return }
        stop()
        self.interval = interval
        running = true

        tick()

        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        // 面板开着时菜单栏 App 可能处于事件追踪模式，用 .common 才不会停摆
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        running = false
    }

    // MARK: 采样

    private func tick() {
        let now = Date()
        let samples = NetworkMonitor.sample()
        guard !samples.isEmpty else { return }

        if firstSampleAt == nil { firstSampleAt = now }

        // 合盖或卡顿会让两次采样隔很久，那段增量没法归到某个时间点，
        // 整轮只更新基准、不出速率
        let maxGap = max(interval * 3, 90)

        var nextPrevious: [String: (in: UInt64, out: UInt64, at: Date)] = [:]
        var nextRates: [String: (down: Double, up: Double)] = [:]
        var deltas: [String: (in: UInt64, out: UInt64)] = [:]

        for sample in samples {
            nextPrevious[sample.key] = (sample.bytesIn, sample.bytesOut, now)

            // 第一次见到这个进程没有基准，这轮不给速率
            guard let prev = previous[sample.key] else { continue }

            let dt = now.timeIntervalSince(prev.at)
            guard dt > 0.4, dt <= maxGap else { continue }

            // 进程重启后累计值归零，负增量按新值算——重启后这段时间的流量是真实的，
            // 丢掉反而会让用量偏小
            let deltaIn = sample.bytesIn >= prev.in ? sample.bytesIn - prev.in : sample.bytesIn
            let deltaOut = sample.bytesOut >= prev.out ? sample.bytesOut - prev.out : sample.bytesOut
            guard deltaIn > 0 || deltaOut > 0 else { continue }

            var delta = deltas[sample.name] ?? (0, 0)
            delta.in += deltaIn
            delta.out += deltaOut
            deltas[sample.name] = delta

            var rate = nextRates[sample.name] ?? (0, 0)
            rate.down += Double(deltaIn) / dt
            rate.up += Double(deltaOut) / dt
            nextRates[sample.name] = rate
        }

        previous = nextPrevious
        rates = nextRates

        if !deltas.isEmpty {
            let slot = Int(now.timeIntervalSince1970 / Self.bucketWidth)
            var bucket = buckets[slot] ?? [:]
            for (name, delta) in deltas {
                var acc = bucket[name] ?? (0, 0)
                acc.in += delta.in
                acc.out += delta.out
                bucket[name] = acc
            }
            buckets[slot] = bucket
        }

        let oldest = Int(now.timeIntervalSince1970 / Self.bucketWidth) - Self.windowBuckets
        if buckets.contains(where: { $0.key < oldest }) {
            buckets = buckets.filter { $0.key >= oldest }
        }

        publish()
    }

    private func publish() {
        var hourly: [String: (in: UInt64, out: UInt64)] = [:]
        for (_, bucket) in buckets {
            for (name, delta) in bucket {
                var acc = hourly[name] ?? (0, 0)
                acc.in += delta.in
                acc.out += delta.out
                hourly[name] = acc
            }
        }

        var names = Set(rates.keys)
        names.formUnion(hourly.keys)

        var merged: [String: NetworkApp] = [:]
        for name in names {
            let display = Self.systemNames.contains(name) ? "系统进程" : name
            let rate = rates[name] ?? (0, 0)
            let hour = hourly[name] ?? (0, 0)

            var entry = merged[display]
                ?? NetworkApp(name: display, downRate: 0, upRate: 0, hourIn: 0, hourOut: 0)
            entry.downRate += rate.down
            entry.upRate += rate.up
            entry.hourIn += hour.in
            entry.hourOut += hour.out
            merged[display] = entry
        }

        let list = merged.values.filter { $0.totalRate > 0 || $0.hourTotal > 0 }

        apps = list.sorted { $0.hourTotal > $1.hourTotal }
        downRate = list.reduce(0) { $0 + $1.downRate }
        upRate = list.reduce(0) { $0 + $1.upRate }
        hourTotal = list.reduce(0) { $0 + $1.hourTotal }

        if let first = firstSampleAt {
            minutesCovered = min(60, max(0, Int(Date().timeIntervalSince(first) / 60)))
        }
    }

    /// 系统守护进程。混进列表里只会干扰「谁在占带宽」这个判断，
    /// 统一收进一行「系统进程」。
    private static let systemNames: Set<String> = [
        "mDNSResponder", "mDNSResponderHelper", "cloudd", "apsd", "nsurlsessiond",
        "bird", "rapportd", "sharingd", "identityservicesd", "symptomsd",
        "wifid", "airportd", "netbiosd", "syslogd", "configd", "trustd",
        "nehelper", "kernel_task", "launchd", "UserEventAgent", "powerd",
        "nsurlstoraged", "softwareupdated", "assistantd", "remindd", "chronod",
        "com.apple.WebKit.Networking", "com.apple.WebKit.GPU",
    ]
}
