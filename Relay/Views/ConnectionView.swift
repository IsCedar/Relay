import LocalAuthentication
import SwiftUI

@MainActor final class ReopenRequest {
    static let notification = Notification.Name("Relay.reopen")
    var handled = false
}

struct ConnectionView: View {
    let host: PhoneWindow
    private enum Step { case launch, welcome, debugging, usb, handoff, files, wireless, manage, mirroring, idle }

    @State private var step = Step.launch
    @State private var manual = false
    @State private var confirmForget = false
    @AppStorage("mirror.autoConnect") private var autoConnect = true
    @AppStorage("phone") private var serial = ""
    @AppStorage("model") private var model = ""
    @State private var devices: [Device] = []
    @State private var wireless: String?
    @State private var address = ""
    @State private var code = ""
    @State private var pairing = false
    @State private var message = ""
    @State private var busy = false
    @State private var connecting = false
    @State private var verifying = false
    @AppStorage(PhoneWindow.handoffPendingKey) private var handoffPending = false
    @State private var retryAfter = Date.distantPast
    @State private var bridge = Bridge()

    @AppStorage("mirror.audio") private var audio = true
    @AppStorage("mirror.clipboard") private var clipboard = false
    @AppStorage("mirror.maxSize") private var maxSize = 1920
    @AppStorage("mirror.maxFps") private var maxFps = 60
    @State private var session = false

    private var wired: Bool {
        devices.contains { $0.usb && $0.id == serial && $0.state == "device" }
    }

    private var name: String { Device.displayName(model) }

    private func startMirror() {
        if session {
            reveal()
            return
        }
        guard !serial.isEmpty, !verifying else { return }
        let device = wired ? serial : (wireless ?? serial)
        guard handoffPending else { open(device); return }
        verifying = true
        Task {
            defer { verifying = false }
            let state = await PhonePower.read(device: device, using: bridge)
            // A locked phone has to be unlocked on the phone itself, which already proves its owner has it.
            if state.power != .asleep && !state.keyguardLocked {
                let approved = try? await LAContext().evaluatePolicy(
                    .deviceOwnerAuthentication, localizedReason: String(localized: "continue using the phone on the Mac"))
                guard approved == true else {
                    if step == .launch { step = .manage }
                    return
                }
            }
            handoffPending = false
            if !session { open(device) }
        }
    }

    private func open(_ device: String) {
        clearFields()
        pairing = false
        manual = false
        session = true
        step = .mirroring
        host.start(device: device, serial: serial, model: model,
                   options: .init(audio: audio, clipboard: clipboard, maxSize: maxSize, maxFps: maxFps)) {
            session = false
            step = .idle
        }
    }

    private func reveal() {
        step = .mirroring
        host.showSession()
        bringForward()
    }

    private func bringForward() {
        if host.isMiniaturized { host.deminiaturize(nil) }
        host.makeKeyAndOrderFront(nil)
    }

    private func reopen(_ request: ReopenRequest) {
        guard !request.handled else { return }
        request.handled = true
        if session {
            reveal()
        } else if step == .idle && autoConnect && !serial.isEmpty {
            startMirror()
        } else {
            if step == .idle { step = serial.isEmpty ? .welcome : .manage }
            bringForward()
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            switch step {
            case .idle:
                EmptyView()
            case .launch, .mirroring:
                ProgressView("Connecting to \(name)…")
            case .welcome:
                GuideView(page: .welcome) { next(.debugging) }
            case .debugging:
                GuideView(page: .debugging) { next(.usb) }
            case .usb:
                GuideView(page: .cable) { usbSetup }
            case .handoff:
                GuideView(page: .handoff) { next(.files) }
            case .files:
                GuideView(page: .files) { next(.wireless) }
            case .wireless, .manage:
                connection
            }
            if !message.isEmpty && step != .mirroring {
                Text(message).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeInOut(duration: 0.2), value: step)
        .task(id: step) {
            if step == .launch {
                if serial.isEmpty { step = .welcome; return }
                guard autoConnect else { step = .manage; return }
                startMirror()
                return
            }
            guard step == .usb || step == .wireless || step == .manage else { return }
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: ReopenRequest.notification)) { note in
            if let request = note.object as? ReopenRequest { reopen(request) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .manageConnection)) { _ in
            if session && host.handedToPhone {
                // Ending the session would let a fresh one start without the Mac owner's authentication.
                host.showSetup()
            } else {
                host.endSession()
            }
            step = serial.isEmpty ? .usb : .manage
            bringForward()
        }
        .alert("Forget \(name)?", isPresented: $confirmForget) {
            Button("Cancel", role: .cancel) {}
            Button("Forget", role: .destructive) {
                host.endSession()
                handoffPending = false
                serial = ""
                model = ""
                wireless = nil
                clearFields()
                pairing = false
                manual = false
                step = .usb
            }
        } message: {
            Text("This removes the phone from Relay. To revoke debugging access, use Developer options on the phone.")
        }
    }

    private func next(_ target: Step) -> some View {
        Button("Continue") { step = target }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
    }

