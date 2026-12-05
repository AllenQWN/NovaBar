import Foundation

/// 高驰账号所在区。登录接口会返回 regionId，之后的 API 域名和对象存储都跟着它走。
enum CorosRegion: String, Codable, CaseIterable, Identifiable {
    case cn
    case en
    case eu

    var id: String { rawValue }

    var baseURL: String {
        switch self {
        case .cn: return "https://teamcnapi.coros.com"
        case .en: return "https://teamapi.coros.com"
        case .eu: return "https://teameuapi.coros.com"
        }
    }

    var storageBucket: String {
        switch self {
        case .cn: return "coros-oss"
        case .en: return "coros-s3"
        case .eu: return "eu-coros"
        }
    }

    /// 对象存储厂商：国内是阿里云 OSS，国外是 AWS S3。
    var storageService: String {
        self == .cn ? "aliyun" : "aws"
    }

    var storageEndpoint: String {
        switch self {
        case .cn: return "https://oss-cn-beijing.aliyuncs.com"
        case .en: return "https://s3.us-west-1.amazonaws.com"
        case .eu: return "https://s3.eu-central-1.amazonaws.com"
        }
    }

    var awsRegion: String? {
        switch self {
        case .cn: return nil
        case .en: return "us-west-1"
        case .eu: return "eu-central-1"
        }
    }

    var stsSign: String {
        switch self {
        case .cn: return "9AD4AA35AAFEE6BB1E847A76848D58DF"
        case .en: return "E34EF0E34A498A54A9C3EAEFC12B7CAF"
        case .eu: return "877571111A1EE5316E4B590103D4B5B3"
        }
    }

    var displayName: String {
        switch self {
        case .cn: return "中国区"
        case .en: return "国际区"
        case .eu: return "欧洲区"
        }
    }

    static func from(regionId: Int) -> CorosRegion? {
        switch regionId {
        case 1: return .en
        case 2: return .cn
        case 3: return .eu
        default: return nil
        }
    }
}

/// 登录成功后长期保存的东西。密码不留在里面，只在登录那一刻用。
struct CorosSession: Codable, Equatable {
    var accessToken: String
    var userId: String
    var region: CorosRegion
    /// 网页登录抓到的 Cookie。上传凭证走 t.coros.com 的同源代理，只认 Cookie。
    var cookie: String

    var regionName: String { region.displayName }

    init(accessToken: String, userId: String, region: CorosRegion, cookie: String = "") {
        self.accessToken = accessToken
        self.userId = userId
        self.region = region
        self.cookie = cookie
    }

    // 早期版本存的会话里没有 cookie 字段，解码时补空串，不能让它整个解不出来
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        accessToken = try container.decode(String.self, forKey: .accessToken)
        userId = try container.decode(String.self, forKey: .userId)
        region = try container.decode(CorosRegion.self, forKey: .region)
        cookie = try container.decodeIfPresent(String.self, forKey: .cookie) ?? ""
    }
}

enum CorosClient {

    private static let stsAppId = "1660188068672619112"
    private static let stsSalt = "9y78gpoERW4lBNYL"

    // MARK: - 登录

    /// 用邮箱密码登录，返回可复用的会话。
    ///
    /// 官方网页登录也是这套：`account/login` 收 `accountType: 2` + `md5(密码)`。
    /// 先打中国区，因为 regionId 是登录响应里带回来的，国际区账号在哪个域名能登进去不确定，
    /// 中国区失败就依次试国际区和欧洲区。
    static func login(email: String, password: String) async throws -> CorosSession {
        let account = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !account.isEmpty else {
            throw SportsError.badData("请填写高驰账号邮箱")
        }
        guard !password.isEmpty else {
            throw SportsError.badData("请填写高驰密码")
        }

        var lastError: Error?
        for region in [CorosRegion.cn, .en, .eu] {
            do {
                let token = try await requestLogin(account: account, password: password, host: region)
                let resolved = try await resolveRegion(regionId: token.regionId, fallback: region)
                let userId = try await fetchUserId(token: token.value, region: resolved)
                return CorosSession(accessToken: token.value, userId: userId, region: resolved)
            } catch let error as SportsError {
                // 密码错误这类问题换域名也没用，直接抛出去。
                if case .badData = error, lastError == nil, region == .cn {
                    lastError = error
                } else {
                    lastError = error
                }
            } catch {
                lastError = error
            }
        }
        throw lastError ?? SportsError.badData("高驰登录失败，请检查账号密码")
    }

