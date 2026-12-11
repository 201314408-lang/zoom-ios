import SwiftUI

struct EnergyView: View {
    @EnvironmentObject private var store: CarStore

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                Text("能量")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .padding(.top, 60)

                HStack(spacing: 12) {
                    metricCard(
                        title: "电量",
                        value: store.state.soc.map { "\($0)%" } ?? "—",
                        detail: store.state.rangeKm.map { "\($0) km 可行驶" } ?? "续航未知",
                        tint: Theme.accent
                    )
                    metricCard(
                        title: "燃油",
                        value: store.state.fuelLiter.map { String(format: "%.0fL", $0) } ?? (store.state.fuelPercent.map { "\($0)%" } ?? "—"),
                        detail: store.state.fuelRangeKm.map { "\($0) km 可行驶" } ?? "续航未知",
                        tint: Theme.warm
                    )
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("充电预约")
                        .font(.system(size: 16, weight: .medium))
                    Text("尚未设置预约充电")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 18).fill(Theme.card))

                Spacer(minLength: 120)
            }
            .padding(.horizontal, 18)
        }
    }

    private func metricCard(title: String, value: String, detail: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .foregroundStyle(tint)
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 18).fill(Theme.card))
    }
}

struct ProfileView: View {
    @EnvironmentObject private var store: CarStore
    @State private var showDebug = false

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                Text("我的")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .padding(.top, 60)

                HStack(spacing: 14) {
                    Circle()
                        .fill(Theme.accent.opacity(0.2))
                        .frame(width: 52, height: 52)
                        .overlay {
                            Image(systemName: "person.fill")
                                .foregroundStyle(Theme.accent)
                        }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(store.cars.first?.name ?? "未绑定车辆")
                            .font(.system(size: 16, weight: .medium))
                        Text(store.cars.first?.vin ?? "—")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 18).fill(Theme.card))

                Button { showDebug = true } label: {
                    settingRow("接口原始数据", store.dumps.isEmpty ? "暂无" : "\(store.dumps.count) 项")
                }
                .buttonStyle(.plain)

                settingRow("数字钥匙", "iOS 侧不支持")
                settingRow("消息通知", "已开启")
                settingRow("关于", "Zoom iOS 1.0")

                Button {
                    UserDefaults.standard.removeObject(forKey: "access_token")
                    APIClient.shared.token = nil
                } label: {
                    Text("退出登录")
                        .font(.system(size: 15, weight: .medium))
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Color.red.opacity(0.15)))
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
                .padding(.top, 8)

                Spacer(minLength: 120)
            }
            .padding(.horizontal, 18)
        }
        .sheet(isPresented: $showDebug) {
            DebugView()
        }
    }

    private func settingRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(.system(size: 15))
            Spacer()
            Text(value).font(.system(size: 13)).foregroundStyle(.secondary)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.card))
    }
}
