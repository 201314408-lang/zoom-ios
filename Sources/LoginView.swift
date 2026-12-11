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

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()

            VStack(alignment: .leading, spacing: 18) {
                Text("Zoom")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("登录你的车辆账号")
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
                    Text("已等待 \(elapsed)s —— 数字不走就是界面被冻住了")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }

                if let errorText {
                    Text(errorText)
                        .font(.system(size: 12))
                        .foregroundStyle(.red.opacity(0.9))
                }

                Spacer()
            }
            .padding(.horizontal, 24)
            .padding(.top, 80)
        }
        .onDisappear { timer?.invalidate() }
    }

    private func sendCode() {
        isSending = true
        errorText = nil
        elapsed = 0
        Task {
            let ticker = Task {
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    if Task.isCancelled { return }
                    await MainActor.run { if isSending { elapsed += 1 } }
                }
            }
            defer { ticker.cancel() }
            // 兜底看门狗：iDroid 里 URLSession 的超时不一定生效，界面不能被卡死
            let watchdog = Task {
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                if Task.isCancelled { return }
                await MainActor.run {
                    if isSending {
                        isSending = false
                        errorText = "发送超时：12 秒没有任何响应"
                    }
                }
            }
            defer { watchdog.cancel() }
            do {
                try await AuthService.sendCode(mobile: mobile)
                await MainActor.run {
                    isSending = false
                    countdown = 60
                    startTimer()
                }
            } catch {
                let detail = await NetDiag.describe(error)
                await MainActor.run {
                    isSending = false
                    errorText = detail
                }
            }
        }
    }

    private func login() {
        isLoggingIn = true
        errorText = nil
        Task {
            let watchdog = Task {
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                if Task.isCancelled { return }
                await MainActor.run {
                    if isLoggingIn {
                        isLoggingIn = false
                        errorText = "登录超时：12 秒没有任何响应"
                    }
                }
            }
            defer { watchdog.cancel() }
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

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { t in
            Task { @MainActor in
                if countdown > 0 { countdown -= 1 } else { t.invalidate() }
            }
        }
    }
}
