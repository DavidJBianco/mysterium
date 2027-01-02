import ArtificiumUI
import SwiftUI

struct Preferences: View {
    @ObservedObject var companion: Companion

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                CompanionAppearanceRow(selection: Binding(get: { companion.appearance }, set: companion.setAppearance),
                                       system: .system, light: .light, dark: .dark)
                Divider()
                HStack {
                    CompanionSettingLabel("Show in Dock", "Keep Mysterium in the Dock as well as the menu bar.")
                    Spacer()
                    Toggle("Show in Dock", isOn: Binding(get: { companion.showInDock }, set: { _ in companion.toggleDock() }))
                        .toggleStyle(.switch).labelsHidden()
                }
            }.padding(12)
        }
        DisclosureGroup("Advanced") {
            GroupBox {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        CompanionSettingLabel("Allow local HTTP connections", "Use Streamable HTTP on this Mac for clients that cannot use stdio.")
                        Spacer()
                        Toggle("Allow local HTTP connections", isOn: Binding(get: { companion.http }, set: { _ in companion.toggleHTTP() }))
                            .toggleStyle(.switch).labelsHidden().disabled(!companion.canChangeServer)
                    }
                    Text("Changing HTTP settings restarts the server. Reconnect your clients afterward.").font(.callout)
                    if companion.http {
                        Text(verbatim: companion.httpURL).font(.body.monospaced()).textSelection(.enabled)
                        HStack {
                            Button("Copy URL", action: companion.copyURL)
                            Button("Copy Token", action: companion.copyToken)
                        }
                        if let feedback = companion.copyFeedback { Text(feedback).font(.callout) }
                        HStack {
                            Button("Change Port…", action: companion.changePort)
                            Button("Rotate Bearer Token…", action: companion.rotate)
                        }.disabled(!companion.canChangeServer)
                    }
                    if let hint = companion.failureHint { Text(hint) }
                    if companion.busy { Text("Finish the D&D Beyond account step before changing server settings.") }
                    Divider()
                    HStack {
                        CompanionSettingLabel("Browser Idle Timeout", "Each client’s idle browser closes independently. Its next request opens a fresh page.")
                        Spacer()
                        Picker("Browser Idle Timeout", selection: Binding(get: { companion.idleMinutes }, set: companion.setIdleMinutes)) {
                            ForEach(Companion.idleChoices, id: \.self) { minutes in
                                Text(Companion.idleLabel(minutes)).tag(minutes)
                            }
                        }.labelsHidden().fixedSize()
                    }
                }.padding(12)
            }.padding(.top, 8)
        }
    }
}

struct CompanionHelp: View {
    @ObservedObject var companion: Companion
    var body: some View {
        Text("Sign in to D&D Beyond").font(.headline)
        Text("In Overview, start the server and choose Sign In to D&D Beyond. Use the temporary browser to sign in, then return here and choose Finish Sign-In within five minutes.")
        Button("Open Overview", action: companion.showOverview)
        Divider()
        DisclosureGroup("Connect an AI client") {
            VStack(alignment: .leading, spacing: 12) {
                Text("Select Codex, Claude Desktop or a Claude Code project. Choose Configure Automatically… to preview the file and command. Confirm Configure, then quit and reopen your client and try the test question.")
                Text("For an existing entry, choose Review Changes… to inspect a replacement or Review Removal… to remove a matching entry. You can cancel before saving.")
                Text("Only connect apps you trust. They can read your D&D Beyond content. Use Manual setup to merge settings yourself.")
                Button("Open AI Clients", action: companion.showClients)
            }.padding(.top, 8)
        }
        DisclosureGroup("Troubleshooting") {
            VStack(alignment: .leading, spacing: 12) {
                Text("If the sign-in page is blank, press ⌘R in the browser. If Chrome fails, try Use Bundled Browser when starting sign-in again.")
                Text("If requests fail, check the server and choose Verify Session in Overview. Sign in again if your session expired. Restart your AI client after reconnecting.")
                Text("For a port conflict, open Settings → Advanced and choose Change Port or turn off local HTTP. Update clients that use the old URL.")
            }.padding(.top, 8)
        }
        DisclosureGroup("Technical details") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Running copy").font(.headline)
                Text(verbatim: companion.appPath).font(.callout.monospaced()).textSelection(.enabled)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
        }
        Divider()
        Button("About Mysterium", action: companion.showAbout)
    }
}

struct About: View {
    let root: URL
    @State private var license = false
    var body: some View {
        CompanionAboutPanel(version: Companion.version(root), build: Companion.info(root, "CFBundleVersion") ?? "unknown",
                            copyright: "© 2026 DavidJBianco and Mysterium contributors\nPortions © 2026 ddb-mcp contributors",
                            showLicense: { license = true }) {
            BrandHeader(root: root, subtitle: "Connect your AI client to D&D Beyond.")
        } details: {
            Text("Use your D&D Beyond library, characters and campaigns with a trusted AI client on this Mac.")
            Text("Mysterium is an independent project unaffiliated with D&D Beyond, Wizards of the Coast and Hasbro.").font(.callout)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(isPresented: $license) {
            CompanionLicenseSheet(
                title: "Mysterium License",
                text: try? String(contentsOf: root.appendingPathComponent("Resources/LICENSE"), encoding: .utf8),
                unavailable: "Couldn’t read the bundled license. Reinstall Mysterium."
            ) { license = false }
        }
    }
}
