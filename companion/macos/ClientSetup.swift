import AppKit

enum ClientTarget: String, CaseIterable {
    case codex, desktop = "claude-desktop", project = "claude-code"

    var title: String {
        switch self {
        case .codex: return "Codex"
        case .desktop: return "Claude Desktop"
        case .project: return "Claude Code Project"
        }
    }
}

struct ClientSetup {
    struct Review: Decodable {
        enum State: String, Decodable { case missing, configured, different }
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
    func reviewClient(_ client: ClientTarget) {
        guard !reviewingClient else { return }
        var project: URL?
        if client == .project {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.allowsMultipleSelection = false
            panel.message = "Choose the Claude Code project whose .mcp.json you want to review."
            guard panel.runModal() == .OK, let directory = panel.url else { return }
            project = directory
        }
        let setup = ClientSetup(root: root, home: home, client: client, project: project,
                                codexHome: ProcessInfo.processInfo.environment["CODEX_HOME"])
        reviewingClient = true
        Task {
            defer { reviewingClient = false }
            do {
                let review = try await setup.run(.inspect)
                let scope = project == nil ? "Current user" : "Selected project"
                let warning = project == nil ? "" : "\n\nThis file may be shared through source control. Check it before committing."
                let details = "\(scope) · \(client.title)\n\(review.file)\n\nServer key  mysterium\nTransport  stdio\nCommand  \(relay.path)\nArguments  none" + warning
                let action: ClientSetup.Action
                switch review.state {
                case .missing:
                    guard alert("Add Mysterium to \(client.title)?", details, confirm: "Add") else { return }
                    action = .configure
                case .configured:
                    guard alert("Mysterium is already configured", details + "\n\nRemove just this registration?",
                                confirm: "Remove") else { return }
                    action = .remove
                case .different:
                    guard alert("A different Mysterium entry exists", details + "\n\nKeep it unless you intend to replace its settings.",
                                confirm: "Review Replacement…") else { return }
                    guard alert("Replace the existing entry?", details + "\n\nThis replaces all options under this key.",
                                confirm: "Replace") else { return }
                    action = .replace
                }
                let result = try await setup.run(action, review: review)
                let backup = result.backup.map { "\n\nA private backup was saved at \($0). It may contain credentials." } ?? ""
                _ = alert(action == .remove ? "Mysterium removed" : "Mysterium configured",
                          "Restart \(client.title) to use the updated settings." + backup)
            } catch {
                _ = alert("Couldn’t confirm the client settings",
                          "Check the file, permissions and private client backups before reviewing again. You can also copy the configuration manually.")
            }
        }
    }
}
