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

/// iDroid 里 Swift 并发的 `Task.sleep` 不会恢复（等待直接挂死），
/// 所有延时一律走 GCD —— 这是这一轮所有「卡住」的根因。
func gsleep(_ seconds: Double) async {
    guard seconds > 0 else { return }
    await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + seconds) {
            cont.resume()
        }
    }
}

/// 车控网关客户端。所有请求自动带签名头。
final class APIClient {
    static let shared = APIClient()

    private let base = URL(string: "https://appapi.changan-mazda.com.cn")!

    /// 一个长期复用的 session（iDroid 里每条请求都新建 session 反而会卡住）。
    /// 但 iDroid 会偶发整条连接失效（连苹果都报 -1009），这时必须换一个新 session 才恢复。
    private var session: URLSession

    /// access_token，登录后由 AuthService 写入
    var token: String?

    private static func makeConfig() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 25
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return config
    }

    private init() {
        session = URLSession(configuration: APIClient.makeConfig())
        token = UserDefaults.standard.string(forKey: "access_token")
    }

    /// 连接整体失效时重建 session（iDroid 上 -1009 大多靠这一步恢复）
    private func resetSession() {
        session.invalidateAndCancel()
        session = URLSession(configuration: APIClient.makeConfig())
    }

    private func isNetworkDown(_ error: Error) -> Bool {
        let ns = error as NSError
        return ns.domain == NSURLErrorDomain || error is URLError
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

    /// 网关对「同一账号同时只有一个请求」有排队约束，撞上返回 HTTP 500 +「排队中」；
    /// iDroid 里偶发 URLError -1009（苹果都通），重发通常就好。
    /// 重试之间的等待必须用 gsleep —— Task.sleep 在这种环境里不恢复。
    private func send(url: URL, method: String, body: Data?, contentType: String = "application/json; charset=utf-8") async throws -> [String: Any] {
        var queueRetries = 3
        var netRetries = 5
        while true {
            do {
                return try await sendOnce(url: url, method: method, body: body, contentType: contentType)
            } catch let APIError.http(code, detail) where isQueued(code: code, detail: detail) && queueRetries > 0 {
                queueRetries -= 1
                await gsleep(3)
            } catch let error where isNetworkDown(error) && netRetries > 0 {
                netRetries -= 1
                resetSession()
                await gsleep(1.2)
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
        request.httpBody = body

        let (data, response) = try await session.data(for: request)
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

    // MARK: - iov 网关（车控 / 车况 / 车辆列表走这里，头按 EZ-60 接口指南）

    private let iovBase = "https://m.iov.changan.com.cn"

    func iovGet(_ path: String, query: [String: String], token: String) async throws -> [String: Any] {
        var comps = URLComponents()
        comps.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        let urlString = iovBase + path + "?" + (comps.percentEncodedQuery ?? "")
        guard let url = URL(string: urlString) else { throw APIError.decode("URL 非法") }
        return try await iovSend(url: url, body: nil, contentType: nil, token: token)
    }

    func iovPostForm(_ path: String, fields: [String: String], token: String) async throws -> [String: Any] {
        var comps = URLComponents()
        comps.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = URL(string: iovBase + path) else { throw APIError.decode("URL 非法") }
        return try await iovSend(url: url,
                                 body: (comps.percentEncodedQuery ?? "").data(using: .utf8),
                                 contentType: "application/x-www-form-urlencoded; charset=utf-8",
                                 token: token)
    }

    private func iovSend(url: URL, body: Data?, contentType: String?, token: String) async throws -> [String: Any] {
        var queueRetries = 3
        var netRetries = 6
        while true {
            do {
                return try await iovSendOnce(url: url, body: body, contentType: contentType, token: token)
            } catch let APIError.http(code, detail) where isQueued(code: code, detail: detail) && queueRetries > 0 {
                queueRetries -= 1
                await gsleep(3)
            } catch let error where isNetworkDown(error) && netRetries > 0 {
                netRetries -= 1
                resetSession()
                await gsleep(1.2)
            }
        }
    }

    private func iovSendOnce(url: URL, body: Data?, contentType: String?, token: String) async throws -> [String: Any] {
        var request = URLRequest(url: url)
        request.httpMethod = body == nil ? "GET" : "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("okhttp/4.12.0", forHTTPHeaderField: "User-Agent")
        request.setValue("chang-ma", forHTTPHeaderField: "vcs-app-id")
        request.setValue("7da65c5b1c9f4951911989697ea89316", forHTTPHeaderField: "x-vcs-app-id")
        request.setValue("mazda", forHTTPHeaderField: "app-code")
        request.setValue("\(Int(Date().timeIntervalSince1970 * 1000))", forHTTPHeaderField: "X-VCS-Timestamp")
        request.setValue("", forHTTPHeaderField: "X-VCS-User-Token")
        request.setValue("", forHTTPHeaderField: "X-REQUEST-TENANTID")
        if !token.isEmpty { request.setValue(token, forHTTPHeaderField: "token") }
        if let contentType { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        request.httpBody = body

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.decode("无响应") }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let raw = String(data: data.prefix(300), encoding: .utf8) ?? ""
        let serverMessage = (json?["message"] as? String) ?? (json?["msg"] as? String) ?? ""

        guard (200..<300).contains(http.statusCode) else {
            throw APIError.http(http.statusCode, serverMessage.isEmpty ? raw : serverMessage)
        }
        guard let json else { throw APIError.decode(raw) }

        if let code = json["code"].map({ "\($0)" }), !["0", "200", "2000"].contains(code) {
            throw APIError.server(code: code, message: serverMessage.isEmpty ? "请求失败" : serverMessage)
        }
        return json
    }

    // MARK: - 调试探测（不走重试逻辑，直接给一行结果）

    func probe(_ label: String, method: String, urlString: String,
               form: [String: String]? = nil,
               bearer: String? = nil,
               tokenHeader: String? = nil,
               iovHeaders: Bool = false,
               iovMinimal: Bool = false) async -> String {
        guard let url = URL(string: urlString) else { return "\(label) → URL 非法" }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if iovMinimal {
            // 反编译里 iov 网关只额外加了这一个头（R3/b.smali），官方 App 的其余头都不带
            request.setValue("okhttp/4.12.0", forHTTPHeaderField: "User-Agent")
            request.setValue("chang-ma", forHTTPHeaderField: "vcs-app-id")
        }
        if iovHeaders {
            request.setValue("okhttp/4.12.0", forHTTPHeaderField: "User-Agent")
            request.setValue("chang-ma", forHTTPHeaderField: "vcs-app-id")
            request.setValue("7da65c5b1c9f4951911989697ea89316", forHTTPHeaderField: "x-vcs-app-id")
            request.setValue("mazda", forHTTPHeaderField: "app-code")
            request.setValue("\(Int(Date().timeIntervalSince1970 * 1000))", forHTTPHeaderField: "X-VCS-Timestamp")
            request.setValue("", forHTTPHeaderField: "X-VCS-User-Token")
            request.setValue("", forHTTPHeaderField: "X-REQUEST-TENANTID")
        }
        if let bearer, !bearer.isEmpty {
            request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        }
        if let tokenHeader, !tokenHeader.isEmpty {
            request.setValue(tokenHeader, forHTTPHeaderField: "token")
        }
        if let form {
            var comps = URLComponents()
            comps.queryItems = form.map { URLQueryItem(name: $0.key, value: $0.value) }
            request.httpBody = (comps.percentEncodedQuery ?? "").data(using: .utf8)
            request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        }
        do {
            let (data, response) = try await session.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let biz = json?["code"].map { "\($0)" } ?? "-"
            let msg = (json?["message"] as? String) ?? (json?["msg"] as? String) ?? ""
            var extra = ""
            if let arr = json?["data"] as? [Any] { extra = " · data \(arr.count)" }
            else if let d = json?["data"] as? [String: Any] { extra = " · data键 \(d.keys.count)" }
            else if json?["data"] is String { extra = " · data字符串" }
            let preview = msg.isEmpty ? (String(data: data.prefix(50), encoding: .utf8) ?? "") : msg
            return "\(label) → HTTP \(code) · code \(biz)\(extra) · \(preview.prefix(44))"
        } catch {
            return "\(label) → err \(((error as NSError).code))"
        }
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
