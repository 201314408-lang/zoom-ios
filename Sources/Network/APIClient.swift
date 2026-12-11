import Foundation

enum APIError: LocalizedError {
    case http(Int, String)
    case server(code: String, message: String)
    case decode(String)

    var errorDescription: String? {
        switch self {
        case .http(let code, let detail):
            return detail.isEmpty ? "网络错误 HTTP \(code)" : "HTTP \(code)：\(detail)"
        case .server(let code, let message):
            return "\(message)（\(code)）"
        case .decode(let detail):
            return "数据解析失败：\(detail)"
        }
    }
}

/// 车控网关客户端。所有请求自动带签名头。
final class APIClient {
    static let shared = APIClient()

    private let base = URL(string: "https://appapi.changan-mazda.com.cn")!

    /// access_token，登录后由 AuthService 写入
    var token: String?

    /// 所有 URLSession 调用的专用串行队列。
    /// iDroid 的 URLSession 会在调用线程上阻塞（连初始化都可能阻塞），
    /// 放在主线程就会把整个界面冻住，所以 session 也只在队列线程上创建。
    private let netQueue = DispatchQueue(label: "com.zoomclone.net", qos: .userInitiated)
    private var cachedSession: URLSession?

    private init() {
        token = UserDefaults.standard.string(forKey: "access_token")
    }

