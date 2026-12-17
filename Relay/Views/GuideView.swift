import SwiftUI

/// An onboarding page in the setup window: a looping illustration, a caption and a footer.
struct GuideView<Footer: View>: View {
    enum Page { case welcome, debugging, cable, handoff, files }

    let page: Page
    @ViewBuilder let footer: Footer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        switch page {
        case .welcome:
            animated(WelcomeStep.allCases, still: .shown, timing: WelcomeStep.timing) { step in
                layout(welcome(step), title: String(localized: "Welcome to Relay"),
                       detail: String(localized: "See and use your Android phone on the Mac.\nType with the keyboard and swipe with the trackpad."))
            }
        case .debugging:
            animated(DebuggingStep.allCases, still: .on, timing: DebuggingStep.timing) { step in
                layout(debugging(step), title: String(localized: "Turn On USB Debugging"),
                       detail: String(localized: "Turn on USB debugging in the phone's Developer options."),
                       note: String(localized: "The steps differ by brand. Check your phone's manual if you're not sure."))
            }
        case .cable:
            animated(CableStep.allCases, still: .allowed, timing: CableStep.timing) { step in
                layout(cable(step), title: String(localized: "Connect and Trust This Mac"),
                       detail: String(localized: "Connect the phone to the Mac with a cable, unlock the phone and allow USB debugging in the prompt."),
                       note: String(localized: "If the prompt can't be tapped on a Xiaomi phone, also turn on USB debugging (Security settings)."))
            }
        case .handoff:
            animated(HandoffStep.allCases, still: .mac, timing: HandoffStep.timing) { step in
                layout(handoff(step),
                       title: step.onMac ? String(localized: "Press a Volume Key Twice to Switch to the Phone") : String(localized: "Use Touch ID to Return to the Mac"),
                       detail: step.onMac
                           ? String(localized: "While mirroring, the phone's screen is off but stays unlocked. Press a volume key twice quickly on the phone to use it there.")
                           : String(localized: "To come back, click Use Touch ID or Mac Password in Relay and mirroring continues on the Mac."),
                       note: String(localized: "Pressing the power button locks the phone and ends mirroring."))
            }
        case .files:
            animated(FilesStep.allCases, still: .sent, timing: FilesStep.timing) { step in
                layout(files(step), title: String(localized: "Move Files Between the Mac and the Phone"),
                       detail: String(localized: "Drop files on the mirror to send them to Download/Relay on the phone.\nWhile mirroring, files put in Download/Relay/\(FilePush.outboxName) on the phone move to \(FilePush.receivedLabel) on the Mac."),
                       note: String(localized: "Once a file reaches the Mac, the copy on the phone is deleted."))
            }
        }
    }

    // Reduce Motion shows one representative frame instead of looping.
    @ViewBuilder private func animated<Step: Equatable, Content: View>(
        _ steps: [Step], still: Step, timing: @escaping (Step) -> Animation,
        content: @escaping (Step) -> Content
    ) -> some View {
        if reduceMotion {
            content(still)
        } else {
            PhaseAnimator(steps, content: content, animation: timing)
        }
    }

    private func layout(_ art: some View, title: String, detail: String, note: String? = nil) -> some View {
        GuideLayout(title: title, detail: detail, note: note, large: page == .welcome) { art } footer: { footer }
    }

    // MARK: Welcome

    private enum WelcomeStep: CaseIterable {
        case hidden, shown, faded

        static func timing(_ step: Self) -> Animation {
            switch step {
            case .shown: .spring(duration: 0.9).delay(0.8)
            case .faded: .easeInOut(duration: 0.9).delay(1.8)
            case .hidden: .easeInOut(duration: 0.5).delay(0.4)
            }
        }
    }

    private func welcome(_ step: WelcomeStep) -> some View {
        HStack(alignment: .bottom, spacing: 18) {
            Laptop(width: 220) {
                MiniPhone(width: 220 * 0.19) { HomeScreen() }
                    .scaleEffect(step == .hidden ? 0.6 : 1)
                    .opacity(step == .shown ? 1 : 0)
            }
            MiniPhone(width: 56) {
                ZStack {
                    HomeScreen()
                    Color.black.opacity(step == .hidden ? 0 : 1)
                }
            }
        }
    }

    // MARK: USB debugging

    private enum DebuggingStep: CaseIterable {
        case off, tap, on

        static func timing(_ step: Self) -> Animation {
            switch step {
            case .tap: .easeOut(duration: 0.25).delay(0.9)
            case .on: .spring(duration: 0.35).delay(0.15)
            case .off: .easeInOut(duration: 0.3).delay(1.8)
            }
        }
    }

    private func debugging(_ step: DebuggingStep) -> some View {
        MiniPhone(width: 160) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Developer options").font(.system(size: 14, weight: .bold)).padding(.bottom, 4)
                placeholder(70)
                placeholder(48)
                HStack {
                    Text("USB debugging").font(.system(size: 11, weight: .medium))
                    Spacer()
                    Capsule().fill(step == .on ? Color.green : Color.gray.opacity(0.5))
                        .frame(width: 26, height: 15)
                        .overlay(alignment: step == .on ? .trailing : .leading) {
                            Circle().fill(.white).padding(2)
                        }
                        .overlay {
                            Circle().fill(.white.opacity(step == .tap ? 0.35 : 0))
                                .frame(width: 30, height: 30)
                                .scaleEffect(step == .tap ? 1 : 0.4)
                        }
                }
                .padding(.horizontal, 8)
                .frame(height: 30)
                .background(Color.accentColor.opacity(0.3), in: RoundedRectangle(cornerRadius: 7))
                placeholder(60)
                placeholder(80)
                placeholder(40)
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(white: 0.12))
        }
    }

    private func placeholder(_ width: CGFloat) -> some View {
        Capsule().fill(.white.opacity(0.22)).frame(width: width, height: 6)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
    }

    // MARK: Cable

    private enum CableStep: CaseIterable {
        case unplugged, plugged, prompt, allowed

        static func timing(_ step: Self) -> Animation {
            switch step {
            case .plugged: .spring(duration: 0.5).delay(0.9)
            case .prompt: .easeOut(duration: 0.3).delay(0.5)
            case .allowed: .easeOut(duration: 0.2).delay(0.9)
            case .unplugged: .easeInOut(duration: 0.5).delay(1.4)
            }
        }
    }

    private func cable(_ step: CableStep) -> some View {
        let phoneBottom: CGFloat = 125 + 110 * 2.05 / 2
        // The plug's tip slides under the phone, which is drawn on top and hides it.
        let plugTop = phoneBottom - 8 + (step == .unplugged ? 30 : 0)
        return ZStack {
            Cable(start: CGPoint(x: 225, y: plugTop + 34), end: CGPoint(x: 158, y: 301))
                .stroke(Color(white: 0.75), style: StrokeStyle(lineWidth: 4, lineCap: .round))
            VStack(spacing: 0) {
                Rectangle().fill(Color(white: 0.6)).frame(width: 10, height: 8)
                RoundedRectangle(cornerRadius: 3).fill(Color(white: 0.85)).frame(width: 16, height: 26)
            }
            .position(x: 225, y: plugTop + 17)
            Laptop(width: 150) { Color(white: 0.16) }
                .position(x: 85, y: 260)
            MiniPhone(width: 110) {
                ZStack {
                    Color.black
                    if step != .unplugged { HomeScreen() }
                    if step == .prompt || step == .allowed {
                        Color.black.opacity(0.45)
                        VStack(spacing: 8) {
                            Text("Allow USB debugging?").font(.system(size: 8, weight: .semibold)).lineLimit(1).fixedSize()
                            HStack(spacing: 6) {
                                Text("Cancel").foregroundStyle(.secondary)
                                Text("Allow")
                                    .foregroundStyle(step == .allowed ? Color.white : Color.accentColor)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(step == .allowed ? 1 : 0),
                                                in: Capsule())
                            }
                            .font(.system(size: 8))
                        }
                        .padding(8)
                        .background(Color(white: 0.2), in: RoundedRectangle(cornerRadius: 8))
                        .padding(.horizontal, 6)
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                    }
                }
            }
            .position(x: 225, y: 125)
        }
    }

    // MARK: Handoff

    private enum HandoffStep: CaseIterable {
        case mac, firstPress, released, secondPress, phone, verified

        var onMac: Bool { self != .phone && self != .verified }

        static func timing(_ step: Self) -> Animation {
            switch step {
            case .firstPress: .easeOut(duration: 0.12).delay(2.2)
            case .released, .secondPress: .easeOut(duration: 0.12).delay(0.12)
            case .phone: .spring(duration: 0.6).delay(0.3)
            case .verified: .easeOut(duration: 0.3).delay(2.2)
            case .mac: .spring(duration: 0.6).delay(0.6)
            }
        }
    }

    private func handoff(_ step: HandoffStep) -> some View {
        let laptop: CGFloat = step.onMac ? 220 : 110
        let pressed = step == .firstPress || step == .secondPress
        return HStack(alignment: .bottom, spacing: 18) {
            Laptop(width: laptop) {
                if step.onMac {
                    MiniPhone(width: laptop * 0.19) { HomeScreen() }
                } else {
                    Image(systemName: "touchid")
                        .font(.system(size: laptop * 0.16))
                        .foregroundStyle(step == .verified ? Color.green : Color.secondary)
                        .scaleEffect(step == .verified ? 1.15 : 1)
                }
            }
            MiniPhone(width: step.onMac ? 56 : 120, volumePressed: pressed) {
                ZStack {
                    HomeScreen()
                    Color.black.opacity(step.onMac ? 1 : 0)
                }
            }
            .overlay(alignment: .topTrailing) {
                if step == .firstPress || step == .released || step == .secondPress {
                    Text(step == .secondPress ? "2" : "1")
                        .font(.headline)
                        .foregroundStyle(.tint)
                        .offset(x: 18, y: step.onMac ? 22 : 50)
                }
            }
        }
    }
}

