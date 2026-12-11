import Foundation

/// 网络故障自检：把 URLError 的原始错误码摊开，并顺手探测一个公共地址，
/// 用来区分「这个 App 根本拿不到网络」和「只有目标域名不通」。
enum NetDiag {
    static func describe(_ error: Error) async -> String {
        let ns = error as NSError
        guard ns.domain == NSURLErrorDomain else { return error.localizedDescription }
        let head = "\(symptom(ns.code))（\(ns.code)）"
        let probe = await probe()
        return "\(head) · \(probe)"
    }

    private static func symptom(_ code: Int) -> String {
        switch code {
        case -1009: return "系统报告无网络连接"
        case -1003: return "找不到服务器，DNS 失败"
        case -1001: return "请求超时"
        case -1004: return "无法连接到服务器"
        case -1005: return "连接被对端断开"
        case -1200: return "TLS 握手失败"
        case -1202: return "服务器证书被拒绝"
        case -1022: return "ATS 禁止非安全连接"
        default: return "网络请求失败"
        }
    }

    /// 返回形如「苹果 200，网关 500」，都用 HEAD 请求，不下载正文
    private static func probe() async -> String {
        async let apple = status("https://www.apple.com/library/test/success.html")
        async let gateway = status("https://appapi.changan-mazda.com.cn/")
        let appleResult = await apple
        let gatewayResult = await gateway
        return "自检 苹果 \(appleResult)，网关 \(gatewayResult)"
    }

    private static let queue = DispatchQueue(label: "com.zoomclone.diag", qos: .utility, attributes: .concurrent)

    private static func status(_ urlString: String) async -> String {
        guard let url = URL(string: urlString) else { return "URL无效" }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 8
        return await withCheckedContinuation { cont in
            queue.async {
                let config = URLSessionConfiguration.ephemeral
                config.timeoutIntervalForRequest = 8
                config.waitsForConnectivity = false
                let session = URLSession(configuration: config)
                let task = session.dataTask(with: request) { _, response, error in
                    if let http = response as? HTTPURLResponse {
                        cont.resume(returning: "\(http.statusCode)")
                    } else if let error {
                        cont.resume(returning: "\(((error as NSError).code))")
                    } else {
                        cont.resume(returning: "无响应")
                    }
                }
                task.resume()
            }
        }
    }
}
