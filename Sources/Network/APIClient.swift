import Foundation

enum APIError: LocalizedError {
    case http(Int)
    case server(code: String, message: String)
    case decode(String)

    var errorDescription: String? {
        switch self {
        case .http(let code):
            return "网络错误 HTTP \(code)"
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
    private let session: URLSession

    /// access_token，登录后由 AuthService 写入
    var token: String?

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: config)
        token = UserDefaults.standard.string(forKey: "access_token")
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

    /// 从响应中取 data 字段（外层结构为 {code, msg, data} 时生效；否则原样返回）
    static func payload(_ response: [String: Any]) -> [String: Any] {
        if let data = response["data"] as? [String: Any] { return data }
        return response
    }

    // MARK: - 内部

    private func send(url: URL, method: String, body: Data?) async throws -> [String: Any] {
        let signTime = Signer.signTime()
        let nonce = Signer.nonce()

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token ?? "")", forHTTPHeaderField: "Authorization")
        request.setValue("app", forHTTPHeaderField: "client_id")
        request.setValue("app", forHTTPHeaderField: "client_secret")
        request.setValue(nonce, forHTTPHeaderField: "X-Nonce")
        request.setValue(signTime, forHTTPHeaderField: "X-Sign-time")
        request.setValue(Signer.signature(signTime: signTime, nonce: nonce), forHTTPHeaderField: "X-Signature")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("ZoomIOS/1.0", forHTTPHeaderField: "User-Agent")
        request.httpBody = body

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.decode("无响应") }
        guard (200..<300).contains(http.statusCode) else { throw APIError.http(http.statusCode) }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw APIError.decode(String(data: data.prefix(200), encoding: .utf8) ?? "")
        }

        // 业务错误：code 非 0/200/2000 视为失败
        if let code = json["code"].map({ "\($0)" }), !["0", "200", "2000"].contains(code) {
            let message = (json["msg"] as? String) ?? (json["message"] as? String) ?? "请求失败"
            throw APIError.server(code: code, message: message)
        }
        return json
    }
}

/// 登录态
enum AuthService {
    static func sendCode(mobile: String) async throws {
        _ = try await APIClient.shared.post("/api-sms/sms/sendVerificationCode", body: ["mobile": mobile])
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
