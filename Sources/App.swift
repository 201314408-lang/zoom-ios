import SwiftUI

@main
struct ZoomIOSApp: App {
    @StateObject private var store = CarStore()
    @State private var token: String? = UserDefaults.standard.string(forKey: "access_token")

    var body: some Scene {
        WindowGroup {
            Group {
                if token == nil {
                    LoginView { newToken in
                        token = newToken
                    }
                } else {
                    MainView()
                }
            }
            .environmentObject(store)
            .preferredColorScheme(.dark)
        }
    }
}

enum Theme {
    static let background = Color(red: 0.04, green: 0.04, blue: 0.05)
    static let card = Color.white.opacity(0.06)
    static let accent = Color(red: 0.55, green: 0.78, blue: 0.93)
    static let warm = Color(red: 0.95, green: 0.72, blue: 0.35)
}
