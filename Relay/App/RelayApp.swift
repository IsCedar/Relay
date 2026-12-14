import SwiftUI

@main struct Relay: App {
    @NSApplicationDelegateAdaptor(RelayDelegate.self) private var delegate

    init() { SingleInstance.enforce() }

    var body: some Scene {
        Window("Relay", id: "connection") {
            ConnectionView()
        }
        .windowResizability(.contentSize)

        Settings { RelaySettings() }
    }
}

final class RelayDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        let request = ReopenRequest()
        NotificationCenter.default.post(name: ReopenRequest.notification, object: request)
        return !request.handled
    }
}
