import SwiftUI

extension Notification.Name {
    static let manageConnection = Notification.Name("Relay.manageConnection")
}

struct RelaySettings: View {
    @AppStorage("phone") private var phone = ""
    @AppStorage("model") private var model = ""
    @AppStorage("mirror.autoConnect") private var autoConnect = true
    @AppStorage("mirror.audio") private var audio = true
    @AppStorage("mirror.clipboard") private var clipboard = false
    @AppStorage("mirror.maxSize") private var maxSize = 1920
    @AppStorage("mirror.maxFps") private var maxFps = 60
    @AppStorage(PhoneWindow.pinnedKey) private var pinned = false
    @AppStorage("control.rightClickPresses") private var rightClickPresses = false
    @AppStorage(FilePush.receivedKey) private var receivedPath = ""
    @AppStorage(FilePush.removeKey) private var removeFromPhone = true
    @AppStorage("transfer.outboxHintDismissed") private var outboxHintDismissed = false
    @State private var language = Bundle.main.preferredLocalizations.first == "zh-Hans" ? "zh-Hans" : "en"

    var body: some View {
        TabView {
            general.tabItem { Label("General", systemImage: "gearshape") }
            mirror.tabItem { Label("Mirror", systemImage: "iphone") }
            controls.tabItem { Label("Controls", systemImage: "trackpad") }
            files.tabItem { Label("Files", systemImage: "folder") }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 420)
    }

    private var general: some View {
        Form {
            Section {
                HStack {
                    Label(phone.isEmpty ? String(localized: "No phone added") : Device.displayName(model), systemImage: "iphone")
                        .lineLimit(1)
                    Spacer()
                    Button("Manage Connection…") {
                        NotificationCenter.default.post(name: .manageConnection, object: nil)
                    }
                }
                Toggle("Connect to the remembered phone when Relay opens", isOn: $autoConnect)
            } header: {
                Text("Phone")
            } footer: {
                Text("Managing the connection stops mirroring.")
            }
            Section {
                Picker("Language", selection: $language) {
                    Text(verbatim: "简体中文").tag("zh-Hans")
                    Text(verbatim: "English").tag("en")
                }
                // Without a choice the system picks: Simplified Chinese when the Mac prefers it, else English.
                .onChange(of: language) { _, value in UserDefaults.standard.set([value], forKey: "AppleLanguages") }
            } footer: {
                Text("Takes effect after you quit and reopen Relay.")
            }
        }
    }

    private var mirror: some View {
        Form {
            Section {
                Picker("Quality", selection: $maxSize) {
                    Text("Smooth (1280)").tag(1280)
                    Text("Balanced (1920)").tag(1920)
                    Text("Sharp (phone's resolution)").tag(0)
                }
                Picker("Frame rate", selection: $maxFps) {
                    Text("30 fps").tag(30)
                    Text("60 fps").tag(60)
                }
                Toggle("Play the phone's audio on the Mac", isOn: $audio)
                Toggle("Sync text copied on the phone to the Mac", isOn: $clipboard)
            } header: {
                Text("Video and Audio")
            } footer: {
                Text("These take effect the next time mirroring starts. Lower the quality and frame rate over wireless or if the video stutters. Syncing replaces the Mac clipboard.")
            }
            Section("Window") {
                // The window applies its level when set; defaults alone would not reach an open window.
                Toggle("Keep on Top", isOn: Binding(get: { pinned }, set: { value in
                    pinned = value
                    NSApp.windows.compactMap { $0 as? PhoneWindow }.forEach { $0.pinned = value }
                }))
            }
        }
    }

    private var controls: some View {
        Form {
            Section {
                LabeledContent("Tap", value: String(localized: "Click"))
                LabeledContent("Touch and hold", value: rightClickPresses ? String(localized: "Hold the button or right-click") : String(localized: "Hold the button"))
                LabeledContent("Swipe", value: String(localized: "Two-finger swipe"))
                LabeledContent("Zoom", value: String(localized: "Pinch"))
                LabeledContent("Back", value: rightClickPresses ? String(localized: "Esc or ⌘3") : String(localized: "Right-click, Esc or ⌘3"))
                LabeledContent("Home Screen", value: "⌘1")
                LabeledContent("Recents", value: "⌘2")
                LabeledContent("Copy / paste text", value: "⌘C / ⌘V")
            } header: {
                Text("Gestures")
            } footer: {
                Text("Two-finger swipes and pinches move fingers on the phone's screen the same way; the phone handles momentum, paging and zoom.")
            }
            Section {
                Picker("Right-click", selection: $rightClickPresses) {
                    Text("Back").tag(false)
                    Text("Touch and hold").tag(true)
                }
            }
            Section {
                EmptyView()
            } header: {
                Text("Switching")
            } footer: {
                Text("While mirroring, the phone's screen is off but not locked. Press a volume key twice on the phone to use it there; returning to the Mac needs Touch ID or the Mac password. Pressing the power button locks the phone and ends mirroring.")
            }
        }
    }

    private var files: some View {
        Form {
            Section {
                LabeledContent("Files dropped on the mirror", value: String(localized: "Download/Relay on the phone"))
                LabeledContent("Files put in \(FilePush.outboxName) on the phone", value: String(localized: "\(FilePush.receivedLabel) on the Mac"))
            } header: {
                Text("Locations")
            } footer: {
                Text("\(FilePush.outboxName) is in Download/Relay on the phone. Its files move only while mirroring.")
            }
            Section {
                HStack {
                    Text("Save to")
                    Spacer()
                    Text(FilePush.receivedLabel).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Button("Choose…", action: chooseFolder)
                }
                if !receivedPath.isEmpty {
                    Button("Reset to \(FilePush.defaultReceivedLabel)") { receivedPath = "" }
                }
                Picker("After it reaches the Mac", selection: $removeFromPhone) {
                    Text("Delete it from the phone").tag(true)
                    Text("Move it to \(FilePush.sentName) on the phone").tag(false)
                }
                Button("Open in Finder") {
                    try? FileManager.default.createDirectory(at: FilePush.received, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(FilePush.received)
                }
            } header: {
                Text("Receiving from the Phone")
            }
            Section {
                Button("Show the \(FilePush.outboxName) Hint Again") { outboxHintDismissed = false }
                    .disabled(!outboxHintDismissed)
            }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = FilePush.received
        guard panel.runModal() == .OK, let url = panel.url else { return }
        receivedPath = url == FilePush.defaultReceived ? "" : url.path
    }
}
