import AppKit
import SwiftUI
import WebKit

/// 网页登录：弹出真实浏览器内核，用户在官方页面里登录，
/// 登录完成后从页面里抓 cookie 和 token，自动关窗并连接。
///
/// 为什么不用账号密码直连：两个平台都可能走验证码、Google 登录或风控，
/// 硬编码登录接口迟早会失效。网页登录让用户用官方页面完成任何形式的登录，
/// 我们只负责在登录成功后把凭证取回来。
@MainActor
final class SportsWebLogin: NSObject, ObservableObject {
    static let shared = SportsWebLogin()

    /// 从网页里抓到的凭证
    struct Captured {
        var accessToken: String?
        var userId: String?
        var cookie: String
        var whooshId: String?
    }

    @Published private(set) var status = "在下面的网页里登录，完成后会自动连上"
    @Published private(set) var isWorking = false
    @Published var errorMessage: String?

    private var window: NSWindow?
    private var webView: WKWebView?
    private var kind: SportsAccountKind = .myWhoosh
    private var captured: Captured?
    private var didFinish = false

    private var loginURL: URL {
        switch kind {
        // mywhoosh.com 的 /login 是 WordPress 后台路径，会 403，
        // 首页上有登录入口，交给用户自己点
        case .myWhoosh: return URL(string: "https://mywhoosh.com/")!
        case .coros: return URL(string: "https://t.coros.com/login")!
        }
    }

    private var homeURL: URL {
        switch kind {
        case .myWhoosh: return URL(string: "https://mywhoosh.com/")!
        case .coros: return URL(string: "https://t.coros.com/")!
        }
    }

    // MARK: - 打开 / 关闭

    func present(_ kind: SportsAccountKind) {
        self.kind = kind
        captured = nil
        didFinish = false
        errorMessage = nil
        status = "在下面的网页里登录，完成后会自动连上"

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()

        // 拦截登录响应：网页版大多走 fetch/XHR 调登录接口，
        // 拦下来就能直接拿到 accessToken，比从 cookie 里猜稳。
        let hook = """
        (function(){
          function report(p){ try { window.webkit.messageHandlers.nbLogin.postMessage(p); } catch(e){} }
          try {
            var of = window.fetch;
            if (of) {
              window.fetch = function(){
                var url = '';
                try { url = typeof arguments[0] === 'string' ? arguments[0] : (arguments[0] && arguments[0].url) || ''; } catch(e){}
                return of.apply(this, arguments).then(function(r){
                  try {
                    if (/login|signin|auth|token/i.test(url)) {
                      r.clone().text().then(function(t){ if (t && t.length < 30000) report({type:'response', url:String(url), body:t}); });
                    }
                  } catch(e){}
                  return r;
                });
              };
            }
          } catch(e){}
          try {
            var XO = window.XMLHttpRequest;
            if (XO) {
              var oo = XO.prototype.open, os = XO.prototype.send;
              XO.prototype.open = function(m,u){ this.__nbUrl = u; return oo.apply(this, arguments); };
              XO.prototype.send = function(){
                var x = this;
                x.addEventListener('load', function(){
                  try {
                    if (/login|signin|auth|token/i.test(String(x.__nbUrl||''))) {
                      var t = x.responseText;
                      if (t && t.length < 30000) report({type:'response', url:String(x.__nbUrl), body:t});
                    }
                  } catch(e){}
                });
                return os.apply(this, arguments);
              };
            }
          } catch(e){}
        })();
        """
        configuration.userContentController.addUserScript(
            WKUserScript(source: hook, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        configuration.userContentController.add(self, name: "nbLogin")

        let web = WKWebView(frame: .zero, configuration: configuration)
        web.navigationDelegate = self
        web.customUserAgent =
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Safari/605.1.15"
        webView = web
        web.load(URLRequest(url: loginURL))

        let view = SportsWebLoginView(login: self, webView: web)
        let hosting = NSHostingView(rootView: view)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 700),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false)
        window.title = "登录 \(kind.title)"
        window.contentView = hosting
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = window
    }

