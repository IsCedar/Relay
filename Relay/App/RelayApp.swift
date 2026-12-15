import SwiftUI

@main struct Relay: App {
    @NSApplicationDelegateAdaptor(RelayDelegate.self) private var delegate

    init() { SingleInstance.enforce() }

    var body: some Scene {
        Settings { RelaySettings() }
    }
}

final class RelayDelegate: NSObject, NSApplicationDelegate {
    private var setup: SetupWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let window = SetupWindow()
        setup = window
        window.makeKeyAndOrderFront(nil)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        for case let phone as PhoneWindow in sender.windows where phone.contentView != nil {
            phone.close()
        }
        return MirrorShutdown.shared.terminate {
            sender.reply(toApplicationShouldTerminate: true)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        let request = ReopenRequest()
        NotificationCenter.default.post(name: ReopenRequest.notification, object: request)
        if !request.handled { setup?.makeKeyAndOrderFront(nil) }
        return false
    }
}
