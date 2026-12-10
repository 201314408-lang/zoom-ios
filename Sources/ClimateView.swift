import SwiftUI

struct ClimateView: View {
    @Environment(\.dismiss) private var dismiss

    /// 温度记忆：上次调多少，下次进来就是多少
    @AppStorage("ac_last_temp") private var savedTemp: Double = 24
    @AppStorage("ac_on") private var acOn: Bool = false

    @State private var temperature: Double = 24
    @State private var syncing = false
    @State private var errorText: String?

    private let range: ClosedRange<Double> = 18...32

    var body: some View {
        VStack(spacing: 26) {
            HStack {
                Text("空调")
                    .font(.system(size: 20, weight: .semibold))
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .padding(9)
                        .background(Circle().fill(Color.white.opacity(0.1)))
                }
                .buttonStyle(.plain)
            }

            VStack(spacing: 6) {
                Text("\(Int(temperature))°")
                    .font(.system(size: 68, weight: .light, design: .rounded))
                    .monospacedDigit()
                Text(acOn ? "运行中" : "已关闭")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 6)

            HStack(spacing: 26) {
                stepButton("minus") { adjust(-1) }
                Slider(value: $temperature, in: range, step: 1)
                    .tint(Theme.accent)
                stepButton("plus") { adjust(1) }
            }

            Toggle(isOn: $acOn) {
                Text("启动空调").font(.system(size: 15))
            }
            .tint(Theme.accent)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(RoundedRectangle(cornerRadius: 16).fill(Theme.card))

            if let errorText {
                Text(errorText)
                    .font(.system(size: 12))
                    .foregroundStyle(.red.opacity(0.9))
            }

            Spacer()
        }
        .padding(20)
        .padding(.top, 10)
        .onAppear {
            // 进来先恢复上次的温度
            temperature = min(max(savedTemp, range.lowerBound), range.upperBound)
        }
        .onChange(of: temperature) { _, newValue in
            savedTemp = newValue
        }
    }

    private func stepButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .frame(width: 44, height: 44)
                .background(Circle().fill(Theme.card))
        }
        .buttonStyle(.plain)
    }

    private func adjust(_ delta: Double) {
        let next = min(max(temperature + delta, range.lowerBound), range.upperBound)
        withAnimation(.snappy) { temperature = next }
    }
}
