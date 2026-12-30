import SwiftUI

@main
struct OmniDashApp: App {
    @StateObject private var coordinator = AppCoordinator()

    var body: some Scene {
        WindowGroup {
            CockpitRootView(coordinator: coordinator)
                .preferredColorScheme(coordinator.solarPeriod == .day ? .light : .dark)
                .onAppear {
                    coordinator.bootstrap()
                }
                .onDisappear {
                    coordinator.shutdown()
                }
        }
    }
}
