import Foundation

/// MyWhoosh 的登录态。
struct MyWhooshSession: Codable, Equatable {
    var accessToken: String
    var whooshId: String
    /// 网页登录时抓到的 Cookie，调活动接口要一起带上。
    var cookie: String = ""
}

/// MyWhoosh 的读取端。
///
/// 网页版（event.mywhoosh.com）的接口，从站点前端包里逆出来的：
/// - 活动列表 `POST service14.mywhoosh.com/v2/rider/profile/activities`
/// - FIT 下载 `POST service14.mywhoosh.com/v2/rider/profile/download-activity-file`
///
/// 两个接口的请求体都要按 CryptoJS 的格式做 AES 加密（口令写死在前端里），
/// 响应体本身是明文 JSON。鉴权靠网页登录带过来的 Cookie 和 Bearer Token。
enum MyWhooshClient {
    private static let loginURL = URL(string: "https://services.mywhoosh.com/http-service/api/login")!
    private static let activitiesURL = URL(string: "https://service14.mywhoosh.com/v2/rider/profile/activities")!
    private static let downloadURL = URL(string: "https://service14.mywhoosh.com/v2/rider/profile/download-activity-file")!
    /// 网页前端里写死的 AES 口令，请求体必须按这个格式加密，否则服务端解不出来
    private static let payloadKey = "D9436E508087E863"
    private static let userAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Safari/605.1.15"

    // MARK: - 登录

    /// App 自己的登录接口。网页登录走不通时的兜底，也会在 Cookie 过期后用来换新 token。
    static func login(email: String, password: String) async throws -> MyWhooshSession {
        let account = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !account.isEmpty else {
            throw SportsError.badData("请填写 MyWhoosh 账号邮箱")
        }
        guard !password.isEmpty else {
            throw SportsError.badData("请填写 MyWhoosh 密码")
        }

        var request = URLRequest(url: loginURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("mywhoosh-mcp-server/1.0.0", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "Username": account,
            "Password": password,
            "Platform": "Android",
            "Action": 1001,
            "CorrelationId": UUID().uuidString,
            "DeviceId": UUID().uuidString,
            "Authorization": "",
        ])

        let (data, response) = try await fetch(request, label: "MyWhoosh 登录")
        guard let http = response as? HTTPURLResponse else {
            throw SportsError.network("MyWhoosh 登录没有返回响应")
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            let snippet = String(data: data.prefix(140), encoding: .utf8) ?? ""
            throw SportsError.http(code: http.statusCode, body: snippet)
        }

        let success = (json["Success"] as? Bool) ?? ((json["Success"] as? Int) == 1)
        guard success else {
            let message = (json["Message"] as? String) ?? "账号或密码不正确"
            throw SportsError.badData("MyWhoosh 登录失败：\(message)")
        }
        guard let token = json["AccessToken"] as? String, !token.isEmpty else {
            throw SportsError.badData("MyWhoosh 登录成功但没拿到 AccessToken")
        }

        let whooshId = (json["WhooshId"] as? String)
            ?? (json["WhooshId"] as? Int).map(String.init)
            ?? ""

        return MyWhooshSession(
            accessToken: token,
            whooshId: whooshId,
            cookie: cookies(from: http))
    }

    private static func cookies(from response: HTTPURLResponse) -> String {
        let headerFields = response.allHeaderFields
        var pairs: [String] = []
        for (key, value) in headerFields {
            guard let name = key as? String,
                  name.lowercased() == "set-cookie",
                  let raw = value as? String
            else { continue }
            // 一个 Set-Cookie 头里可能塞了多个 cookie，按逗号切要小心 Expires 里的逗号。
            for chunk in raw.components(separatedBy: ", ") {
                let first = chunk.components(separatedBy: ";").first ?? ""
                let trimmed = first.trimmingCharacters(in: .whitespaces)
                if trimmed.contains("="), !trimmed.lowercased().hasPrefix("expires") {
                    pairs.append(trimmed)
                }
            }
        }
        return pairs.joined(separator: "; ")
    }

    // MARK: - 读取

    /// 翻页拉活动列表，拉到比 `since` 更早的记录就停。
    static func fetchActivities(session: MyWhooshSession, since: Date) async throws -> [RideActivity] {
        var collected: [RideActivity] = []
        var page = 1
        var totalPages = 1

        while page <= totalPages && page <= 20 {
            let result = try await requestActivities(page: page, session: session)
            totalPages = max(result.totalPages, 1)

            for item in result.items {
                guard let activity = makeActivity(from: item) else { continue }
                if activity.start >= since {
                    collected.append(activity)
                }
            }

            // 这一页最老的记录已经早于起始时间，后面的不用再拉
            let oldest = result.items.compactMap { parseDate($0["date"]) }.min()
            if let oldest, oldest < since { break }
            if result.items.isEmpty { break }

            page += 1
        }

        // 同一条活动可能跨页重复出现，按 fileID 去重后按时间倒序
        var seen = Set<String>()
        return collected
            .filter { seen.insert($0.fileID).inserted }
            .sorted { $0.start > $1.start }
    }

