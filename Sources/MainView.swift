import SwiftUI

struct MainView: View {
    @State private var tab: MainTab = .car
    @EnvironmentObject private var store: CarStore

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()

            Group {
                switch tab {
                case .car: CarHomeView()
                case .energy: EnergyView()
                case .profile: ProfileView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            VStack {
                Spacer()
                HyperosTabBar(selection: $tab)
            }
        }
        .task {
            if store.cars.isEmpty {
                await store.bootstrap()
                store.startAutoRefresh()
            }
        }
        .onDisappear { store.stopAutoRefresh() }
    }
}

/// HyperOS 4 风格悬浮底栏：整体一个半透明胶囊，选中项内嵌一个大药丸
struct HyperosTabBar: View {
    @Binding var selection: MainTab
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 0) {
            ForEach(MainTab.allCases) { item in
                let selected = item == selection

                Button {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                        selection = item
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: item.icon)
                            .font(.system(size: 21, weight: .medium))
                            .frame(height: 24)
                        Text(item.title)
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(
                        selected
                        ? (scheme == .dark ? Color.white : Color.black)
                        : Color.secondary
                    )
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 999, style: .continuous)
                                .fill(
                                    scheme == .dark
                                    ? Color.white.opacity(0.30)
                                    : Color.black.opacity(0.12)
                                )
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background {
            RoundedRectangle(cornerRadius: 999, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay {
                    RoundedRectangle(cornerRadius: 999, style: .continuous)
                        .strokeBorder(
                            Color.white.opacity(scheme == .dark ? 0.16 : 0.55),
                            lineWidth: 0.5
                        )
                }
                .shadow(color: .black.opacity(0.28), radius: 18, y: 8)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }
}
