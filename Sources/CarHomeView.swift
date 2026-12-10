import SwiftUI

struct CarHomeView: View {
    @EnvironmentObject private var store: CarStore
    @State private var showClimate = false

    private let quickActions: [(String, String, Color)] = [
        ("lock.fill", "已锁", Theme.accent),
        ("fan.fill", "空调", Theme.accent),
        ("car.window.left", "车窗", Theme.accent),
        ("car.rear", "尾门", Theme.accent),
        ("light.beacon.max", "寻车", Theme.accent)
    ]

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 22) {
                header
                quickActionRow
                infoList
            }
            .padding(.horizontal, 18)
            .padding(.top, 60)
            .padding(.bottom, 120)
        }
        .sheet(isPresented: $showClimate) {
            ClimateView()
                .presentationDetents([.medium, .large])
                .presentationBackground(.ultraThinMaterial)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(store.state.soc)%")
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text("\(store.state.rangeKm) km")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    Text("\(Int(store.state.fuelLiter))L")
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.warm)
                    Text("\(store.state.fuelRangeKm) km")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
            }

            // 车辆主视觉占位，后续换成真实车图
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Theme.accent.opacity(0.35), Theme.accent.opacity(0.05)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(height: 150)
                .overlay {
                    Image(systemName: "car.side.fill")
                        .font(.system(size: 64))
                        .foregroundStyle(.white.opacity(0.85))
                }

            HStack {
                Text("云端控车 · 总里程 \(store.state.totalKm) km")
                Spacer()
                Text("同步于 \(store.state.lastSync)")
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
        }
    }

    private var quickActionRow: some View {
        HStack(spacing: 12) {
            ForEach(Array(quickActions.enumerated()), id: \.offset) { index, action in
                VStack(spacing: 8) {
                    Button {
                        if index == 1 { showClimate = true }
                    } label: {
                        Circle()
                            .fill(Theme.card)
                            .frame(width: 54, height: 54)
                            .overlay {
                                Image(systemName: action.0)
                                    .font(.system(size: 21, weight: .medium))
                                    .foregroundStyle(action.2)
                            }
                    }
                    .buttonStyle(.plain)

                    Text(action.1)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var infoList: some View {
        VStack(spacing: 0) {
            row(icon: "square.grid.2x2", title: "控制", subtitle: "车窗 · 遮阳帘 · 寻车 · 全部车控")
            divider
            Button { showClimate = true } label: {
                row(icon: "fan", title: "空调", subtitle: "车内 \(store.state.acTemp)° · \(store.state.acOn ? "运行中" : "已关闭")")
            }
            .buttonStyle(.plain)
            divider
            row(icon: "bolt", title: "充电", subtitle: "\(store.state.soc)% · 预约未同步")
            divider
            row(icon: "shield.lefthalf.filled", title: "哨兵", subtitle: "已关闭", trailing: .toggle)
            divider
            row(icon: "location", title: "位置", subtitle: store.state.location)
            divider
            row(icon: "waveform.path.ecg", title: "车况", subtitle: "胎压 \(store.state.tirePressure) kPa · 无报警")
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.06))
            .frame(height: 0.5)
            .padding(.leading, 52)
    }

    private enum Trailing { case none, toggle }

    @ViewBuilder
    private func row(icon: String, title: String, subtitle: String, trailing: Trailing = .none) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 20))
                .foregroundStyle(.secondary)
                .frame(width: 26)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            switch trailing {
            case .none:
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.tertiary)
            case .toggle:
                Toggle("", isOn: .constant(false))
                    .labelsHidden()
            }
        }
        .padding(.vertical, 14)
        .contentShape(Rectangle())
    }
}
