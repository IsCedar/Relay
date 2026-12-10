import SwiftUI

@main struct Relay: App {
    var body: some Scene {
        Window("Relay", id: "connection") {
            ConnectionView()
        }
        .windowResizability(.contentSize)

        Settings { ScrollSettings() }
    }
}
