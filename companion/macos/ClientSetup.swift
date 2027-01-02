import AppKit
import ArtificiumUI
import SwiftUI

// The review can include two long Unicode paths. Keep the approval buttons
// on screen even on a small display and allow selection of the complete text.
@MainActor
func reviewAccessory<Content: View>(_ content: Content) -> NSView {
    let preview = NSHostingView(rootView: content.frame(width: 380, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true))
    preview.setFrameSize(preview.fittingSize)
    let maxHeight = min(330, (NSScreen.main?.visibleFrame.height ?? 700) * 0.45)
    guard preview.frame.height > maxHeight else { return preview }
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: maxHeight))
    scroll.hasVerticalScroller = true
    scroll.drawsBackground = false
    scroll.documentView = preview
    scroll.contentView.scroll(to: .zero)
    return scroll
}

enum ClientTarget: String, CaseIterable {
    case codex, desktop = "claude-desktop", project = "claude-code"

    var title: String {
        switch self {
        case .codex: return "Codex"
        case .desktop: return "Claude Desktop"
        case .project: return "Claude Code"
        }
    }
}

struct ClientSetup {
    struct Review: Decodable {
        enum State: String, Decodable {
            case missing, configured, different

            var actionTitle: String {
                switch self {
                case .missing: "Configure Automatically…"
                case .different: "Review Changes…"
                case .configured: "Review Removal…"
                }
            }
        }
        let file: String
        let revision: String
        let state: State
        let backup: String?
    }

    enum Action: String { case inspect, configure, replace, remove }

    let root: URL
    let home: URL
    let client: ClientTarget
    let project: URL?
    let codexHome: String?

    // Only the one-shot helper handles settings. Keep the request off argv,
    // and do not pass the menu's environment or the companion credential.
    func run(_ action: Action, review: Review? = nil) async throws -> Review {
        try await Task.detached {
            var request = ["client": client.rawValue, "action": action.rawValue]
            request["command"] = root.appendingPathComponent("MacOS/mysterium").path
            request["project"] = project?.path
            request["revision"] = review?.revision
            let bytes = try JSONEncoder().encode(request)
            let process = Process()
            let input = Pipe(), output = Pipe()
            process.executableURL = root.appendingPathComponent("MacOS/node")
            process.currentDirectoryURL = root.appendingPathComponent("Resources")
            process.arguments = ["dist/desktop/client-setup.js"]
            var environment = ["HOME": home.path, "PATH": "/usr/bin:/bin"]
            if client == .codex { environment["CODEX_HOME"] = codexHome }
            process.environment = environment
            process.standardInput = input
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try process.run()
            DispatchQueue.global().asyncAfter(deadline: .now() + 15) {
                if process.isRunning { process.terminate() }
            }
            let writer = input.fileHandleForWriting
            do {
                defer { try? writer.close() }
                try writer.write(contentsOf: bytes)
            }
            let data = try output.fileHandleForReading.readToEnd()
            process.waitUntilExit()
            guard process.terminationStatus == 0, let data else { throw CocoaError(.fileReadUnknown) }
            return try JSONDecoder().decode(Review.self, from: data)
        }.value
    }
}

extension Companion {
    var codexHome: String? {
        #if MENU_CHECK
        nil
        #else
        ProcessInfo.processInfo.environment["CODEX_HOME"]
        #endif
    }

    func chooseProject() {
        guard !needsKeychain, !reviewingClient, !inspecting else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose the Claude Code project whose .mcp.json you want to review."
        guard panel.runModal() == .OK, let directory = panel.url else { return }
        clientProject = directory
        refreshClient()
    }

    func selectClient(_ target: ClientTarget) {
        guard !needsKeychain, !reviewingClient, target != selectedClient else { return }
        selectedClient = target
        refreshClient()
    }

    func snippet(for client: ClientTarget) -> String? {
        do {
            let relay = try registration()
            switch client {
            case .codex: return try relay.toml(named: "mysterium")
            case .desktop: return String(decoding: try relay.clientJSON(named: "mysterium"), as: UTF8.self)
            case .project: return String(decoding: try relay.claudeCodeProjectJSON(named: "mysterium"), as: UTF8.self)
            }
        } catch { return nil }
    }

    private func setup(for client: ClientTarget) -> ClientSetup? {
        guard !needsKeychain, client != .project || clientProject != nil, snippet(for: client) != nil else { return nil }
        return ClientSetup(root: root, home: home, client: client, project: client == .project ? clientProject : nil,
                           codexHome: codexHome)
    }

    // A delayed response must never describe another client, project or window.
    func refreshClient() {
        let request = UUID()
        inspectionID = request
        inspection = nil
        inspecting = false
        guard destination == .clients, !reviewingClient, let setup = setup(for: selectedClient) else { return }
        inspecting = true
        Task {
            let result = try? await setup.run(.inspect)
            guard request == inspectionID else { return }
            inspection = result
            inspecting = false
        }
    }