    @ViewBuilder private var usbSetup: some View {
        if devices.contains(where: { $0.usb && $0.state == "device" }) {
            ForEach(devices.filter { $0.usb && $0.state == "device" }, id: \.id) { phone in
                Button(String(localized: "Use \(Device.displayName(phone.model))")) {
                    model = phone.model
                    serial = phone.id
                    retryAfter = .distantPast
                    message = ""
                    step = .handoff
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
            }
        } else if message.isEmpty {
            ProgressView(devices.contains(where: { $0.state == "unauthorized" }) ? String(localized: "Waiting for permission on the phone…") : String(localized: "Waiting for a USB connection…"))
        }
    }

    private var connection: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 0)
            MiniPhone(width: 60) { HomeScreen() }
                .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text(step == .wireless ? String(localized: "Set Up Wireless Connection") : name).font(.title2.bold())
                Text(wireless == nil
                     ? String(localized: "Connect the phone and the Mac to the same network and turn on wireless debugging in Developer options to mirror without a cable.")
                     : String(localized: "Wireless connection is ready. You can unplug the cable."))
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            card {
                status("cable.connector", "USB", connected: wired)
                Divider().padding(.leading, 44)
                status("wifi", String(localized: "Wireless debugging"), connected: wireless != nil)
            }
            if wireless == nil { wirelessHelp }
            Spacer(minLength: 0)
            if wired || wireless != nil || session {
                Button(action: startMirror) {
                    Text(session ? String(localized: "Back") : step == .wireless && wireless == nil ? String(localized: "Mirror over USB First") : String(localized: "Start Mirroring"))
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
            Button("Forget This Phone") { confirmForget = true }
                .buttonStyle(.plain)
                .font(.callout)
                .foregroundStyle(.red.opacity(0.85))
                .padding(.bottom, 8)
        }
    }

    @ViewBuilder private var wirelessHelp: some View {
        if manual {
            card {
                VStack(spacing: 10) {
                    Picker("Connect with", selection: $pairing) {
                        Text("Address").tag(false)
                        Text("Pairing code").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    .onChange(of: pairing) { _, _ in clearFields() }
                    field(TextField(pairing ? String(localized: "IP address and port from the pairing dialog") : String(localized: "IP address and port from the wireless debugging page"), text: $address))
                    if pairing { field(SecureField("Six-digit pairing code", text: $code)) }
                    HStack {
                        Button("Cancel") { manual = false; clearFields() }
                        Spacer()
                        if connecting { ProgressView().controlSize(.small) }
                        Button(pairing ? String(localized: "Pair") : String(localized: "Connect")) { Task { await connect() } }
                            .buttonStyle(.borderedProminent)
                            .disabled(connecting || !Device.endpoint(address) || (pairing && !code.wholeMatchOfDigits))
                    }
                }
                .padding(12)
            }
            Text("If the Mac asks for Local Network access, allow it.").font(.footnote).foregroundStyle(.tertiary)
        } else {
            Button("Not connecting? Enter the address manually") { manual = true }
                .buttonStyle(.link)
                .font(.callout)
        }
    }

    private func card(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0, content: content)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func field(_ input: some View) -> some View {
        input
            .textFieldStyle(.plain)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
    }

    private func clearFields() {
        address = ""
        code = ""
        message = ""
    }

    private func status(_ icon: String, _ name: String, connected: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(.secondary).frame(width: 20)
            Text(name)
            Spacer()
            Text(connected ? String(localized: "Connected") : String(localized: "Not connected"))
                .foregroundStyle(connected ? Color.green : Color.secondary)
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
    }

    private func refresh() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let listing = try await bridge.run(["devices", "-l"])
            try Task.checkCancellation()
            devices = Device.parse(listing)
            guard !serial.isEmpty else { message = ""; return }
            let current = serial
            let id = await bridge.wirelessID(serial: current, devices: devices)
            // The device may have been forgotten while the lookup ran.
            guard serial == current else { return }
            wireless = id
            if wireless != nil { clearFields(); pairing = false; manual = false; return }
            guard !manual, !Task.isCancelled, Date() >= retryAfter else { return }
            retryAfter = Date().addingTimeInterval(15)
            let services = try await bridge.run(["mdns", "services"])
            for target in Device.services(services, serial: serial).reversed() {
                guard !Task.isCancelled, !manual else { return }
                do {
                    try await verify(target)
                    return
                } catch {
                    if !Task.isCancelled { message = error.localizedDescription }
                }
            }
        } catch {
            if !Task.isCancelled { message = error.localizedDescription }
        }
    }

    private func verify(_ target: String) async throws {
        let result = try await bridge.run(["connect", target])
        guard result.contains("connected to") else { throw Bridge.Failure(result) }
        let id = try await bridge.run(["-s", target, "shell", "getprop", "ro.serialno"])
        guard id == serial else { throw Bridge.Failure(String(localized: "This address belongs to another device. Check the phone.")) }
        wireless = target
        manual = false
        clearFields()
    }

    private func connect() async {
        guard !connecting else { return }
        connecting = true
        defer { connecting = false }
        // The 3-second refresh shares the adb bridge; wait for it instead of dropping the click.
        while busy { try? await Task.sleep(for: .milliseconds(100)) }
        busy = true
        defer { busy = false }
        do {
            if pairing {
                let secret = code
                code = ""
                let result = try await bridge.run(["pair", address], input: secret)
                guard result.contains("Successfully paired") else { throw Bridge.Failure(String(localized: "Pairing failed. Get a new pairing code and try again.")) }
                manual = false
                pairing = false
                address = ""
                retryAfter = .distantPast
            } else {
                try await verify(address)
            }
        } catch {
            if !Task.isCancelled { message = error.localizedDescription }
        }
    }
}

private extension String {
    var wholeMatchOfDigits: Bool {
        utf8.count == 6 && utf8.allSatisfy { (48...57).contains($0) }
    }
}
