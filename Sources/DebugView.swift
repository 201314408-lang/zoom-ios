import SwiftUI
import UIKit

/// 调试页：把每一步接口调用结果和原始 JSON 摊开展示，方便定位字段名
struct DebugView: View {
    @EnvironmentObject private var store: CarStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if let currentStep = store.currentStep {
                            Text("进行中：\(currentStep)")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Theme.accent)
                        }

                        if let errorText = store.errorText {
                            Text("当前错误：\(errorText)")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Color.red.opacity(0.9))
                        }

                        section("调用步骤") {
                            if store.stepLog.isEmpty {
                                Text("暂无记录").font(.system(size: 12)).foregroundStyle(.secondary)
                            } else {
                                ForEach(Array(store.stepLog.enumerated()), id: \.offset) { _, line in
                                    Text(line)
                                        .font(.system(size: 12, design: .monospaced))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }

                        if !store.lastRunLog.isEmpty {
                            section("上次运行（已落盘）") {
                                ForEach(Array(store.lastRunLog.enumerated()), id: \.offset) { _, line in
                                    Text(line)
                                        .font(.system(size: 11, design: .monospaced))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }

                        ForEach(store.dumps) { dump in
                            DisclosureGroup {
                                Text(dump.text)
                                    .font(.system(size: 10, design: .monospaced))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.top, 6)
                            } label: {
                                Text(dump.title)
                                    .font(.system(size: 13, weight: .medium))
                            }
                        }

                        Button {
                            Task {
                                await store.bootstrap()
                            }
                        } label: {
                            Text("重新拉取全部接口")
                                .font(.system(size: 14, weight: .medium))
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(RoundedRectangle(cornerRadius: 14).fill(Theme.accent.opacity(0.2)))
                                .foregroundStyle(Theme.accent)
                        }
                        .buttonStyle(.plain)

                        Button {
                            Task { await store.probeCarIdSources() }
                        } label: {
                            Text("探测 carId 来源（A~F）")
                                .font(.system(size: 14, weight: .medium))
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(RoundedRectangle(cornerRadius: 14).fill(Theme.accent.opacity(0.2)))
                                .foregroundStyle(Theme.accent)
                        }
                        .buttonStyle(.plain)

                        VStack(alignment: .leading, spacing: 8) {
                            Text("手动 carId（列表一直空时填）")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            HStack(spacing: 10) {
                                TextField("carId", text: $store.manualCarId)
                                    .font(.system(size: 13, design: .monospaced))
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .padding(10)
                                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.background))
                                Button("应用") {
                                    Task { await store.applyManualCarId() }
                                }
                                .font(.system(size: 13, weight: .semibold))
                                .padding(.horizontal, 12)
                                .frame(height: 38)
                                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.accent.opacity(0.2)))
                                .foregroundStyle(Theme.accent)
                                .buttonStyle(.plain)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.card))

                        Button {
                            Task { await store.probeCarsParams() }
                        } label: {
                            Text("探测 user/cars 参数（H~M）")
                                .font(.system(size: 14, weight: .medium))
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(RoundedRectangle(cornerRadius: 14).fill(Theme.accent.opacity(0.2)))
                                .foregroundStyle(Theme.accent)
                        }
                        .buttonStyle(.plain)

                        Button {
                            let text = (store.stepLog + ["", "—— 原始响应 ——"]
                                        + store.dumps.flatMap { ["【\($0.title)】", $0.text, ""] })
                                .joined(separator: "\n")
                            UIPasteboard.general.string = text
                        } label: {
                            Text("复制全部日志")
                                .font(.system(size: 14, weight: .medium))
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(RoundedRectangle(cornerRadius: 14).fill(Theme.card))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(16)
                }
            }
            .navigationTitle("接口调试")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.card))
    }
}