extension GuideView {
    // MARK: Files

    private enum FilesStep: CaseIterable {
        case sending, sent, receiving, received

        var fromMac: Bool { self == .sending || self == .sent }
        var onPhone: Bool { self == .sent || self == .receiving }

        static func timing(_ step: Self) -> Animation {
            switch step {
            case .sent, .received: .easeInOut(duration: 0.9).delay(0.8)
            case .receiving, .sending: .easeInOut(duration: 0.25).delay(1.2)
            }
        }
    }

    private func files(_ step: FilesStep) -> some View {
        HStack(alignment: .bottom, spacing: 18) {
            Laptop(width: 220) { MiniPhone(width: 220 * 0.19) { HomeScreen() } }
            MiniPhone(width: 56) { Color.black }
        }
        .overlay {
            // Centres of the laptop screen and the phone, measured from the middle of the row.
            Image(systemName: step.fromMac ? "doc.fill" : "photo.fill")
                .font(.system(size: 26))
                .foregroundStyle(.tint)
                .offset(x: step.onPhone ? 119 : -37, y: step.onPhone ? 6 : -4)
        }
    }
}

/// The page layout shared by onboarding and the mirror's pause screen:
/// an illustration scaled to the free space, a caption, and a footer.
struct GuideLayout<Art: View, Footer: View>: View {
    let title: String
    let detail: String
    var note: String?
    var large = false
    @ViewBuilder let art: Art
    @ViewBuilder let footer: Footer

