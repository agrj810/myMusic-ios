import SwiftUI

@main
@MainActor
struct MyMusicApp: App {
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .onAppear {
                    LocalLibrary.ensureDirectories()
                    model.loadInitial()
                }
        }
    }
}