    private static func requestLogin(
        account: String,
        password: String,
        host: CorosRegion
    ) async throws -> (value: String, regionId: Int?) {
        let url = URL(string: host.baseURL + "/account/login")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 20
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "account": account,
            "accountType": 2,
            "pwd": SportsCrypto.md5Hex(password),
        ])

        let (data, response) = try await send(request, label: "高驰登录")
        guard let http = response as? HTTPURLResponse else {
            throw SportsError.network("高驰登录没有返回响应")
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SportsError.badData("高驰登录返回了无法解析的内容（HTTP \(http.statusCode)）")
        }

        let result = json["result"] as? String
        guard result == "0000" else {
            let message = (json["message"] as? String)
                ?? (json["msg"] as? String)
                ?? "result=\(result ?? "nil")"
            throw SportsError.badData("高驰登录失败：\(message)")
        }
        guard let payload = json["data"] as? [String: Any],
              let token = payload["accessToken"] as? String,
              !token.isEmpty
        else {
            throw SportsError.badData("高驰登录成功但没拿到 accessToken")
        }

        let regionId: Int?
        if let value = payload["regionId"] as? Int {
            regionId = value
        } else if let text = payload["regionId"] as? String {
            regionId = Int(text)
        } else {
            regionId = nil
        }
        return (token, regionId)
    }

    private static func resolveRegion(regionId: Int?, fallback: CorosRegion) async throws -> CorosRegion {
        guard let regionId, let region = CorosRegion.from(regionId: regionId) else { return fallback }
        return region
    }

    static func fetchUserId(token: String, region: CorosRegion) async throws -> String {
        let url = URL(string: region.baseURL + "/account/query")!
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(token, forHTTPHeaderField: "accessToken")
        request.timeoutInterval = 20

        let (data, _) = try await send(request, label: "读取高驰账号")
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SportsError.badData("读取高驰账号信息失败")
        }
        guard (json["result"] as? String) == "0000",
              let payload = json["data"] as? [String: Any]
        else {
            throw SportsError.badData("读取高驰账号信息失败，登录态可能已失效")
        }
        let userId = (payload["userId"] as? String)
            ?? (payload["userId"] as? Int).map(String.init)
            ?? ""
        guard !userId.isEmpty else {
            throw SportsError.badData("高驰账号里没有 userId")
        }
        return userId
    }

    // MARK: - 上传

    /// 把 FIT 传到高驰。
    ///
    /// 不是直接 POST 文件：先把 FIT 打成 zip 传到对象存储，再调导入接口告诉它文件在哪。
    @discardableResult
    static func upload(_ fit: Data, filename: String, session: CorosSession) async throws -> String {
        guard fit.count > 12 else {
            throw SportsError.badData("FIT 文件是空的，可能是下载失败")
        }

        let md5 = SportsCrypto.md5Hex(fit)
        let entryName = "\(md5)/\(filename)"
        let zip = ZipPacker.singleFile(fit, entryName: entryName)
        let remoteKey = "fit_zip/\(session.userId)/\(md5).zip"
        let region = session.region

        let credentials = try await fetchStsCredentials(region: region, cookie: session.cookie)
        try await putObject(
            zip,
            key: remoteKey,
            credentials: credentials,
            region: region
        )

        let timezone = TimeZone.current.secondsFromGMT() / 900
        let payload: [String: Any] = [
            "source": 1,
            "timezone": timezone,
            "bucket": region.storageBucket,
            "md5": md5,
            "size": zip.count,
            "object": remoteKey,
            "serviceName": region.storageService,
            "oriFileName": filename,
        ]

        let boundary = "----NovaBar\(UUID().uuidString)"
        var body = Data()
        body.append("--\(boundary)\r\n")
        body.append("Content-Disposition: form-data; name=\"jsonParameter\"\r\n\r\n")
        body.append(try JSONSerialization.data(withJSONObject: payload))
        body.append("\r\n--\(boundary)--\r\n")

        let url = URL(string: region.baseURL + "/activity/fit/import")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue(session.accessToken, forHTTPHeaderField: "AccessToken")
        request.timeoutInterval = 60
        request.httpBody = body

        let (data, response) = try await send(request, label: "高驰导入")
        guard let http = response as? HTTPURLResponse else {
            throw SportsError.network("高驰导入没有返回响应")
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            let snippet = String(data: data.prefix(140), encoding: .utf8) ?? ""
            throw SportsError.http(code: http.statusCode, body: snippet)
        }
        guard (json["result"] as? String) == "0000" else {
            let message = (json["message"] as? String)
                ?? (json["msg"] as? String)
                ?? "result=\(json["result"] as? String ?? "nil")"
            throw SportsError.badData("高驰拒绝导入：\(message)")
        }

        let info = json["data"] as? [String: Any] ?? [:]
        let importId = (info["idString"] as? String)
            ?? (info["id"] as? Int).map(String.init)
            ?? ""
        let status = (info["status"] as? Int) ?? 0
        if status == 2 {
            return importId
        }
        // status 1 表示已受理、后台还在解析，这种情况也算提交成功。
        return importId.isEmpty ? "queued" : importId
    }

    // MARK: - 对象存储

    private struct StsCredentials {
        var accessKeyId: String
        var secretAccessKey: String
        var securityToken: String
    }

    private static func fetchStsCredentials(region: CorosRegion, cookie: String) async throws -> StsCredentials {
        // 新版网页上传走同源代理，路径里没有签名参数，靠登录 Cookie 鉴权。
        // 老版直接拼 faq.coros.com/openapi/oss/sts 的地址已经下线（返回 404）。
        let url = URL(string: "https://t.coros.com/api/proxy/oss/sts")!
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        request.setValue("https://t.coros.com/", forHTTPHeaderField: "Referer")
        if !cookie.isEmpty {
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }

        let (data, response) = try await send(request, label: "获取上传凭证")
        if let http = response as? HTTPURLResponse, http.statusCode == 401 {
            throw SportsError.badData("高驰登录态已过期，重新登录一次")
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            let snippet = String(data: data.prefix(140), encoding: .utf8) ?? ""
            throw SportsError.badData("获取上传凭证失败：\(snippet)")
        }
        guard (json["code"] as? Int) == 200,
              let payload = json["data"] as? [String: Any],
              let encoded = payload["credentials"] as? String
        else {
            let message = (json["msg"] as? String) ?? "未知错误"
            throw SportsError.badData("获取上传凭证失败：\(message)")
        }

        // 凭证是一段去掉盐值后再 base64 的 JSON。
        let cleaned = encoded.replacingOccurrences(of: stsSalt, with: "")
        guard let raw = Data(base64Encoded: cleaned),
              let dict = try? JSONSerialization.jsonObject(with: raw) as? [String: Any]
        else {
            throw SportsError.badData("上传凭证解码失败")
        }

        let accessKeyId = dict["AccessKeyId"] as? String ?? ""
        let secret = (dict["SecretAccessKey"] as? String)
            ?? (dict["AccessKeySecret"] as? String)
            ?? ""
        let token = (dict["SessionToken"] as? String)
            ?? (dict["SecurityToken"] as? String)
            ?? ""
        guard !accessKeyId.isEmpty, !secret.isEmpty, !token.isEmpty else {
            throw SportsError.badData("上传凭证字段不完整")
        }
        _ = region
        return StsCredentials(
            accessKeyId: accessKeyId,
            secretAccessKey: secret,
            securityToken: token.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private static func putObject(
        _ body: Data,
        key: String,
        credentials: StsCredentials,
        region: CorosRegion
    ) async throws {
        let encodedKey = key
            .split(separator: "/", omittingEmptySubsequences: false)
            .map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")

        var request: URLRequest
        if region.storageService == "aliyun" {
            request = aliyunRequest(body, encodedKey: encodedKey, key: key, credentials: credentials, region: region)
        } else {
            request = try awsRequest(body, encodedKey: encodedKey, key: key, credentials: credentials, region: region)
        }
        request.httpMethod = "PUT"
        request.httpBody = body
        request.timeoutInterval = 120

        let (data, response) = try await send(request, label: "上传到高驰存储")
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let snippet = String(data: data.prefix(200), encoding: .utf8) ?? ""
            throw SportsError.http(code: http.statusCode, body: snippet)
        }
    }

    /// 阿里云 OSS 的 V1 签名：HMAC-SHA1 + base64，签的是「请求行 + 几个头 + 资源路径」。
    private static func aliyunRequest(
        _ body: Data,
        encodedKey: String,
        key: String,
        credentials: StsCredentials,
        region: CorosRegion
    ) -> URLRequest {
        let host = URL(string: region.storageEndpoint)!.host ?? ""
        let url = URL(string: "https://\(region.storageBucket).\(host)/\(encodedKey)")!
        let contentMD5 = SportsCrypto.md5Base64(body)
        let date = rfc1123(Date())

        let stringToSign = [
            "PUT",
            contentMD5,
            "application/zip",
            date,
            "x-oss-security-token:\(credentials.securityToken)\n/\(region.storageBucket)/\(key)",
        ].joined(separator: "\n")

        let signature = SportsCrypto.hmacSHA1Base64(
            key: Data(credentials.secretAccessKey.utf8),
            message: stringToSign
        )

        var request = URLRequest(url: url)
        request.setValue("OSS \(credentials.accessKeyId):\(signature)", forHTTPHeaderField: "Authorization")
        request.setValue(contentMD5, forHTTPHeaderField: "Content-MD5")
        request.setValue("application/zip", forHTTPHeaderField: "Content-Type")
        request.setValue(date, forHTTPHeaderField: "Date")
        request.setValue(credentials.securityToken, forHTTPHeaderField: "x-oss-security-token")
        return request
    }

    /// AWS S3 的 SigV4。
    private static func awsRequest(
        _ body: Data,
        encodedKey: String,
        key: String,
        credentials: StsCredentials,
        region: CorosRegion
    ) throws -> URLRequest {
        guard let awsRegion = region.awsRegion else {
            throw SportsError.badData("缺少 S3 签名区域")
        }
        let host = "\(region.storageBucket).s3.\(awsRegion).amazonaws.com"
        let url = URL(string: "https://\(host)/\(encodedKey)")!
        let amzDate = isoTimestamp(Date())
        let payloadHash = SportsCrypto.sha256Hex(body)
        let signedHeaders = "content-type;host;x-amz-content-sha256;x-amz-date;x-amz-security-token"

        let canonicalHeaders = [
            "content-type:application/zip",
            "host:\(host)",
            "x-amz-content-sha256:\(payloadHash)",
            "x-amz-date:\(amzDate)",
            "x-amz-security-token:\(credentials.securityToken)",
        ].joined(separator: "\n") + "\n"

        let canonicalRequest = [
            "PUT",
            "/\(encodedKey)",
            "",
            canonicalHeaders,
            signedHeaders,
            payloadHash,
        ].joined(separator: "\n")

        let scope = "\(amzDate.prefix(8))/\(awsRegion)/s3/aws4_request"
        let stringToSign = [
            "AWS4-HMAC-SHA256",
            amzDate,
            scope,
            SportsCrypto.sha256Hex(canonicalRequest),
        ].joined(separator: "\n")

        let kDate = SportsCrypto.hmacSHA256(key: Data("AWS4\(credentials.secretAccessKey)".utf8), message: Data(amzDate.prefix(8).utf8))
        let kRegion = SportsCrypto.hmacSHA256(key: kDate, message: Data(awsRegion.utf8))
        let kService = SportsCrypto.hmacSHA256(key: kRegion, message: Data("s3".utf8))
        let kSigning = SportsCrypto.hmacSHA256(key: kService, message: Data("aws4_request".utf8))
        let signature = SportsCrypto.hmacSHA256Hex(key: kSigning, message: stringToSign)

        let authorization = "AWS4-HMAC-SHA256 Credential=\(credentials.accessKeyId)/\(scope), "
            + "SignedHeaders=\(signedHeaders), Signature=\(signature)"

        var request = URLRequest(url: url)
        request.setValue("application/zip", forHTTPHeaderField: "Content-Type")
        request.setValue(payloadHash, forHTTPHeaderField: "x-amz-content-sha256")
        request.setValue(amzDate, forHTTPHeaderField: "x-amz-date")
        request.setValue(credentials.securityToken, forHTTPHeaderField: "x-amz-security-token")
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        return request
    }

    // MARK: - 小工具

    private static func send(_ request: URLRequest, label: String) async throws -> (Data, URLResponse) {
        do {
            return try await URLSession.shared.data(for: request)
        } catch let error as URLError {
            throw SportsError.network("\(label)失败：\(error.localizedDescription)")
        }
    }

    private static func rfc1123(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter.string(from: date)
    }

    private static func isoTimestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return formatter.string(from: date)
    }
}

private extension Data {
    mutating func append(_ string: String) {
        append(contentsOf: Array(string.utf8))
    }
}