    func close() {
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "nbLogin")
        webView?.navigationDelegate = nil
        webView = nil
        window?.close()
        window = nil
        isWorking = false
        errorMessage = nil
    }

    // MARK: - 用户点「完成登录」

    func finish() {
        guard !isWorking else { return }
        isWorking = true
        errorMessage = nil
        status = "正在读取登录状态…"

        Task {
            let state = await captureState()
            isWorking = false

            guard let state else {
                status = "还没检测到登录状态，在网页里登录完成后再点一次"
                return
            }

            do {
                switch kind {
                case .myWhoosh:
                    try await connectMyWhoosh(state)
                case .coros:
                    try await connectCoros(state)
                }
                status = "已连接"
                close()
            } catch {
                errorMessage = error.localizedDescription
                status = "连接失败"
            }
        }
    }

    // MARK: - 抓取页面状态

    private struct PageState {
        var cookies: [HTTPCookie]
        var storage: [String: String]
        var href: String
        var interceptedToken: String?
    }

    private func captureState() async -> PageState? {
        guard let web = webView else { return nil }

        let cookies: [HTTPCookie] = await withCheckedContinuation { continuation in
            web.configuration.websiteDataStore.httpCookieStore.getAllCookies { list in
                continuation.resume(returning: list)
            }
        }

        var storage: [String: String] = [:]
        var href = web.url?.absoluteString ?? ""
        if let raw = try? await web.evaluateJavaScript(
            "JSON.stringify({href: location.href, storage: (function(){ var o={}; try { for (var i=0;i<localStorage.length;i++){ var k=localStorage.key(i); o[k]=String(localStorage.getItem(k)||''); } } catch(e){} return o; })()})"
        ) as? String,
           let data = raw.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            href = (json["href"] as? String) ?? href
            if let dict = json["storage"] as? [String: Any] {
                for (key, value) in dict {
                    if let text = value as? String { storage[key] = text }
                }
            }
        }

        // 一个都没拿到说明页面还没登录
        if cookies.isEmpty && storage.isEmpty && captured?.accessToken == nil {
            return nil
        }

        return PageState(
            cookies: cookies,
            storage: storage,
            href: href,
            interceptedToken: captured?.accessToken)
    }

    // MARK: - 建立连接

    private func connectMyWhoosh(_ state: PageState) async throws {
        let cookieHeader = state.cookies
            .filter { $0.domain.contains("mywhoosh") }
            .map { "\($0.name)=\($0.value)" }
            .joined(separator: "; ")

        let token = state.interceptedToken
            ?? lookupToken(in: state.storage)
            ?? ""

        guard !cookieHeader.isEmpty || !token.isEmpty else {
            throw SportsError.badData("没拿到 MyWhoosh 的登录凭证，确认网页里已经登录成功")
        }

        let session = MyWhooshSession(accessToken: token, whooshId: "", cookie: cookieHeader)
        SportsCredentials.saveMyWhooshSession(session)
        SportsSyncStore.shared.refreshConnections()
        SportsSyncStore.shared.clearPendingAfterConnect()
    }

    private func connectCoros(_ state: PageState) async throws {
        var token = state.interceptedToken ?? lookupToken(in: state.storage) ?? ""
        let cookieHeader = state.cookies
            .filter { $0.domain.contains("coros") }
            .map { "\($0.name)=\($0.value)" }
            .joined(separator: "; ")

        // cookie 里也可能藏着 accessToken
        if token.isEmpty,
           let hit = state.cookies.first(where: { $0.name.lowercased().contains("token") }) {
            token = hit.value
        }

        guard !token.isEmpty else {
            throw SportsError.badData("没拿到高驰的 accessToken，确认网页里已经登录成功")
        }

        // 不知道账号属于哪个区，按中国区 → 国际区 → 欧洲区依次试，
        // 哪个能读到账号信息就用哪个
        var resolved: (region: CorosRegion, userId: String)?
        for region in CorosRegion.allCases {
            if let userId = try? await CorosClient.fetchUserId(token: token, region: region),
               !userId.isEmpty {
                resolved = (region, userId)
                break
            }
        }
        guard let found = resolved else {
            throw SportsError.badData("高驰登录成功但读不到账号信息，可能 token 已失效，重新登录一次")
        }
        let session = CorosSession(
            accessToken: token,
            userId: found.userId,
            region: found.region,
            cookie: cookieHeader)
        SportsCredentials.saveCorosSession(session)
        SportsCredentials.save(cookieHeader, for: .corosCookie)
        SportsSyncStore.shared.refreshConnections()
        SportsSyncStore.shared.clearPendingAfterConnect()
    }

    private func lookupToken(in storage: [String: String]) -> String? {
        let keys = ["accessToken", "AccessToken", "access_token", "token", "Token", "authToken"]
        for key in keys {
            if let value = storage[key], value.count > 8, !value.contains(" ") { return value }
        }
        for (key, value) in storage where key.lowercased().contains("token") {
            if value.count > 8, !value.contains(" ") { return value }
        }
        return nil
    }
}