    private static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 20
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpMaximumConnectionsPerHost = 2
        return URLSession(configuration: config)
    }

    /// 连接池状态坏了（-1009 之类）就整体重建，下一条请求走全新连接
    private func resetSession() {
        netQueue.async {
            self.cachedSession?.invalidateAndCancel()
            self.cachedSession = nil
        }
    }

    /// 只允许在 netQueue 上调用
    private func sessionOnQueue() -> URLSession {
        if let cachedSession { return cachedSession }
        let made = APIClient.makeSession()
        cachedSession = made
        return made
    }

    // MARK: - 对外

    func get(_ path: String, query: [String: String] = [:]) async throws -> [String: Any] {
        var comps = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            comps.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        return try await send(url: comps.url!, method: "GET", body: nil)
    }

    func post(_ path: String, body: [String: Any]) async throws -> [String: Any] {
        let data = try JSONSerialization.data(withJSONObject: body)
        return try await send(url: base.appendingPathComponent(path), method: "POST", body: data)
    }

    /// 表单提交（原版 postForm，用于 user/cars、get-detail-by-vin 等接口）
    func postForm(_ path: String, fields: [String: String]) async throws -> [String: Any] {
        var comps = URLComponents()
        comps.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        let body = (comps.percentEncodedQuery ?? "").data(using: .utf8)
        return try await send(
            url: base.appendingPathComponent(path),
            method: "POST",
            body: body,
            contentType: "application/x-www-form-urlencoded"
        )
    }

    /// 从响应中取 data 字段（外层结构为 {code, msg, data} 时生效；否则原样返回）
    static func payload(_ response: [String: Any]) -> [String: Any] {
        if let data = response["data"] as? [String: Any] { return data }
        return response
    }

    // MARK: - 内部

    /// 网关对「同一账号同时只有一个请求」有排队约束，撞上就返回
    /// HTTP 500 + 「目前您的请求排队中」。这类是瞬时的，等一会儿重试即可。
    /// 另外 iDroid 里偶发 URLError -1009（明明苹果都通），多半是上一条连接留下的池状态坏了，
    /// 换一个全新的 session 重发往往就好了，所以这里也对 URLError 重试。
    private func send(url: URL, method: String, body: Data?, contentType: String = "application/json; charset=utf-8") async throws -> [String: Any] {
        var queueRetries = 3
        var netRetries = 3
        while true {
            do {
                return try await sendOnce(url: url, method: method, body: body, contentType: contentType)
            } catch let APIError.http(code, detail) where isQueued(code: code, detail: detail) && queueRetries > 0 {
                queueRetries -= 1
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            } catch is URLError where netRetries > 0 {
                netRetries -= 1
                // 换掉整个 session 再发，绕开坏掉的连接池
                resetSession()
                try? await Task.sleep(nanoseconds: 800_000_000)
            }
        }
    }

    private func isQueued(code: Int, detail: String) -> Bool {
        code == 500 && (detail.contains("排队") || detail.contains("稍候"))
    }

    private func sendOnce(url: URL, method: String, body: Data?, contentType: String) async throws -> [String: Any] {
        let signTime = Signer.signTime()
        let nonce = Signer.nonce()

        var request = URLRequest(url: url)
        request.httpMethod = method
        // 原版：无 token 时 Authorization 头为空串，不拼 "Bearer "
        if let token, !token.isEmpty {
            request.setValue(token.hasPrefix("Bearer ") ? token : "Bearer \(token)",
                             forHTTPHeaderField: "Authorization")
        }
        request.setValue("app", forHTTPHeaderField: "client_id")
        request.setValue("app", forHTTPHeaderField: "client_secret")
        request.setValue(nonce, forHTTPHeaderField: "X-Nonce")
        request.setValue(signTime, forHTTPHeaderField: "X-Sign-time")
        request.setValue(Signer.signature(signTime: signTime, nonce: nonce), forHTTPHeaderField: "X-Signature")
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 8
        request.httpBody = body

        // 用老的 dataTask + completion 版本，并且放到 netQueue 上发：
        // iDroid 里 URLSession 会阻塞调用线程，主线程发请求必冻界面
        let (data, response): (Data, URLResponse) = try await withCheckedThrowingContinuation { cont in
            self.netQueue.async {
                let task = self.sessionOnQueue().dataTask(with: request) { data, response, error in
                    if let error { cont.resume(throwing: error); return }
                    guard let data, let response else {
                        cont.resume(throwing: APIError.decode("无响应"))
                        return
                    }
                    cont.resume(returning: (data, response))
                }
                task.resume()
            }
        }
        guard let http = response as? HTTPURLResponse else { throw APIError.decode("无响应") }

        // 先解析服务端返回体：网关连业务错误也常用 HTTP 500 承载，真实原因在 message 里
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let raw = String(data: data.prefix(300), encoding: .utf8) ?? ""
        let serverMessage = (json?["message"] as? String) ?? (json?["msg"] as? String) ?? ""

        guard (200..<300).contains(http.statusCode) else {
            throw APIError.http(http.statusCode, serverMessage.isEmpty ? raw : serverMessage)
        }

        guard let json else {
            throw APIError.decode(raw)
        }

        // 业务错误：code 非 0/200/2000 视为失败
        if let code = json["code"].map({ "\($0)" }), !["0", "200", "2000"].contains(code) {
            let message = serverMessage.isEmpty ? "请求失败" : serverMessage
            throw APIError.server(code: code, message: message)
        }
        return json
    }
}

/// 登录态
enum AuthService {
    /// 发送短信验证码。字段名取自反编译源码 Y2/s.smali：
    /// body = {phone: 手机号, type: "temp01"}，不是 mobile。
    static func sendCode(mobile: String) async throws {
        _ = try await APIClient.shared.post("/api-sms/sms/sendVerificationCode", body: [
            "phone": mobile,
            "type": "temp01"
        ])
    }

    @discardableResult
    static func login(mobile: String, code: String) async throws -> String {
        let json = try await APIClient.shared.post("/api-auth/oauth/sms/token", body: [
            "mobile": mobile,
            "inviteCode": "",
            "type": "2",
            "validateCode": code,
            "registrationId": ""
        ])
        let data = APIClient.payload(json)
        for key in ["access_token", "accessToken", "token"] {
            if let token = data[key] as? String, !token.isEmpty {
                APIClient.shared.token = token
                UserDefaults.standard.set(token, forKey: "access_token")
                return token
            }
        }
        throw APIError.decode("响应里没有 token")
    }
}
