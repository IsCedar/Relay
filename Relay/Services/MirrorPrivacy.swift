import AppKit
import Combine

@MainActor
final class MirrorPrivacy: NSObject, ObservableObject {
    static let shared = MirrorPrivacy()

    @Published private(set) var paused = true
    private var locked = false
    private var asleep = false
    private var inactive = false
    private var resume: Task<Void, Never>?
    private let accessible: () -> Bool

    override convenience init() {
        self.init(accessible: {
            guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
                  session[kCGSessionOnConsoleKey] as? Bool == true,
                  session[kCGSessionLoginDoneKey] as? Bool == true else { return false }
            // WindowServer normally omits the lock flag in an unlocked session.
            guard let locked = session["CGSSessionScreenIsLocked"] else { return true }
            return locked as? Bool == false
        })

        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            workspace.addObserver(self, selector: #selector(handle), name: name, object: nil)
        }
        for name in [Self.didLock, Self.didUnlock] {
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(handle), name: name, object: nil, suspensionBehavior: .deliverImmediately
            )
        }
        NotificationCenter.default.addObserver(self, selector: #selector(handle),
                                               name: NSApplication.didBecomeActiveNotification, object: nil)
    }

    init(accessible: @escaping () -> Bool) {
        self.accessible = accessible
        super.init()
        recheck()
    }

    private static let didLock = Notification.Name("com.apple.screenIsLocked")
    private static let didUnlock = Notification.Name("com.apple.screenIsUnlocked")

    @objc nonisolated func handle(_ event: Notification) {
        let name = event.name
        if Thread.isMainThread {
            MainActor.assumeIsolated { update(name) }
        } else {
            DispatchQueue.main.async { [weak self] in self?.update(name) }
        }
    }

    private func update(_ name: Notification.Name) {
        switch name {
        case Self.didLock: locked = true
        case Self.didUnlock: locked = false
        case NSWorkspace.willSleepNotification: asleep = true
        case NSWorkspace.didWakeNotification: asleep = false
        case NSWorkspace.sessionDidResignActiveNotification: inactive = true
        case NSWorkspace.sessionDidBecomeActiveNotification: inactive = false
        default: break
        }

        if locked || asleep || inactive || !paused {
            recheck()
        } else if paused {
            // The login window can report wake before the session and lock state settle.
            resume?.cancel()
            resume = Task { [weak self] in
                for _ in 0..<5 {
                    do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                    guard let self, self.paused else { return }
                    self.recheck()
                }
            }
        }
    }

    func recheck() {
        let blocked = locked || asleep || inactive
        if blocked { resume?.cancel() }
        let shouldPause = blocked || !accessible()
        if shouldPause != paused { paused = shouldPause }
    }
}
