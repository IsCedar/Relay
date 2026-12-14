import AppKit

@MainActor final class MirrorShutdown {
    static let shared = MirrorShutdown()

    // A closed window can still be removing its ADB forward while another opens.
    private var pending = 0
    private var terminating = false
    private var reply: (() -> Void)?

    func begin() -> Bool {
        guard !terminating, !Task.isCancelled else { return false }
        pending += 1
        return true
    }

    func end() {
        pending -= 1
        if pending == 0 { finish() }
    }

    func terminate(reply: @escaping () -> Void) -> NSApplication.TerminateReply {
        terminating = true
        guard pending > 0 else { return .terminateNow }
        if self.reply == nil {
            self.reply = reply
            // AppKit can wait in a nested modal loop that blocks main-queue tasks.
            let deadline = Timer(timeInterval: 2, repeats: false) { _ in
                MainActor.assumeIsolated { self.finish() }
            }
            RunLoop.main.add(deadline, forMode: .modalPanel)
            RunLoop.main.add(deadline, forMode: .default)
        }
        return .terminateLater
    }

    private func finish() {
        let completion = reply
        reply = nil
        completion?()
    }
}
