import SwiftUI

struct LoginView: View {
    var onSuccess: (String) -> Void

    @State private var mobile = ""
    @State private var code = ""
    @State private var isSending = false
    @State private var elapsed = 0
    @State private var isLoggingIn = false
    @State private var errorText: String?
    @State private var countdown = 0
    @State private var timer: Timer?
    @State private var elapsedTimer: Timer?
    @State private var probeText: String?
    @State private var probed = false

    /// 用来确认手机上跑的到底是哪一版
    private let buildTag = "netq3"

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()

            VStack(alignment: .leading, spacing: 18) {
                Text("Zoom")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("登录你的车辆账号 · build \(buildTag)")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)

                TextField("手机号", text: $mobile)
                    .keyboardType(.numberPad)
                    .textContentType(.telephoneNumber)
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 14).fill(Theme.card))

                HStack(spacing: 10) {
                    TextField("短信验证码", text: $code)
                        .keyboardType(.numberPad)
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.card))

                    Button {
                        sendCode()
                    } label: {
                        Text(countdown > 0 ? "\(countdown)s" : (isSending ? "发送中" : "获取验证码"))
                            .font(.system(size: 13, weight: .medium))
                            .frame(width: 92, height: 48)
                            .background(RoundedRectangle(cornerRadius: 14).fill(Theme.accent.opacity(0.18)))
                            .foregroundStyle(Theme.accent)
                    }
                    .disabled(countdown > 0 || isSending || mobile.count != 11)
                }

                Button {
                    login()
                } label: {
                    Text(isLoggingIn ? "登录中…" : "登录")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(RoundedRectangle(cornerRadius: 16).fill(Theme.accent))
                        .foregroundStyle(.black)
                }
                .disabled(isLoggingIn || code.count != 6)

                if isSending {
                    Text("已等待 \(elapsed)s")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }

                if let errorText {
                    Text(errorText)
                        .font(.system(size: 12))
                        .foregroundStyle(.red.opacity(0.9))
                }

                if let probeText {
                    Text(probeText)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }

                Button {
                    probe()
                } label: {
                    Text("网络自检")
                        .font(.system(size: 13, weight: .medium))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.card))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)

                Spacer()
            }
            .padding(.horizontal, 24)
            .padding(.top, 80)
        }
        .onAppear {
            if !probed {
                probed = true
                probe()
            }
        }
        .onDisappear {
            timer?.invalidate()
            elapsedTimer?.invalidate()
        }
    }

    // MARK: - 发验证码

    private func sendCode() {
        isSending = true
        errorText = nil
        elapsed = 0
        startElapsed()

        // 看门狗用 GCD，不依赖 Swift 并发：主线程还活着就一定会触发
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
            guard isSending else { return }
            stopElapsed()
            isSending = false
            errorText = "12 秒没有任何回调（请求或并发没回来）"
        }

        Task {
            do {
                try await AuthService.sendCode(mobile: mobile)
                await MainActor.run {
                    stopElapsed()
                    isSending = false
                    countdown = 60
                    startTimer()
                }
            } catch {
                let detail = await NetDiag.describe(error)
                await MainActor.run {
                    stopElapsed()
                    isSending = false
                    errorText = detail
                }
            }
        }
    }

    private func login() {
        isLoggingIn = true
        errorText = nil

        DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
            guard isLoggingIn else { return }
            isLoggingIn = false
            errorText = "12 秒没有任何回调（请求或并发没回来）"
        }

        Task {
            do {
                let token = try await AuthService.login(mobile: mobile, code: code)
                await MainActor.run {
                    isLoggingIn = false
                    onSuccess(token)
                }
            } catch {
                let detail = await NetDiag.describe(error)
                await MainActor.run {
                    isLoggingIn = false
                    errorText = detail
                }
            }
        }
    }

    // MARK: - 计时

    private func startElapsed() {
        elapsedTimer?.invalidate()
        elapsedTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            elapsed += 1
        }
    }

    private func stopElapsed() {
        elapsedTimer?.invalidate()
        elapsedTimer = nil
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { t in
            if countdown > 0 { countdown -= 1 } else { t.invalidate() }
        }
    }

    // MARK: - 自检（纯 GCD，绕开 Swift 并发）

    private func probe() {
        probeText = "自检中…"
        probeOne("https://www.apple.com/library/test/success.html") { apple in
            probeOne("https://appapi.changan-mazda.com.cn/") { gateway in
                probeText = "自检：苹果 \(apple) · 网关 \(gateway)"
            }
        }
    }

    private func probeOne(_ urlString: String, done: @escaping (String) -> Void) {
        guard let url = URL(string: urlString) else { done("URL无效"); return }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 8

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config)

        DispatchQueue.global(qos: .utility).async {
            let task = session.dataTask(with: request) { _, response, error in
                let result: String
                if let http = response as? HTTPURLResponse {
                    result = "\(http.statusCode)"
                } else if let error {
                    result = "err\((error as NSError).code)"
                } else {
                    result = "无响应"
                }
                DispatchQueue.main.async { done(result) }
            }
            task.resume()
        }
    }
}
