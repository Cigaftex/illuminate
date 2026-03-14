import SwiftUI

@main
struct illuminateApp: App {
    @StateObject private var controller = LightTorchController()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(controller)
        }
    }
}