// MARK: - WKWebView 代理

extension SportsWebLogin: WKNavigationDelegate, WKScriptMessageHandler {
    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            self.didFinish = true
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {}

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in
            // 登录页打不开时退回首页，从首页进登录
            guard self.captured == nil else { return }
            let current = webView.url?.absoluteString ?? ""
            if current.isEmpty || current.contains("login") {
                self.webView?.load(URLRequest(url: self.homeURL))
            }
        }
    }

    nonisolated func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
                             completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        completionHandler(.performDefaultHandling, nil)
    }

    nonisolated func userContentController(_ userContentController: WKUserContentController,
                                           didReceive message: WKScriptMessage) {
        guard let payload = message.body as? [String: Any],
              let type = payload["type"] as? String
        else { return }

        if type == "response", let body = payload["body"] as? String {
            if let token = SportsWebLogin.tokenFromJSON(body) {
                Task { @MainActor in
                    if self.captured == nil { self.captured = SportsWebLogin.Captured(accessToken: token, cookie: "") }
                    self.status = "已检测到登录，点「完成登录」即可"
                }
            }
        }
    }

    /// 登录响应可能是 {accessToken:...}、{data:{accessToken:...}} 或包在字符串里
    nonisolated static func tokenFromJSON(_ body: String) -> String? {
        guard let data = body.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        let keys = ["accessToken", "AccessToken", "access_token", "token", "Token"]
        for key in keys {
            if let value = json[key] as? String, value.count > 8 { return value }
        }
        if let inner = json["data"] as? [String: Any] {
            for key in keys {
                if let value = inner[key] as? String, value.count > 8 { return value }
            }
        }
        return nil
    }
}

// MARK: - 窗口内容

private struct SportsWebLoginView: View {
    @ObservedObject var login: SportsWebLogin
    let webView: WKWebView

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(login.status)
                    .font(.system(size: 11.5))
                    .foregroundStyle(NBTheme.textSecondary)
                    .lineLimit(2)
                Spacer(minLength: 8)
                if login.isWorking {
                    ProgressView().controlSize(.small).scaleEffect(0.7)
                }
                Button {
                    login.close()
                } label: {
                    Text("取消")
                        .font(.system(size: 11.5))
                        .foregroundStyle(NBTheme.textSecondary)
                }
                .buttonStyle(.plain)

                Button {
                    login.finish()
                } label: {
                    Text("完成登录")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(login.isWorking ? NBTheme.textTertiary : NBTheme.accent)
                        )
                }
                .buttonStyle(.plain)
                .disabled(login.isWorking)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)

            Divider()

            WebViewBox(webView: webView)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let error = login.errorMessage {
                Divider()
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(NBTheme.redText)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
            }
        }
        .background(NBTheme.window)
    }
}

private struct WebViewBox: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
