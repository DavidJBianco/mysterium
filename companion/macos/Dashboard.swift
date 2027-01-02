import ArtificiumUI
import SwiftUI

enum Destination: String, CaseIterable {
    case overview = "Overview"
    case settings = "Settings"
    case clients = "AI Clients"
    case help = "Help"

    var icon: String {
        switch self {
        case .overview: "rectangle.grid.2x2"
        case .clients: "bubble.left.and.bubble.right"
        case .settings: "gearshape"
        case .help: "questionmark.circle"
        }
    }
}

enum Appearance: String, CaseIterable {
    case system = "System", light = "Light", dark = "Dark"

    var native: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

struct BrandHeader: View {
    let root: URL
    var subtitle: String?
    var body: some View {
        HStack(spacing: 12) {
            CompanionHeader(title: "Mysterium", subtitle: subtitle,
                            icon: Image(nsImage: NSImage(contentsOf: root.appendingPathComponent("Resources/Mysterium.svg"))
                                        ?? NSApp.applicationIconImage),
                            style: .prominent)
            Spacer(minLength: 0)
            Image(systemName: "sparkle").foregroundStyle(Color.yellow).accessibilityHidden(true)
        }
        .foregroundStyle(Color(red: 1, green: 0.94, blue: 0.76), Color.white)
        .padding(.horizontal, 24).padding(.vertical, 16)
        .background(LinearGradient(colors: [Color(red: 0.10, green: 0.07, blue: 0.21),
                                            Color(red: 0.31, green: 0.16, blue: 0.55)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
    }
}

struct Dashboard: View {
    @ObservedObject var companion: Companion
    let welcome: Bool
    @Environment(\.colorScheme) private var scheme

    private let accent = Color(red: 0.36, green: 0.19, blue: 0.64)
    private var ink: Color { scheme == .dark ? Color(red: 0.80, green: 0.70, blue: 1) : accent }
    private var page: Destination { companion.destination }
    private var banner: some View {
        BrandHeader(root: companion.root, subtitle: "Connect your AI client to D&D Beyond.")
    }
    private var closingHint: some View {
        Label("Closing the window keeps Mysterium in the menu bar.", systemImage: "menubar.rectangle")
            .font(.callout).fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        GeometryReader { geometry in
            if companion.needsKeychain {
                VStack(spacing: 0) {
                    banner
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) { keychain }.padding(20)
                    }
                }
            } else {
                let compact = geometry.size.width < 680
                HStack(spacing: 0) {
                    if !compact {
                        sidebar
                        Divider()
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        if page == .overview { banner }
                        pageHeader(compact: compact)
                            .padding(.horizontal, compact ? 16 : 24).padding(.vertical, 16)
                        if page != .overview { Divider() }
                        ScrollView {
                            VStack(alignment: .leading, spacing: 16) {
                                switch page {
                                case .overview: status
                                case .clients: ClientPanel(companion: companion)
                                case .settings: Preferences(companion: companion)
                                case .help: CompanionHelp(companion: companion)
                                }
                                if compact && page == .overview { closingHint }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, compact ? 16 : 24)
                            .padding(.top, page == .overview ? 0 : 16).padding(.bottom, 24)
                        }.id(page)
                    }
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(accent)
        .frame(minWidth: 390, minHeight: companion.needsKeychain ? 300 : 360)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(spacing: 4) {
                ForEach(Destination.allCases, id: \.self) { item in
                    Button { companion.navigate(item) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: item.icon).foregroundStyle(item == page ? Color.white : ink)
                                .frame(width: 20).accessibilityHidden(true)
                            Text(item.rawValue).fontWeight(item == page ? .semibold : .regular)
                            Spacer(minLength: 0)
                        }
                        .padding(10)
                        .foregroundStyle(item == page ? Color.white : Color.primary)
                        .background(item == page ? accent : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(item == page ? .isSelected : [])
                }
            }.padding(.horizontal, 12)
            Spacer(minLength: 0)
            if page == .overview {
                closingHint.padding(.horizontal, 16)
            } else {
                CompanionHeader(title: "Mysterium", icon: Image(nsImage:
                    NSImage(contentsOf: companion.root.appendingPathComponent("Resources/Mysterium.svg"))
                        ?? NSApp.applicationIconImage), style: .compact)
                    .padding(16)
            }
        }.padding(.vertical, 16).frame(width: 204).background(.primary.opacity(0.035))
    }

    private func pageHeader(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if compact {
                    Menu {
                        ForEach(Destination.allCases, id: \.self) { item in
                            Button { companion.navigate(item) } label: { Label(item.rawValue, systemImage: item.icon) }
                        }
                        Divider()
                        Button("About Mysterium", action: companion.showAbout)
                    } label: {
                        Image(systemName: "sidebar.left")
                    }.fixedSize().accessibilityLabel("Navigate").help("Choose a page")
                }
                Text(page.rawValue).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                if companion.busy || companion.changingServer { ProgressView().controlSize(.small) }
                if companion.hasWorker {
                    Button("Stop Server", action: companion.requestStop).disabled(!companion.canChangeServer)
                } else {
                    Button("Start Server", action: companion.start)
                }
            }
            if page != .overview {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) { indicators }
                    VStack(alignment: .leading, spacing: 4) { indicators }
                }
            }
        }
    }