    private struct ActivityPage {
        var items: [[String: Any]]
        var currentPage: Int
        var totalPages: Int
    }

    private static func requestActivities(page: Int, session: MyWhooshSession) async throws -> ActivityPage {
        let payload: [String: Any] = ["type": "", "page": page, "sortDate": "DESC"]
        let (data, _) = try await postCipher(
            to: activitiesURL,
            payload: payload,
            session: session,
            referer: "https://event.mywhoosh.com/user/activities",
            label: "读取 MyWhoosh 活动列表")

        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SportsError.badData("MyWhoosh 活动列表返回的不是 JSON：\(String(data: data.prefix(160), encoding: .utf8) ?? "")")
        }

        // 实际结构是 {"code":200,"data":{"results":[...],"currentPage":1,"totalPages":5}}
        // 也兼容 data 直接是数组的老形状
        let container = root["data"] as? [String: Any]
        let items = (container?["results"] as? [[String: Any]])
            ?? (root["data"] as? [[String: Any]])
            ?? []
        return ActivityPage(
            items: items,
            currentPage: (container?["currentPage"] as? Int) ?? (root["currentPage"] as? Int) ?? page,
            totalPages: (container?["totalPages"] as? Int) ?? (root["totalPages"] as? Int) ?? 1)
    }

    /// 加密请求体并发送。
    ///
    /// 前端用 axios 直接把密文字符串当 body 发（不带引号，Content-Type 落到 text/plain）；
    /// 有些网关则按 JSON 字符串收。两种都试一次，只有「请求体格式不对」才换下一种，
    /// 免得因为一个 Content-Type 卡住整条链路。
    private static func postCipher(
        to url: URL,
        payload: [String: Any],
        session: MyWhooshSession,
        referer: String,
        label: String
    ) async throws -> (Data, HTTPURLResponse) {
        let plain = String(decoding: try JSONSerialization.data(withJSONObject: payload), as: UTF8.self)
        guard let cipher = SportsCrypto.cryptoJSAES(plain, passphrase: payloadKey) else {
            throw SportsError.badData("\(label)请求加密失败")
        }

        let attempts: [(body: Data, contentType: String)] = [
            (Data(cipher.utf8), "text/plain;charset=UTF-8"),
            (Data("\"\(cipher)\"".utf8), "application/json"),
        ]

        var lastError: Error = SportsError.badData("\(label)没有拿到响应")
        for attempt in attempts {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 25
            applyHeaders(to: &request, session: session, referer: referer, contentType: attempt.contentType)
            request.httpBody = attempt.body

            let (data, response) = try await fetch(request, label: label)
            guard let http = response as? HTTPURLResponse else {
                throw SportsError.network("\(label)没有返回响应")
            }
            if http.statusCode == 401 || http.statusCode == 403 {
                throw SportsError.http(code: http.statusCode, body: "MyWhoosh 登录态已过期，重新登录一次")
            }
            if http.statusCode == 200 {
                return (data, http)
            }
            lastError = SportsError.http(
                code: http.statusCode,
                body: String(data: data.prefix(200), encoding: .utf8) ?? "")
            if ![400, 415, 422].contains(http.statusCode) { break }
        }
        throw lastError
    }

    private static func applyHeaders(
        to request: inout URLRequest,
        session: MyWhooshSession,
        referer: String,
        contentType: String
    ) {
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        request.setValue("https://event.mywhoosh.com", forHTTPHeaderField: "Origin")
        request.setValue(referer, forHTTPHeaderField: "Referer")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if !session.accessToken.isEmpty {
            request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        }
        if !session.cookie.isEmpty {
            request.setValue(session.cookie, forHTTPHeaderField: "Cookie")
        }
    }

    private static func makeActivity(from item: [String: Any]) -> RideActivity? {
        let fileID = (item["activityFileId"] as? String)
            ?? (item["fileId"] as? String)
            ?? (item["id"] as? String)
        guard let fileID, !fileID.isEmpty else { return nil }
        guard let start = parseDate(item["date"]) else { return nil }

        let rawTitle = (item["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let route = (item["routeName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let title: String
        if let rawTitle, !rawTitle.isEmpty {
            title = rawTitle
        } else if let route, !route.isEmpty {
            title = route
        } else {
            title = "MyWhoosh 骑行"
        }

        let kind = ((item["type"] as? String) ?? "").lowercased()
        let isRide = !(kind.contains("run") || kind.contains("walk") || kind.contains("row") || kind.contains("swim"))

        return RideActivity(
            fileID: fileID,
            title: title,
            start: start,
            duration: parseDuration(item["rideDuration"]),
            distanceMeters: parseDistance(item["distance"]),
            isRide: isRide)
    }

    private static func parseDuration(_ value: Any?) -> TimeInterval {
        if let seconds = value as? Double, seconds > 0 { return seconds }
        if let seconds = value as? Int, seconds > 0 { return Double(seconds) }
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespaces), !text.isEmpty else {
            return 0
        }
        // 实际值是 "00:44:55.000"，秒带毫秒，得按小数解
        let parts = text.split(separator: ":").map { Double($0) ?? 0 }
        switch parts.count {
        case 3: return parts[0] * 3600 + parts[1] * 60 + parts[2]
        case 2: return parts[0] * 60 + parts[1]
        default: return parts.first ?? 0
        }
    }

    private static func parseDistance(_ value: Any?) -> Double {
        let kilometers: Double
        if let number = value as? Double {
            kilometers = number
        } else if let number = value as? Int {
            kilometers = Double(number)
        } else if let text = value as? String, let number = Double(text) {
            kilometers = number
        } else {
            return 0
        }
        return kilometers * 1000
    }

    private static func parseDate(_ value: Any?) -> Date? {
        if let text = value as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.timeZone = TimeZone(identifier: "UTC")
                for pattern in [
                    "yyyy-MM-dd'T'HH:mm:ss.SSSSSSXXXXX",
                    "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX",
                    "yyyy-MM-dd'T'HH:mm:ssXXXXX",
                    "yyyy-MM-dd HH:mm:ss",
                    "yyyy-MM-dd",
                ] {
                    formatter.dateFormat = pattern
                    if let date = formatter.date(from: trimmed) { return date }
                }
                let iso = ISO8601DateFormatter()
                iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                if let date = iso.date(from: trimmed) { return date }
                iso.formatOptions = [.withInternetDateTime]
                if let date = iso.date(from: trimmed) { return date }
            }
        }
        if let seconds = value as? Double {
            return Date(timeIntervalSince1970: seconds > 1e12 ? seconds / 1000 : seconds)
        }
        if let seconds = value as? Int {
            let raw = Double(seconds)
            return Date(timeIntervalSince1970: raw > 1e12 ? raw / 1000 : raw)
        }
        return nil
    }

    // MARK: - 下载

    /// 先用 fileID 换一个临时下载地址，再把 FIT 拉下来。
    static func downloadFIT(_ activity: RideActivity, session: MyWhooshSession) async throws -> Data {
        let payload: [String: Any] = ["fileId": activity.fileID]
        let (data, _) = try await postCipher(
            to: downloadURL,
            payload: payload,
            session: session,
            referer: "https://event.mywhoosh.com/user/activities",
            label: "获取 FIT 下载地址")

        guard let link = extractLink(from: data), let url = URL(string: link) else {
            let snippet = String(data: data.prefix(200), encoding: .utf8) ?? ""
            throw SportsError.badData("MyWhoosh 没返回 FIT 下载地址：\(snippet)")
        }

        var fileRequest = URLRequest(url: url)
        fileRequest.timeoutInterval = 60
        fileRequest.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (file, fileResponse) = try await fetch(fileRequest, label: "下载 FIT 文件")
        guard let fileHTTP = fileResponse as? HTTPURLResponse, fileHTTP.statusCode == 200 else {
            let code = (fileResponse as? HTTPURLResponse)?.statusCode ?? 0
            throw SportsError.http(code: code, body: "FIT 文件下载失败")
        }
        guard file.count > 100 else {
            throw SportsError.badData("下载到的 FIT 文件只有 \(file.count) 字节，可能不是有效文件")
        }
        return file
    }

    /// 下载地址的返回结构换过几次，这几种形状都认一下。
    private static func extractLink(from data: Data) -> String? {
        if let text = String(data: data, encoding: .utf8) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("http") { return trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
        }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let link = root["data"] as? String, link.hasPrefix("http") { return link }
        if let link = root["url"] as? String, link.hasPrefix("http") { return link }
        if let nested = root["data"] as? [String: Any] {
            if let link = nested["data"] as? String, link.hasPrefix("http") { return link }
            if let link = nested["url"] as? String, link.hasPrefix("http") { return link }
        }
        return nil
    }

    // MARK: - 网络

    private static func fetch(_ request: URLRequest, label: String) async throws -> (Data, URLResponse) {
        do {
            return try await URLSession.shared.data(for: request)
        } catch {
            throw SportsError.network("\(label)失败：\(error.localizedDescription)")
        }
    }
}
