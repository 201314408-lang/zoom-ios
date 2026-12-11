import SwiftUI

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
