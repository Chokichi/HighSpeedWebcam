import SwiftUI

@main
struct HighSpeedWebCamApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .windowResizability(.contentSize)
        .defaultSize(width: 480, height: 520)
        .commands {
            CommandGroup(replacing: .newItem) { }
        }
    }
}