    var body: some View {
        VStack(spacing: 0) {
            // The art is drawn on a fixed canvas and scaled to the space the window leaves for it.
            GeometryReader { proxy in
                art.frame(width: Canvas.width, height: Canvas.height)
                    .scaleEffect(min(1.2, proxy.size.width / Canvas.width, proxy.size.height / Canvas.height))
                    .frame(width: proxy.size.width, height: proxy.size.height)
            }
            .accessibilityHidden(true)
            VStack(spacing: 10) {
                Text(title).font(large ? .largeTitle.bold() : .title2.bold())
                    .contentTransition(.opacity)
                Text(detail).foregroundStyle(.secondary)
                    .contentTransition(.opacity)
                    .fixedSize(horizontal: false, vertical: true)
                if let note {
                    Text(note).font(.footnote).foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(minHeight: 130, alignment: .top)
            footer.frame(minHeight: 64, alignment: .top)
        }
        .multilineTextAlignment(.center)
        .padding(.bottom, 12)
    }
}

private enum Canvas {
    static let width: CGFloat = 300
    static let height: CGFloat = 340
}

/// A drawn phone, sized by width, used in onboarding and connection pages.
struct MiniPhone<Screen: View>: View {
    let width: CGFloat
    var volumePressed = false
    @ViewBuilder let screen: Screen

    var body: some View {
        let radius = width * 0.16
        let inset = max(3, width * 0.04)
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(.black)
            .overlay {
                screen
                    .clipShape(RoundedRectangle(cornerRadius: radius - inset, style: .continuous))
                    .padding(inset)
            }
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(.gray.opacity(0.6), lineWidth: width > 60 ? 1.5 : 1)
            }
            .overlay(alignment: .topTrailing) {
                Capsule()
                    .fill(volumePressed ? Color.accentColor : Color.gray)
                    .frame(width: 4, height: width * 0.3)
                    .offset(x: volumePressed ? 1 : 3, y: width * 0.45)
            }
            .frame(width: width, height: width * 2.05)
    }
}

/// A home screen of app icons that scales with its container.
struct HomeScreen: View {
    var body: some View {
        GeometryReader { proxy in
            let cell = proxy.size.width / 4
            VStack(spacing: cell * 0.35) {
                ForEach(0..<3, id: \.self) { _ in
                    HStack(spacing: 0) {
                        ForEach(0..<4, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: cell * 0.18)
                                .fill(.white.opacity(0.75))
                                .frame(width: cell * 0.6, height: cell * 0.6)
                                .frame(width: cell)
                        }
                    }
                }
            }
            .padding(.top, cell * 0.6)
        }
        .background(LinearGradient(colors: [.cyan, .blue, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing))
    }
}

/// A drawn laptop whose screen shows the given content.
struct Laptop<Screen: View>: View {
    let width: CGFloat
    @ViewBuilder let screen: Screen

    var body: some View {
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: width * 0.04, style: .continuous)
                .fill(Color(white: 0.1))
                .overlay {
                    screen
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: width * 0.015))
                        .padding(width * 0.035)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: width * 0.04, style: .continuous)
                        .strokeBorder(Color(white: 0.55), lineWidth: max(2, width * 0.022))
                }
                .frame(width: width * 0.82, height: width * 0.54)
            UnevenRoundedRectangle(bottomLeadingRadius: width * 0.03, bottomTrailingRadius: width * 0.03)
                .fill(Color(white: 0.55))
                .frame(width: width, height: max(4, width * 0.035))
        }
    }
}

private struct Cable: Shape {
    var start: CGPoint
    let end: CGPoint

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(start.x, start.y) }
        set { start = CGPoint(x: newValue.first, y: newValue.second) }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: start)
        path.addCurve(to: end,
                      control1: CGPoint(x: start.x, y: start.y + 40),
                      control2: CGPoint(x: end.x + 40, y: end.y))
        return path
    }
}
