import SwiftUI

struct Dashboard: View {
    @ObservedObject var companion: Companion
    let welcome: Bool
    @State private var copied = ""

    private var sessionHint: String {
        switch companion.session {
        case .signing:
            return "If the page stays blank, press ⌘R in the browser. After signing in, leave it open and choose Finish Sign-In here within five minutes."
        case .verified:
            return "You’re signed in to D&D Beyond on this Mac."
        case .saved:
            return "Your session is saved on this Mac. Choose Verify Session in Settings to check it."
        case .unavailable:
            return "Your saved session is still here. Check your connection and try again."
        case .expired:
            return "Sign in again, then reconnect your AI client and retry your request."
        case .signOutFailed:
            return "Mysterium couldn’t remove the saved session. Try signing out again."
        case .missing, .failed:
            return "Complete the login in your browser. Keep it open, then return here and choose Finish Sign-In."
        default:
            return companion.running ? companion.session.rawValue : companion.state
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 84, height: 84).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(welcome ? "Welcome to Mysterium" : "Mysterium")
                        .font(.custom("Baskerville-SemiBold", size: 29))
                        .foregroundStyle(Color(red: 1, green: 0.94, blue: 0.76))
                    Text("Connect your AI client to your D&D Beyond library.")
                        .foregroundStyle(.white)
                    if let version = Bundle.main.object(forInfoDictionaryKey: "MysteriumVersion") as? String {
                        Text(verbatim: version).font(.caption.monospacedDigit()).foregroundStyle(.white)
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
            .background(LinearGradient(colors: [Color(red: 0.10, green: 0.07, blue: 0.21),
                                                Color(red: 0.29, green: 0.16, blue: 0.50)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing))

            VStack(alignment: .leading, spacing: 18) {
                if companion.needsKeychain {
                    Label("Protect your saved sign-in", systemImage: "key.fill")
                        .font(.title3.bold())
                    Text("Mysterium uses macOS Keychain to protect your D&D Beyond session on this Mac. When you continue, macOS may ask for your Mac password.")
                    Text("You’ll sign in to D&D Beyond separately in a temporary browser window.")
                        .foregroundStyle(.secondary)
                    HStack {
                        if companion.state.hasPrefix("Keychain unavailable") {
                            Text(companion.state).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Quit", action: companion.quit)
                        Button("Continue", action: companion.continueSetup).buttonStyle(.borderedProminent)
                    }
                } else {
                    section("1", companion.session.offersSignIn || companion.signing ? "Sign in to D&D Beyond" : "D&D Beyond account") {
                        Text(sessionHint).foregroundStyle(.secondary)
                        if companion.running {
                            HStack(spacing: 12) {
                                if companion.session == .unavailable {
                                    Button("Retry", action: companion.verify).buttonStyle(.borderedProminent)
                                } else if companion.session.offersSignOut {
                                    Button("Sign Out…", action: companion.signOut)
                                } else if companion.session.offersSignIn || companion.signing {
                                    Button(companion.signing ? "Finish Sign-In" : "Sign In…", action: companion.login)
                                        .buttonStyle(.borderedProminent)
                                }
                                if !companion.busy && companion.session != .unchecked {
                                    if companion.session == .verified {
                                        Label(companion.session.rawValue, systemImage: "checkmark.circle.fill")
                                            .foregroundStyle(.green).font(.callout)
                                    } else {
                                        Text(companion.session.rawValue).font(.callout)
                                    }
                                }
                            }
                        }
                    }
                    Divider()
                    section("2", "Connect your AI client") {
                        Text("Review local stdio settings or copy a configuration to merge manually.")
                            .foregroundStyle(.secondary)
                        HStack {
                            copyButton("Codex / ChatGPT", companion.codex)
                            copyButton("Claude Desktop", companion.claude)
                            Menu("Set Up…") {
                                ForEach(ClientTarget.allCases, id: \.self) { client in
                                    Button(client.title + "…") { companion.reviewClient(client) }
                                }
                            }
                            .fixedSize()
                            .disabled(companion.reviewingClient)
                        }
                        Toggle("Streamable HTTP on this Mac", isOn: Binding(
                            get: { companion.http }, set: { _ in companion.toggleHTTP() }))
                            .disabled(companion.busy).help("Changing this setting restarts the server.")
                        if companion.http {
                            HStack {
                                Text("127.0.0.1:\(companion.port)/mcp").font(.system(.callout, design: .monospaced))
                                Button("Copy URL", action: companion.copyURL)
                                Button("Copy Token", action: companion.copyToken)
                            }
                        }
                    }
                    Divider()
                    HStack {
                        Circle().fill(companion.running ? Color.green : Color.orange).frame(width: 8, height: 8)
                        Text(companion.state).fontWeight(.medium)
                        if companion.running {
                            Text("·  \(companion.clients) \(companion.clients == 1 ? "client" : "clients")  ·  Browser \(companion.active ? "active" : "idle")")
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        settings
                    }
                    .help(companion.appPath)
                    HStack {
                        Label("Closing this window keeps Mysterium in the menu bar.", systemImage: "menubar.rectangle")
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("Done") { companion.window?.close() }.keyboardShortcut("w")
                    }
                }
            }
            .padding(24)
        }
        .frame(width: 536)
        .background(Color(nsColor: .windowBackgroundColor))
        .fixedSize(horizontal: false, vertical: true)
    }

    private func section<Content: View>(_ number: String, _ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(number).font(.headline).frame(width: 23, height: 23)
                .background(Color.purple.opacity(0.16), in: Circle()).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 9) {
                Text(title).font(.title3.bold())
                content()
            }
        }
    }

    private func copyButton(_ name: String, _ action: @escaping () -> Void) -> some View {
        Button {
            action()
            copied = name
        } label: {
            Label(copied == name ? "Copied \(name)" : name, systemImage: copied == name ? "checkmark" : "doc.on.doc")
        }
        .help("Copy \(name) configuration")
        .task(id: copied) {
            guard copied == name else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { copied = "" }
        }
    }

    private var settings: some View {
        Menu {
            if companion.running && companion.hasSavedSession {
                Button("Verify Session", action: companion.verify).disabled(companion.busy)
                Button("Sign Out…", action: companion.signOut).disabled(companion.busy)
            }
            if companion.http {
                Button("Change Port…", action: companion.changePort).disabled(companion.busy)
                Button("Rotate Bearer Token…", action: companion.rotate).disabled(companion.busy)
            }
            Divider()
            Picker("Browser Idle Timeout", selection: Binding(
                get: { companion.idleMinutes }, set: companion.setIdleMinutes)) {
                ForEach(Companion.idleChoices, id: \.self) { minutes in
                    Text(Companion.idleLabel(minutes)).tag(minutes)
                }
            }
            .pickerStyle(.menu)
            Toggle("Show in Dock", isOn: Binding(get: { companion.showInDock }, set: { _ in companion.toggleDock() }))
            if companion.hasWorker {
                Button("Stop Server", action: companion.stop)
            } else {
                Button("Start Server", action: companion.start)
            }
            Button("Quit Mysterium", action: companion.quit).keyboardShortcut("q")
        } label: {
            Label("Settings", systemImage: "gearshape")
        }
        .fixedSize()
    }
}