    func reviewClient(_ client: ClientTarget, displayed: ClientSetup.Review) {
        guard destination == .clients, selectedClient == client, !reviewingClient, !inspecting,
              let setup = setup(for: client) else { return }
        let project = setup.project
        let request = inspectionID
        reviewingClient = true
        Task {
            defer {
                reviewingClient = false
                if request != inspectionID { refreshClient() }
            }
            do {
                let review = try await setup.run(.inspect)
                guard request == inspectionID else { return }
                inspection = review
                // The action title promises a specific operation. Never turn an
                // earlier Configure press into a removal or replacement preview.
                guard review.state == displayed.state, review.file == displayed.file,
                      review.revision == displayed.revision else {
                    _ = alert("Client settings changed",
                              "No changes were made. Check the updated status in AI Clients before continuing.")
                    return
                }
                let scope = project == nil ? "Current user" : "Selected project"
                let risk = project == nil ? nil : "Project settings may be shared through source control. Check local paths before committing."
                @MainActor func approve(_ title: String, _ change: String, _ button: String) -> Bool {
                    let summary = ClientReviewSummary(client: client.title, scope: scope, transport: "stdio",
                                                      destination: review.file, change: change, risk: risk)
                    let preview = reviewAccessory(VStack(alignment: .leading, spacing: 12) {
                        summary
                        Divider()
                        Text("Server key  mysterium")
                        Text("Command").font(.headline)
                        Text(verbatim: relay.path).font(.callout.monospaced()).textSelection(.enabled)
                        Text("Arguments  none")
                    })
                    return alert(title, "Review this local registration before continuing.", confirm: button, preview: preview)
                }
                let action: ClientSetup.Action
                switch review.state {
                case .missing:
                    guard approve("Add Mysterium to \(client.title)?", "Add a new registration.", "Configure") else { return }
                    action = .configure
                case .configured:
                    guard approve("Mysterium is already configured", "Remove only this registration.", "Remove") else { return }
                    action = .remove
                case .different:
                    guard approve("A different Mysterium entry exists", "Keep it unless you intend to replace its settings.",
                                  "Review Replacement…") else { return }
                    guard approve("Replace the existing entry?", "Replace all options under this key.", "Replace") else { return }
                    action = .replace
                }
                let result = try await setup.run(action, review: review)
                if request == inspectionID { inspection = result }
                let backup = result.backup.map { "\n\nA private backup was saved at \($0). It may contain credentials." } ?? ""
                _ = alert(action == .remove ? "Mysterium removed" : "Mysterium configured",
                          "Restart \(client.title) to use the updated settings." + backup)
            } catch {
                if request == inspectionID { inspection = nil }
                _ = alert("Couldn’t confirm the client settings",
                          "Check the file, permissions and private client backups before reviewing again. You can also copy the configuration manually.")
            }
        }
    }
}

struct ClientPanel: View {
    @ObservedObject var companion: Companion
    private var client: ClientTarget { companion.selectedClient }
    private var busy: Bool { companion.inspecting || companion.reviewingClient }
    static let question = "Use Mysterium to list the D&D Beyond sourcebooks I can access."

    private var file: String {
        if let review = companion.inspection { return review.file }
        switch client {
        case .project: return companion.clientProject?.appendingPathComponent(".mcp.json").path ?? "Choose a project folder"
        case .desktop: return "~/Library/Application Support/Claude/claude_desktop_config.json"
        case .codex:
            if let base = companion.codexHome, !base.isEmpty { return (base as NSString).appendingPathComponent("config.toml") }
            return "~/.codex/config.toml"
        }
    }

    private var instructions: String {
        switch client {
        case .project: "Use the selected project’s .mcp.json. Preserve other servers and keep local paths out of source control."
        case .desktop: "In Claude, choose Settings → Developer → Edit Config. Add “mysterium” under “mcpServers” and keep your other entries. Save and restart Claude."
        case .codex: "Add the settings at the end of the file or replace only the existing Mysterium entry. Save and restart your client."
        }
    }

    @ViewBuilder private var configuration: some View {
        HStack(spacing: 12) {
            if busy {
                ProgressView().controlSize(.small).accessibilityLabel("Checking settings")
            } else if let inspection = companion.inspection {
                switch inspection.state {
                case .configured: Label("Configured", systemImage: "checkmark.circle.fill")
                case .different: Label("Needs updating", systemImage: "exclamationmark.triangle.fill")
                case .missing: Text("Not configured")
                }
            }
            Spacer()
            Button(action: companion.refreshClient) {
                Image(systemName: "arrow.clockwise")
            }.help("Check settings again").accessibilityLabel("Check settings again")
            if let review = companion.inspection {
                Button(review.state.actionTitle) { companion.reviewClient(client, displayed: review) }
                    .buttonStyle(.borderedProminent).fixedSize()
                    .help("Review the proposed change before confirming.")
            }
        }.disabled(busy)
        if !busy && companion.inspection == nil {
            Label("Check the settings file and its permissions, then refresh to try again.", systemImage: "exclamationmark.triangle")
        }
    }

    var body: some View {
        let snippet = companion.snippet(for: client)
        CompanionClientPanel(selection: Binding(get: { client }, set: companion.selectClient),
            clients: ClientTarget.allCases, label: { $0.title }, busy: busy,
            hint: client == .codex ? "ChatGPT desktop shares the local Codex configuration by default." : nil,
            warning: "Only connect apps you trust. They can read your D&D Beyond content.",
            scope: (client == .project ? "Selected project" : "Current user") + " · mysterium · stdio",
            question: Self.question, file: file, instructions: instructions, snippet: snippet,
            copy: companion.copyConfiguration) {
            if !companion.running {
                Label("Choose Start Server before reopening your AI app. Keep Mysterium running while you use it.", systemImage: "exclamationmark.triangle")
            }
            if snippet == nil {
                Label("Choose a different installation path. This client can’t safely use the current command.", systemImage: "exclamationmark.triangle")
            } else {
                if client == .project {
                    Button("Choose Project…", action: companion.chooseProject).disabled(busy)
                    Label("Project settings may be shared through source control. Review local paths before sharing.", systemImage: "exclamationmark.triangle")
                }
                if client != .project || companion.clientProject != nil { configuration }
            }
        }
    }
}
