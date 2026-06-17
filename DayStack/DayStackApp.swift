import SwiftUI

@main
struct DayStackApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var store = DayStackStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .onChange(of: scenePhase) { _, phase in
                    if phase != .active {
                        store.flushPendingSave()
                    }
                }
        }
    }
}
