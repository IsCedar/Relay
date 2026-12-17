import SwiftUI
import AVFoundation

struct MirrorView: View {
    let device: String
    let serial: String
    let options: VideoStream.Options
    let phone: PhoneActions
    @State private var screen = Screen()
    @State private var size = CGSize(width: 9, height: 20)
    @State private var channel: ControlChannel?
    @State private var power = PhonePower.unknown
    @State private var lastConfirmation: ContinuousClock.Instant?
    @State private var audioAvailable: Bool?
    @State private var reconnecting = false
    @State private var ready = false
    @State private var errorText: String?
    @State private var attempt = 0
    @State private var installed = FileManager.default.fileExists(atPath: VideoStream.server.path)
    @State private var dropTargeted = false
    @State private var transfer: Transfer?
    @State private var transferWork: Task<Void, Error>?
    @State private var transferQueue: [TransferJob] = []
    /// Outbox files queued or being received, so repeated events for one file queue it once.
    @State private var receiving: Set<String> = []
    @AppStorage("transfer.outboxHintDismissed") private var outboxHintDismissed = false
    @State private var outboxHintClosed = false

    private static let inbox = "/sdcard/Download/Relay"

    var body: some View {
        PhoneFrame(bar: controls) {
            display.overlay { transferOverlay }
        }
        .environment(\.colorScheme, .dark)
        .task(id: monitoredChannel) {
            guard panelConfirmed, let connection = channel else { return }
            while !Task.isCancelled {
                // Separate bridges let both queries run at once inside the watchdog window.
                async let panelReading = PhysicalDisplay.read(device: connection.device, using: Bridge())
                async let stateReading = PhonePower.read(device: connection.device, using: Bridge())
                let (panel, state) = await (panelReading, stateReading)
                guard !Task.isCancelled, channel === connection else { return }
                if panel == .unknown || state.power == .unknown {
                    pause(String(localized: "Couldn't check the phone's state."))
                    return
                }
                // The power key sleeps and locks Android while the panel is already off.
                if state.power == .asleep || state.keyguardLocked {
                    pause(String(localized: "The phone is locked. Unlock it on the phone first."))
                    return
                }
                if panel != .off {
                    pause(String(localized: "The phone is in use."))
                    return
                }
                lastConfirmation = .now
                try? await Task.sleep(for: .milliseconds(650))
            }
        }
        .task(id: monitoredChannel) {
            guard panelConfirmed, let connection = channel else { return }
            while !Task.isCancelled {
                if await VolumeHandoff.waitForDoublePress(device: connection.device) {
                    guard !Task.isCancelled, channel === connection else { return }
                    pause(String(localized: "Switched to the phone."))
                    return
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .task(id: monitoredChannel) {
            guard panelConfirmed, let connection = channel else { return }
            while !Task.isCancelled {
                do {
                    for try await line in FilePush.watchOutbox(device: connection.device) {
                        if let name = FilePush.outboxFile(line) { fetch(name) }
                    }
                } catch {}
                // A dropped watch restarts; its listing picks up whatever arrived meanwhile.
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .task(id: lastConfirmation) {
            guard let deadline = lastConfirmation, let connection = channel else { return }
            do { try await Task.sleep(until: deadline + .seconds(2), clock: .continuous) }
            catch { return }
            guard !Task.isCancelled, channel === connection,
                  lastConfirmation == deadline else { return }
            pause(String(localized: "Checking the phone's screen timed out."))
        }
        .task(id: attempt) {
            ready = false
            errorText = nil
            guard installed, !MirrorPrivacy.shared.paused, MirrorShutdown.shared.begin() else { return }
            defer { MirrorShutdown.shared.end() }
            reconnecting = false
            do {
                try await VideoStream.mirror(device: device, serial: serial, options: options) { packet in
                    try Task.checkCancellation()
                    try await render(packet)
                }
            } catch {
                guard !Task.isCancelled, phone.window != nil else { return }
                resetDisplay()
                errorText = error.localizedDescription
            }
        }
    }

    private var display: some View {
        ZStack {
            Color.black
            Display(screen: screen, channel: ready && power != .asleep ? channel : nil, video: size,
                    dropping: { dropTargeted = $0 }, drop: receive)
            if let errorText {
                VStack {
                    Text(errorText).multilineTextAlignment(.center)
                    Button("Try Again") { attempt += 1 }
                    Button("Connection Help") { NotificationCenter.default.post(name: .manageConnection, object: nil) }
                }.padding()
            } else if !installed {
                VStack(spacing: 12) {
                    Text("Mirroring needs scrcpy-server 4.0")
                    Button("Download from GitHub and Verify") {
                        Task {
                            do {
                                try await VideoStream.install()
                                installed = true
                                attempt += 1
                            } catch { errorText = error.localizedDescription }
                        }
                    }
                }
            } else if power == .asleep {
                Button(action: wakePhone) {
                    VStack(spacing: 14) {
                        Image(systemName: "moon.zzz.fill").font(.largeTitle)
                        Text("The phone is asleep").font(.headline)
                        Text("Click to wake it").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.black)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else if !ready {
                ProgressView(connectionMessage)
            }
        }
    }

    private var transferOverlay: some View {
        ZStack(alignment: .top) {
            if dropTargeted {
                ZStack {
                    Color.black.opacity(0.6)
                    VStack(spacing: 10) {
                        Image(systemName: "square.and.arrow.down").font(.system(size: 34))
                        Text("Drop to send to the phone").font(.headline)
                        Text("Files go to Download/Relay").font(.callout).foregroundStyle(.secondary)
                    }
                }
                .allowsHitTesting(false)
            }
            if let transfer {
                TransferBanner(transfer: transfer) { openInbox() } cancel: { transferWork?.cancel() }
                    .padding(10)
                    .transition(.move(edge: .top).combined(with: .opacity))
            } else if showsOutboxHint {
                OutboxHint {
                    outboxHintClosed = true
                    Task { try? await FilePush.openFolder(FilePush.outbox, device: device) }
                } close: { outboxHintClosed = true } silence: { outboxHintDismissed = true }
                    .padding(10)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.easeInOut(duration: 0.25), value: dropTargeted)
        .animation(.easeInOut(duration: 0.3), value: transfer?.id)
        .animation(.easeInOut(duration: 0.3), value: showsOutboxHint)
    }

    /// Shown while the outbox is watched, so the folder it names is already in place.
    private var showsOutboxHint: Bool { !outboxHintDismissed && !outboxHintClosed && monitoredChannel != nil }

    /// Files arrive as URLs from Finder but as promises from Photos and similar apps, which export each
    /// one into a folder of ours when asked; the export joins the queue once written, in its original format.
    private func receive(_ pasteboard: NSPasteboard) -> Bool {
        let objects = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self, NSURL.self],
                                             options: [.urlReadingFileURLsOnly: true]) ?? []
        let urls = objects.compactMap { $0 as? URL }
        let promises = objects.compactMap { $0 as? NSFilePromiseReceiver }
        if !urls.isEmpty { _ = send(urls) }
        guard !promises.isEmpty else { return !urls.isEmpty }
        let folder = FilePush.exports.appendingPathComponent(UUID().uuidString)
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else {
            return !urls.isEmpty
        }
        // The banner shows at once: an export can take a while, such as an iCloud video being downloaded.
        beginTransfer(named: Self.preparing, folder: false)
        guard let id = transfer?.id else { return false }
        transfer?.count += promises.count
        transfer?.exporting += promises.count
        for promise in promises {
            // The export runs in the promising app; only its completion is called back, on the main queue
            // this view is isolated to.
            promise.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: .main) { url, error in
                // An export finishing after its transfer was cancelled or failed is not pushed.
                guard transfer?.id == id, transfer?.phase == .sending else {
                    if error == nil { FilePush.discardExport(url) }
                    return
                }
                transfer?.exporting -= 1
                if let error {
                    transfer?.count -= 1
                    transfer?.exportError = error.localizedDescription
                } else {
                    enqueue([url])
                }
            }
        }
        return true
    }

    private static let preparing = String(localized: "Preparing files…")

    /// Drops while a transfer runs join its queue; items are pushed one at a time in drop order.
    private func send(_ urls: [URL]) -> Bool {
        let files = urls.filter(\.isFileURL)
        guard !files.isEmpty else { return false }
        beginTransfer(named: files[0].lastPathComponent,
                      folder: (try? files[0].resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true)
        transfer?.count += files.count
        enqueue(files)
        return true
    }

    private func beginTransfer(named name: String, folder: Bool) {
        guard transfer?.phase != .sending else { return }
        transfer = Transfer(name: name, folder: folder, count: 0)
        transferQueue = []
        startTransfer()
    }

    private func enqueue(_ files: [URL]) {
        guard let id = transfer?.id else { return }
        transferQueue += files.map(TransferJob.send)
        Task {
            let bytes = await Task.detached { files.reduce(0) { $0 + FilePush.size(of: $1) } }.value
            if transfer?.id == id { transfer?.bytes += bytes }
        }
    }

    private func fetch(_ name: String) {
        guard !receiving.contains(name) else { return }
        receiving.insert(name)
        Task {
            // The app that wrote the file may still rename or remove it, as some do with a temporary save.
            try? await Task.sleep(for: .seconds(1))
            beginTransfer(named: name, folder: false)
            transfer?.count += 1
            transferQueue.append(.receive(name))
        }
    }

    private func startTransfer() {
        guard let id = transfer?.id else { return }
        let inbox = Self.inbox
        let work = Task {
            while true {
                if transferQueue.isEmpty {
                    guard let state = transfer, state.id == id, state.exporting > 0 else { break }
                    transfer?.name = Self.preparing
                    transfer?.folder = false
                    try await Task.sleep(for: .milliseconds(250))
                    continue
                }
                let job = transferQueue.removeFirst()
                guard case .send(let source) = job else {
                    if case .receive(let name) = job { try await receive(name, in: id) }
                    continue
                }
                transfer?.incoming = false
                // Naming each item just before its push also avoids the items queued ahead of it.
                let listing = try await Bridge().run(["-s", device, "shell", "mkdir -p \(inbox) && ls -1a \(inbox)"])
                let existing = listing.split(separator: "\n").map { String($0) }
                let (item, bytes) = await Task.detached {
                    (FilePush.plan([source], into: inbox, existing: existing)[0], FilePush.size(of: source))
                }.value
                try Task.checkCancellation()
                guard transfer?.id == id else { return }
                transfer?.name = (item.remote as NSString).lastPathComponent
                transfer?.folder = item.folder
                transfer?.current = item
                for try await line in FilePush.run([item], device: device) {
                    guard let fraction = FilePush.fraction(line, of: item), transfer?.id == id,
                          let state = transfer else { continue }
                    // Sizes of later drops are summed in the background, so the total may still lag.
                    let total = max(state.bytes, state.finishedBytes + bytes, 1)
                    transfer?.progress = (Double(state.finishedBytes) + Double(bytes) * fraction) / Double(total)
                }
                // The stream ends quietly rather than throwing when cancelled.
                try Task.checkCancellation()
                FilePush.discardExport(source)
                transfer?.current = nil
                transfer?.done += 1
                transfer?.finishedBytes += bytes
            }
            // Set before any suspension so a drop arriving now starts a new transfer instead of joining
            // a queue nobody drains.
            guard transfer?.id == id, let state = transfer else { return }
            if state.count == 0 {
                if let message = state.exportError { throw Bridge.Failure(message) }
                transfer = nil
                return
            }
            transfer?.progress = 1
            transfer?.phase = .sent
            if state.count > 1 {
                transfer?.name = String(localized: "\(state.count) items")
                transfer?.folder = true
            }
        }
        transferWork = work
        Task {
            do {
                try await work.value
                try await Task.sleep(for: .seconds(2))
                guard transfer?.id == id, transfer?.phase == .sent else { return }
                transfer?.phase = .openable
                try await Task.sleep(for: .seconds(6))
            } catch is CancellationError {
                guard transfer?.id == id else { return }
                abandonQueue()
                await discardPartial()
                transfer?.phase = .cancelled
                try? await Task.sleep(for: .seconds(3))
            } catch {
                guard transfer?.id == id else { return }
                abandonQueue()
                await discardPartial()
                transfer?.phase = .failed(error.localizedDescription)
                try? await Task.sleep(for: .seconds(4))
            }
            if transfer?.id == id { transfer = nil }
        }
    }

    /// Moves one outbox file to the Mac. The phone copy is removed only once the Mac holds all of it, so
    /// an interrupted transfer leaves it to be received again.
    private func receive(_ name: String, in id: UUID) async throws {
        let remote = FilePush.outbox + "/" + name
        // Only regular files are taken. One already gone was renamed or removed by its app.
        let stat = try? await Bridge().run(["-s", device, "shell", "stat -c '%F|%s' " + FilePush.quoted(remote)])
        let fields = stat?.split(separator: "|") ?? []
        guard fields.count == 2, fields[0].hasPrefix("regular"), let bytes = Int64(fields[1]) else {
            receiving.remove(name)
            if transfer?.id == id { transfer?.count -= 1 }
            return
        }
        let folder = FilePush.received
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let taken = Set(((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).map { $0.lowercased() })
        let local = folder.appendingPathComponent(FilePush.available(name, folder: false, taken: taken))
        let item = FilePush.Item(source: local, remote: remote, folder: false)
        guard transfer?.id == id else { return }
        transfer?.bytes += bytes
        transfer?.name = local.lastPathComponent
        transfer?.folder = false
        transfer?.incoming = true
        transfer?.current = item
        for try await line in FilePush.adb([["pull", remote, local.path]], device: device) {
            guard let fraction = FilePush.fraction(line, of: item), transfer?.id == id,
                  let state = transfer else { continue }
            let total = max(state.bytes, state.finishedBytes + bytes, 1)
            transfer?.progress = (Double(state.finishedBytes) + Double(bytes) * fraction) / Double(total)
        }
        try Task.checkCancellation()
        // Cleared before the removal below can suspend, so a cancel then keeps the finished file.
        transfer?.current = nil
        transfer?.received.append(local)
        let keep = UserDefaults.standard.object(forKey: FilePush.removeKey) as? Bool == false
        // A file of the same name already kept was received earlier, so replacing it loses nothing.
        let command = keep ? "mkdir -p \(FilePush.quoted(FilePush.sent)) && mv -f \(FilePush.quoted(remote)) \(FilePush.quoted(FilePush.sent))"
                           : "rm -f " + FilePush.quoted(remote)
        _ = try? await Bridge().run(["-s", device, "shell", command])
        receiving.remove(name)
        transfer?.done += 1
        transfer?.finishedBytes += bytes
    }

    /// Removes what an interrupted item left behind. adb drops a half-pushed file itself, but a pushed
    /// folder keeps the files it finished; its name was free before the transfer, so removing it cannot
    /// touch older files. A half-received file on the Mac had a free name too.
    private func discardPartial() async {
        guard let item = transfer?.current else { return }
        if transfer?.incoming == true {
            try? FileManager.default.removeItem(at: item.source)
        } else if item.folder {
            _ = try? await Bridge().run(["-s", device, "shell", "rm -rf " + FilePush.quoted(item.remote)])
        }
    }

    private func abandonQueue() {
        for case .send(let source) in transferQueue { FilePush.discardExport(source) }
        if transfer?.incoming == false, let source = transfer?.current?.source { FilePush.discardExport(source) }
        transferQueue = []
        receiving = []
    }

    private func openInbox() {
        let finished = transfer
        transfer = nil
        if let finished, finished.revealsOnMac {
            NSWorkspace.shared.activateFileViewerSelecting(finished.received)
            return
        }
        Task { try? await FilePush.openFolder(Self.inbox, device: device) }
    }

    private var panelConfirmed: Bool { lastConfirmation != nil }

    private var monitoredChannel: ObjectIdentifier? {
        panelConfirmed ? channel.map(ObjectIdentifier.init) : nil
    }

    private var connectionMessage: String {
        if channel != nil && !panelConfirmed { return String(localized: "Checking that the phone's screen is off…") }
        return reconnecting ? String(localized: "Connection lost. Looking for the phone…") : String(localized: "Connecting to the phone…")
    }

    private func pause(_ reason: String) {
        let connection = channel
        resetDisplay()
        phone.pauseForPhone(reason)
        connection?.stop()
    }

    // VideoStream waits for this callback before starting audio, clipboard or video delivery.
    private func prepare(_ connection: ControlChannel) async throws {
        channel = connection
        let bridge = Bridge()
        while true {
            let state = await PhonePower.read(device: connection.device, using: bridge)
            try checkSession(connection)
            let wasAsleep = power == .asleep
            power = state.power
            if power == .unknown {
                pause(String(localized: "Couldn't check the phone's power state."))
                throw CancellationError()
            }
            if power == .awake {
                if state.keyguardLocked {
                    pause(String(localized: "The phone is locked. Unlock it on the phone first."))
                    throw CancellationError()
                }
                if wasAsleep {
                    pause(String(localized: "The phone woke up."))
                    throw CancellationError()
                }
                break
            }
            try await Task.sleep(for: .milliseconds(800))
        }

        connection.send(Control.displayPower(on: false))
        for _ in 0..<8 {
            try await Task.sleep(for: .milliseconds(150))
            try checkSession(connection)
            let panel = await PhysicalDisplay.read(device: connection.device, using: bridge)
            try checkSession(connection)
            if panel == .off {
                lastConfirmation = .now
                return
            }
            if panel != .on { break }
        }
        pause(String(localized: "Couldn't confirm the phone's screen is off."))
        throw CancellationError()
    }

    private func checkSession(_ connection: ControlChannel) throws {
        guard !Task.isCancelled, !MirrorPrivacy.shared.paused, phone.window != nil,
              channel === connection else { throw CancellationError() }
    }

    private func wakePhone() {
        guard !MirrorPrivacy.shared.paused, !panelConfirmed, power == .asleep else { return }
        channel?.send(Control.key(.wakeUp))
    }

    private var controls: TitleBar {
        TitleBar(window: phone.window) { command in
            switch command {
            case .recent: channel?.send(Control.key(.recent))
            case .home: channel?.send(Control.key(.home))
            case .back: channel?.send(Control.key(.back))
            case .bestSize:
                Task {
                    guard let inches = await PhoneSize.read(device: device, using: Bridge()) else { return }
                    phone.window?.fitPhysical(inches: inches)
                }
            }
        }
    }

    private func resetDisplay() {
        power = .unknown
        lastConfirmation = nil
        ready = false
        channel = nil
        audioAvailable = nil
        screen.layer.isHidden = true
        screen.layer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
    }

    @MainActor private func render(_ packet: VideoStream.Packet) async throws {
        guard !Task.isCancelled, !MirrorPrivacy.shared.paused, phone.window != nil else { throw CancellationError() }
        let renderer = screen.layer.sampleBufferRenderer
        switch packet {
        case .reconnecting:
            if panelConfirmed {
                pause(String(localized: "The connection to the phone was lost."))
                throw CancellationError()
            }
            resetDisplay()
            reconnecting = true
        case .audioAvailable(let available):
            audioAvailable = available
        case .clipboard(let text):
            guard panelConfirmed else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        case .control(let connection):
            try await prepare(connection)
        case .size(let width, let height):
            guard width > 0, height > 0 else { throw Bridge.Failure(String(localized: "Invalid video size.")) }
            size = CGSize(width: width, height: height)
            phone.window?.fit(video: size)
        case .configuration(let bytes):
            renderer.flush()
            try screen.decoder.configure(bytes)
        case .frame(let bytes):
            guard panelConfirmed else { throw CancellationError() }
            if renderer.status == .failed { throw Bridge.Failure(String(localized: "Video decoding failed. Try again.")) }
            renderer.enqueue(try screen.decoder.sample(bytes))
            if !ready {
                screen.layer.isHidden = false
                ready = true
            }
        }
    }
}

private enum TransferJob {
    /// A file or folder on the Mac to push into the phone's inbox.
    case send(URL)
    /// A file in the phone's outbox to move to the Mac.
    case receive(String)
}

@MainActor private final class Screen {
    let layer = AVSampleBufferDisplayLayer()
    var decoder = H264()
}

private struct Display: NSViewRepresentable {
    let screen: Screen
    let channel: ControlChannel?
    let video: CGSize
    let dropping: (Bool) -> Void
    let drop: (NSPasteboard) -> Bool
    @AppStorage("control.rightClickPresses") private var rightClickPresses = false

    func makeNSView(context: Context) -> InputView {
        let view = InputView()
        screen.layer.videoGravity = .resizeAspect
        // A hosted layer keeps Core Animation's implicit actions, so every resize step would animate
        // the video's frame behind the window's and flicker.
        screen.layer.actions = ["bounds": NSNull(), "position": NSNull(), "frame": NSNull()]
        view.layer = screen.layer
        view.wantsLayer = true
        view.registerForDraggedTypes([.fileURL] + NSFilePromiseReceiver.readableDraggedTypes.map {
            NSPasteboard.PasteboardType($0)
        })
        return view
    }

    func updateNSView(_ view: InputView, context: Context) {
        view.channel = channel
        view.video = video
        view.dropping = dropping
        view.rightClickPresses = rightClickPresses
        view.drop = drop
    }
}
