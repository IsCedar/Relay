import AppKit

@MainActor enum SingleInstance {
    static func enforce() {
        _ = lock
    }

    // Keep the descriptor open until process exit. Removing the file would let
    // another launch lock a different inode while this process still owns it.
    private static let lock: Int32 = {
        let identifier = Bundle.main.bundleIdentifier ?? "local.relay.android"
        let file = FileManager.default.temporaryDirectory.appending(path: identifier + ".lock")
        let flags = O_RDWR | O_CREAT | O_EXLOCK | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW
        while true {
            let descriptor = open(file.path, flags, S_IRUSR | S_IWUSR)
            if descriptor >= 0 { return descriptor }
            let error = errno
            if error == EINTR { continue }
            if error == EWOULDBLOCK {
                let owner = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
                    .first { $0.processIdentifier != getpid() && !$0.isTerminated }
                owner?.activate(options: [])
                exit(EXIT_SUCCESS)
            }
            let alert = NSAlert(error: NSError(domain: NSPOSIXErrorDomain, code: Int(error)))
            alert.messageText = String(localized: "Couldn't create Relay's launch lock")
            alert.runModal()
            exit(EXIT_FAILURE)
        }
    }()
}