    @ViewBuilder private var indicators: some View {
        let ready = scheme == .dark ? Color.mint : Color(red: 0, green: 0.41, blue: 0.20)
        Label(companion.running ? "Server running" : "Server · " + companion.state,
              systemImage: companion.running ? "checkmark.circle.fill" : "circle")
            .foregroundStyle(companion.running ? ready : Color.primary)
        Label(companion.session.rawValue, systemImage: companion.session == .verified ? "checkmark.circle.fill" :
                companion.busy ? "clock" : companion.session.offersSignIn || companion.session == .unchecked ? "circle" : "exclamationmark.triangle")
            .foregroundStyle(companion.session == .verified ? ready : Color.primary)
    }

    @ViewBuilder private var keychain: some View {
        Label("Protect your saved sign-in", systemImage: "key.fill")
            .font(.title2.bold()).accessibilityAddTraits(.isHeader)
        Text("Mysterium uses macOS Keychain to protect your D&D Beyond session on this Mac. When you continue, macOS may ask for your Mac password.")
        Text("You’ll sign in to D&D Beyond separately in a temporary browser window.")
        if companion.state.hasPrefix("Keychain unavailable") {
            Label("Unlock your keychain and try again. Your saved sign-in is unchanged.", systemImage: "exclamationmark.triangle")
        }
        HStack {
            Button("Quit", action: companion.quit).keyboardShortcut("q")
            Spacer()
            Button("Continue", action: companion.continueSetup)
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
        }
    }

    private var sessionTone: StatusTone {
        if companion.busy { return .working }
        switch companion.session {
        case .verified: return .ready
        case .failed, .signOutFailed: return .error
        case .expired, .unavailable: return .warning
        default: return .neutral
        }
    }

    @ViewBuilder private var status: some View {
        VStack(alignment: .leading, spacing: 12) {
            CompanionStatusRow(title: "Server", value: companion.state,
                               tone: companion.running ? .ready : companion.hasWorker ? .working :
                                companion.failureHint == nil ? .neutral : .error)
            Divider()
            CompanionStatusRow(title: "D&D Beyond", value: companion.session.rawValue, tone: sessionTone)
            Divider()
            CompanionStatusRow(title: "AI Clients", value: companion.connectionLabel, tone: .neutral,
                               detail: "Current connections only. Configured clients can be idle.")
        }.quietGroup()
        if !companion.hasWorker {
            Text(companion.failureHint ?? "Start the server to use Mysterium with your AI clients.")
        } else if companion.running {
            sessionActions
            if companion.hasSavedSession && !companion.busy {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { accountActions }
                    VStack(alignment: .leading, spacing: 12) { accountActions }
                }
            }
        }
    }

    @ViewBuilder private var accountActions: some View {
        if companion.session != .unavailable { Button("Verify Session", action: companion.verify) }
        if companion.session != .signOutFailed { Button("Sign Out…", action: companion.signOut) }
    }

    @ViewBuilder private var sessionActions: some View {
        switch companion.session {
        case .signing:
            Text("Finish in the browser").font(.title3.bold())
            Text("Keep the browser open after signing in. Choose Finish Sign-In here within five minutes. If the page stays blank, press ⌘R in the browser.")
            Button("Finish Sign-In", action: companion.login).buttonStyle(.borderedProminent)
        case .missing, .failed, .expired:
            Text(companion.session == .missing ? "Get started" : "Sign in again").font(.title3.bold())
            Text(companion.session == .expired ? "Sign in again, then reconnect your AI client and retry your request." :
                    companion.session == .failed ? "Try again with a new temporary browser window. Reconnect your AI client after signing in." :
                    "Sign in using a temporary browser window. Leave it open and return here to finish.")
            Button("Sign In to D&D Beyond…", action: companion.login).buttonStyle(.borderedProminent)
        case .unavailable:
            Text("Your saved session is still here. Check your connection and try again.")
            Button("Retry Verification", action: companion.verify).buttonStyle(.borderedProminent)
        case .signOutFailed:
            Text("Check folder permissions, then try signing out again. Reconnect any interrupted clients.")
            Button("Retry Sign Out…", action: companion.signOut)
        case .verified:
            Text(welcome ? "Connect an AI client" : "Use your D&D Beyond content").font(.title3.bold())
            Text(welcome ? "Open AI Clients to review settings, then restart your client to use Mysterium." :
                "Ask your AI client which sourcebooks you can access. Keep Mysterium running while you use it.")
        default: EmptyView()
        }
    }
}

extension View {
    func quietGroup() -> some View {
        modifier(QuietGroup())
    }
}


private struct QuietGroup: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(scheme == .dark ? 0.07 : 0.045), in: RoundedRectangle(cornerRadius: 12))
    }
}
