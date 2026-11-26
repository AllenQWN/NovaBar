import Foundation

/// 一次 nettop 采样里某个进程的累计收发字节。
struct NetworkProcessSample {
    /// "name.pid"，用来跨采样跟踪同一个进程
    let key: String
    /// 展示名，helper 已归到主 App
    let name: String
    let pid: Int
    let bytesIn: UInt64
    let bytesOut: UInt64
}

/// 调用系统自带的 nettop 取按进程的网络累计值。
///
/// 只做调用和解析，不持有任何状态——差分、窗口和聚合都在 NetworkStore 里，
/// 这样解析逻辑可以单独验证。
enum NetworkMonitor {

    /// 跑一次 nettop 和一次 ps，拿到每个进程的完整名字和累计字节。
    ///
    /// nettop 单次耗时 0.06–0.3 秒，ps 约 10 毫秒，2 秒一次可以接受。
    static func sample() -> [NetworkProcessSample] {
        let entries = runNettop()
        guard !entries.isEmpty else { return [] }

        // nettop 会把名字截断到 15 个字符（Google Chrome Helper (Renderer) → Google Chrome H），
        // COLUMNS 也改不回来，只能拿 pid 去 ps 里换回完整名字
        let full = fullNames(pids: entries.map { $0.pid })

        return entries.map { entry in
            let raw = full[entry.pid] ?? entry.name
            return NetworkProcessSample(
                key: "\(raw.lowercased()).\(entry.pid)",
                name: displayName(for: raw),
                pid: entry.pid,
                bytesIn: entry.bytesIn,
                bytesOut: entry.bytesOut)
        }
    }

    // MARK: nettop

    /// `^\s*\S+\s+(name.pid)\s+(bytes_in)\s+(bytes_out)`
    ///
    /// 不能按空白切分：进程名本身带空格（`Coze Helper.97936`、`Slack Helper.6030`），
    /// 切完会把字节数挤到错误的下标上。名字段的 `.*` 用贪婪匹配，正好停在最后一个
    /// `.数字`，所以 `com.netskope.cl.582` 这种带点的名字也能整段取出。
    private static let lineRegex = try? NSRegularExpression(
        pattern: #"^\s*\S+\s+(.*\.\d+)\s+(\d+)\s+(\d+)"#)

    private struct Entry {
        let name: String
        let pid: Int
        let bytesIn: UInt64
        let bytesOut: UInt64
    }

    /// 跑一次 nettop。
    ///
    /// 用默认列而不是 `-j` 指定列：这台机器的 nettop 收到 `-j` 会直接打帮助、
    /// 不返回数据。默认输出前四列固定是 time / name.pid / bytes_in / bytes_out。
    private static func runNettop() -> [Entry] {
        guard let text = run("/usr/bin/nettop", ["-P", "-x", "-l", "1"]) else { return [] }
        guard let regex = lineRegex else { return [] }

        var result: [Entry] = []
        // 第一行是表头
        for line in text.split(separator: "\n").dropFirst() {
            let string = String(line)
            let full = NSRange(string.startIndex..., in: string)

            guard let match = regex.firstMatch(in: string, range: full),
                  let nameRange = Range(match.range(at: 1), in: string),
                  let inRange = Range(match.range(at: 2), in: string),
                  let outRange = Range(match.range(at: 3), in: string)
            else { continue }

            let token = String(string[nameRange])
            guard let dot = token.lastIndex(of: ".") else { continue }
            guard let pid = Int(token[token.index(after: dot)...]) else { continue }
            guard let bytesIn = UInt64(string[inRange]),
                  let bytesOut = UInt64(string[outRange])
            else { continue }

            // 没跑过网络的进程一律跳过，否则列表里会塞满 0
            guard bytesIn > 0 || bytesOut > 0 else { continue }

            result.append(
                Entry(
                    name: String(token[..<dot]), pid: pid,
                    bytesIn: bytesIn, bytesOut: bytesOut))
        }
        return result
    }

    // MARK: ps

    /// 用 pid 批量换回完整进程名。
    private static func fullNames(pids: [Int]) -> [Int: String] {
        guard !pids.isEmpty else { return [:] }
        let list = pids.map(String.init).joined(separator: ",")
        guard let text = run("/bin/ps", ["-p", list, "-o", "pid=,comm="]) else { return [:] }

        var result: [Int: String] = [:]
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let separator = trimmed.firstIndex(where: { $0 == " " || $0 == "\t" }) else {
                continue
            }
            guard let pid = Int(trimmed[..<separator]) else { continue }

            var path = String(trimmed[trimmed.index(after: separator)...])
                .trimmingCharacters(in: .whitespaces)
            // comm 是完整路径，名字是最后一段
            if let slash = path.lastIndex(of: "/") {
                path = String(path[path.index(after: slash)...])
            }
            guard !path.isEmpty else { continue }
            result[pid] = path
        }
        return result
    }

    private static func run(_ path: String, _ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(data: data, encoding: .utf8)
    }

    // MARK: 命名

    /// 把 helper 进程归到主 App。
    ///
    /// Chrome、Slack、Cursor 都会拆出一堆 `X Helper (Renderer)`，
    /// 不合并的话列表里全是 helper，看不出到底谁在占带宽。
    static func displayName(for raw: String) -> String {
        if let range = raw.range(of: " Helper") {
            return String(raw[..<range.lowerBound])
        }
        return raw
    }
}
