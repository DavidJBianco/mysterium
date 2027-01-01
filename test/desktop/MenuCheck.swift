import AppKit
import ArtificiumDesktop

// Link this test substitute instead of the production Keychain adapter.
enum Keychain {
    static var requests: [Bool] = []
    static var token = UInt8(8)
    static func secret(_ account: String, rotate: Bool = false, interactive: Bool = true) throws -> String {
        requests.append(interactive)
        if CommandLine.arguments[2] == "locked" && requests.count <= 2 {
            throw CocoaError(.fileReadNoPermission)
        }
        if account == "http-token" {
            if rotate { token += 1 }
            return Data(repeating: token, count: 32).base64EncodedString()
        }
        return Data(repeating: 7, count: 32).base64EncodedString()
    }
}

@main
struct MenuCheck {
    @MainActor static var respond: (String, String, String?) -> Bool = { title, _, _ in
        fatalError("Unexpected alert: " + title)
    }
    static func launch(_ executable: URL, _ mode: String, _ home: URL) throws -> Process {
        let child = Process()
        child.executableURL = executable
        child.arguments = [CommandLine.arguments[1], mode, home.path]
        try child.run()
        return child
    }

    @MainActor static func render(_ panel: NSWindow, _ name: String) throws {
        let view = panel.contentView!
        let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: image)
        try image.representation(using: .png, properties: [:])!.write(
            to: URL(fileURLWithPath: "bin/artwork/Mysterium-\(name).png"))
    }

    @MainActor static func checkSessionActions(_ companion: Companion, _ menu: NSMenu,
                                               _ panel: NSWindow, renderVerified: Bool) async {
        func checkMenu(signIn: Bool, signOut: Bool) {
            companion.menuWillOpen(menu)
            precondition((menu.item(withTitle: "Sign In to D&D Beyond…")?.isEnabled == true) == signIn)
            precondition((menu.item(withTitle: "Sign Out…")?.isEnabled == true) == signOut)
            let verify = companion.session == .unavailable ? "Retry Verification" : "Verify Session"
            precondition((menu.item(withTitle: verify)?.isEnabled == true) == signOut)
        }
        checkMenu(signIn: true, signOut: false)
        // Simulate the worker finding a saved session. Our empty temporary
        // home makes the actual check inconclusive without accessing a site.
        companion.receive("saved")
        precondition(companion.session == .checking && companion.running)
        checkMenu(signIn: false, signOut: false)
        for _ in 0..<50 where companion.session == .checking {
            try? await Task.sleep(for: .milliseconds(20))
        }
        precondition(companion.session == .unavailable && companion.hasSavedSession)
        checkMenu(signIn: false, signOut: true)
        companion.receive("verified")
        companion.receive("saved") // A server restart should not start a second check.
        precondition(companion.session == .verified)
        companion.receive("expired")
        precondition(companion.session == .expired && companion.session.offersSignIn)
        checkMenu(signIn: true, signOut: true)
        companion.receive("opening")
        companion.receive("signing")
        precondition(companion.signing && companion.busy)
        checkMenu(signIn: false, signOut: false)
        precondition(menu.item(withTitle: "Finish Sign-In")?.isEnabled == true)
        companion.receive("checking")
        checkMenu(signIn: false, signOut: false)
        companion.receive("verified")
        precondition(companion.session.offersSignOut && !companion.session.offersSignIn)
        checkMenu(signIn: false, signOut: true)
        companion.receive("checking")
        companion.requestSignOut { fatalError("Should not confirm during verification") }
        companion.receive("failed")
        checkMenu(signIn: true, signOut: true) // The old session can still be removed.
        companion.receive("verified")
        checkMenu(signIn: false, signOut: true)
        precondition(companion.session.offersSignOut && !companion.session.offersSignIn)
        if renderVerified {
            try? await Task.sleep(for: .milliseconds(150))
            try! render(panel, "verified")
        }
        companion.requestSignOut { false }
        precondition(companion.session == .verified)
        companion.receive("forgetFailed")
        precondition(companion.session.offersSignOut)
        checkMenu(signIn: false, signOut: true)
        // Exercise the worker's real forget acknowledgement in the disposable home.
        companion.requestSignOut { true }
        precondition(companion.session == .signingOut)
        checkMenu(signIn: false, signOut: false)
        for _ in 0..<50 where companion.session == .signingOut {
            try? await Task.sleep(for: .milliseconds(20))
        }
        precondition(companion.session == .missing && !companion.hasSavedSession)
        checkMenu(signIn: true, signOut: false)
    }

    @MainActor static func checkSetup(_ companion: Companion, contents: URL, home: URL) async throws {
        // Foundation can shorten /private/tmp back to /tmp, a symlink the editor rejects.
        guard let path = realpath(home.path, nil) else { throw CocoaError(.fileReadUnknown) }
        defer { free(path) }
        let directory = URL(fileURLWithPath: String(cString: path))
        let project = directory.appendingPathComponent("Sample Project")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let manual = try companion.registration()
        precondition(manual.command == contents.appendingPathComponent("MacOS/mysterium").path)
        for client in ClientTarget.allCases {
            let setup = ClientSetup(root: contents, home: directory, client: client,
                                    project: client == .project ? project : nil, codexHome: nil)
            let first = try await setup.run(.inspect)
            precondition(first.state == .missing && first.file.hasPrefix(directory.path + "/"))
            let added = try await setup.run(.configure, review: first)
            precondition(added.state == .configured)
            let file = URL(fileURLWithPath: added.file)
            // The copy and automatic paths must agree, including omitted versus empty args.
            let snippet: Data
            switch client {
            case .desktop: snippet = try manual.clientJSON(named: "mysterium")
            case .project: snippet = try manual.claudeCodeProjectJSON(named: "mysterium")
            case .codex: snippet = Data(try manual.toml(named: "mysterium").utf8)
            }
            try snippet.write(to: file)
            let matching = try await setup.run(.inspect)
            precondition(matching.state == .configured)
            let removed = try await setup.run(.remove, review: matching)
            precondition(removed.state == .missing && removed.backup != nil)
        }
    }

    // A worker that exits on its own must not look like an intentional menu stop.
    @MainActor static func checkUnexpectedExit(in home: URL) async {
        let owner = ServerSupervisor()
        owner.start(executable: URL(fileURLWithPath: "/bin/sh"),
                    arguments: ["-c", "echo ready; read command; exit 0"],
                    directory: home, environment: [:], ready: Data("ready\n".utf8))
        defer { owner.stop() }
        for _ in 0..<100 where owner.state == .starting {
            try? await Task.sleep(for: .milliseconds(20))
        }
        precondition(owner.state == .ready)
        precondition(owner.send(Data("finish\n".utf8), generation: owner.generation!))
        for _ in 0..<100 where owner.pid != nil {
            try? await Task.sleep(for: .milliseconds(20))
        }
        precondition(owner.state == .failed && owner.failure == .exited(0))
    }

    @MainActor static func main() throws {
        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        if CommandLine.arguments.count == 2 {
            let home = URL(fileURLWithPath: "/tmp").appendingPathComponent("myst-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            defer {
                UserDefaults.standard.removePersistentDomain(forName: home.lastPathComponent)
                try? FileManager.default.removeItem(at: home)
            }
            // A second binary on disk must not acquire its own menu or worker.
            try FileManager.default.copyItem(at: executable, to: home.appendingPathComponent("other-copy"))
            let system = URL(fileURLWithPath: "/Applications/Google Chrome.app")
            let local = home.appendingPathComponent("Applications/Google Chrome.app")
            precondition(LoginBrowser.installedChrome(home: home, trusted: { $0.path == system.path || $0.path == local.path }) == .system)
            precondition(LoginBrowser.installedChrome(home: home, trusted: { $0.path == local.path }) == .user)
            precondition(LoginBrowser.installedChrome(home: home, trusted: { _ in false }) == nil)
            for mode in ["first", "quiet", "locked"] {
                let child = try launch(executable, mode, home)
                child.waitUntilExit()
                precondition(child.terminationStatus == 0, "Failed \(mode) launch")
            }
            return
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let contents = URL(fileURLWithPath: CommandLine.arguments[1])
        let mode = CommandLine.arguments[2]
        let home = URL(fileURLWithPath: CommandLine.arguments[3])
        let settings = UserDefaults(suiteName: home.lastPathComponent)!
        let companion = Companion(root: contents, home: home, settings: settings)
        if mode == "transition" {
            precondition(companion.claimInstance())
            app.delegate = companion
            Task { @MainActor in
                if CommandLine.arguments[4] == "first" {
                    await waitFor { companion.needsKeychain }
                    companion.continueSetup()
                    companion.setIdleMinutes(15)
                }
                await waitFor { companion.running && companion.session == .missing }
                precondition(companion.idleMinutes == 15 && settings.bool(forKey: "didExplainKeychain"))
                precondition(settings.synchronize())
                print("Running")
                fflush(stdout)
                _ = await Task.detached { readLine() }.value
                companion.stop()
                await waitFor { !companion.hasWorker }
                precondition(companion.state == "Stopped")
                if CommandLine.arguments[4] == "last" {
                    settings.removePersistentDomain(forName: home.lastPathComponent)
                }
                exit(0)
            }
            app.run()
            return
        }
        if mode == "restart" {
            precondition(companion.claimInstance())
            Task { @MainActor in await checkRestarts(companion, settings) }
            app.run()
            return
        }
        if mode == "drain" {
            // Hold EOF in an isolated child without adding any hooks to the shipped app.
            precondition(companion.claimInstance())
            let owner = ServerSupervisor()
            owner.onChange = { state in
                if state == .ready, let pid = owner.pid {
                    print("Ready \(pid)")
                    fflush(stdout)
                }
                if state == .failed { exit(1) }
            }
            let script = URL(fileURLWithPath: "test/desktop/delay-eof.mjs").absoluteURL
            let message = try JSONEncoder().encode(["key": Data(repeating: 1, count: 32).base64EncodedString()])
            owner.start(executable: contents.appendingPathComponent("MacOS/node"),
                        arguments: ["--import", script.absoluteString, "dist/desktop/main.js"],
                        directory: contents.appendingPathComponent("Resources"), environment: ["HOME": home.path],
                        ready: Data("ready\n".utf8), startup: message + Data([10]))
            withExtendedLifetime(companion) { app.run() }
            return
        }
        if mode == "duplicate" {
            precondition(!companion.claimInstance() && !companion.hasWorker && companion.window == nil)
            return
        }
        precondition(companion.claimInstance())
        let menu = NSMenu()
        var stage = mode == "quiet" ? 0 : -1
        var duplicate: Process?
        app.applicationIconImage = NSImage(contentsOf: contents.appendingPathComponent("Resources/Mysterium.icns"))
        app.delegate = companion
        let deadline = Date().addingTimeInterval(15)
        Task { @MainActor in
            while stage < 4 {
                try? await Task.sleep(for: .milliseconds(100))
                guard Date() < deadline else { fatalError("Companion lifecycle timed out at stage \(stage)") }
                companion.menuWillOpen(menu)
                let titles = menu.items.map(\.title)
                if stage == -1 {
                    precondition(companion.needsKeychain && !companion.hasWorker)
                    precondition(companion.window?.isVisible == true)
                    precondition(!titles.contains("Streamable HTTP"))
                    if mode == "first" {
                        precondition(Keychain.requests.isEmpty)
                        try! render(companion.window!, "keychain")
                        companion.window?.close()
                        duplicate = try! launch(home.appendingPathComponent("other-copy"), "duplicate", home)
                        stage = -2
                        continue
                    } else {
                        precondition(Keychain.requests == [false])
                        companion.continueSetup()
                        precondition(companion.needsKeychain && !companion.hasWorker)
                    }
                    companion.continueSetup()
                    precondition(!companion.needsKeychain)
                    stage = 0
                } else if stage == -2 && companion.window?.isVisible == true && duplicate?.isRunning == false {
                    precondition(duplicate?.terminationStatus == 0 && Keychain.requests.isEmpty && !companion.hasWorker)
                    companion.continueSetup()
                    // Launch again during startup, before the main actor processes readiness.
                    precondition(companion.hasWorker && !companion.running)
                    companion.window?.orderOut(nil)
                    duplicate = try! launch(home.appendingPathComponent("other-copy"), "duplicate", home)
                    stage = -3
                } else if stage == -3 && companion.window?.isVisible == true && duplicate?.isRunning == false {
                    precondition(duplicate?.terminationStatus == 0 && Keychain.requests == [true])
                    stage = 0
                } else if stage == 0 && titles.contains("Sign-in required") {
                    precondition(titles.contains("0 clients · Browser idle"))
                    precondition(titles.contains("Sign In to D&D Beyond…"))
                    precondition(titles.contains("Streamable HTTP"))
                    precondition(menu.item(withTitle: "Show in Dock")?.state == .off)
                    let timeout = menu.item(withTitle: "Browser Idle Timeout")!.submenu!
                    let expected = mode == "first" ? 10 : 15
                    precondition(companion.idleMinutes == expected && timeout.item(withTag: expected)?.state == .on)
                    let selection = timeout.item(withTag: 15)!
                    app.sendAction(selection.action!, to: selection.target, from: selection)
                    companion.setIdleMinutes(0)
                    precondition(companion.idleMinutes == 15 && companion.running)
                    precondition(settings.integer(forKey: "idleMinutes") == 15)
                    precondition(companion.menuIcon?.isTemplate == true)
                    precondition(companion.menuIcon?.size == NSSize(width: 18, height: 18))
                    if mode == "first" {
                        precondition(companion.window?.title == "Welcome to Mysterium")
                        precondition(companion.window?.isVisible == true)
                        precondition(companion.window!.frame.height >= 400)
                        try! render(companion.window!, "welcome")
                        try! await checkSetup(companion, contents: contents, home: home)
                        await checkUnexpectedExit(in: home)
                        companion.window?.close()
                        precondition(Keychain.requests == [true])
                    } else if mode == "quiet" {
                        precondition(companion.window == nil && Keychain.requests == [false])
                    } else {
                        precondition(Keychain.requests == [false, true, true])
                        companion.window?.close()
                    }
                    precondition(companion.running && settings.bool(forKey: "didExplainKeychain"))
                    let open = menu.item(withTitle: "Open Mysterium…")!
                    app.sendAction(open.action!, to: open.target, from: open)
                    let panel = companion.window!
                    precondition(panel.title == "Mysterium")
                    precondition(panel.frame.height > 400, "Center the full window, not just the title bar")
                    _ = companion.applicationShouldHandleReopen(app, hasVisibleWindows: true)
                    precondition(companion.window === panel)
                    await checkSessionActions(companion, menu, panel, renderVerified: mode == "first")
                    panel.close()
                    precondition(companion.window == nil)
                    stage = 1
                    duplicate = try! launch(home.appendingPathComponent("other-copy"), "duplicate", home)
                } else if stage == 1 && companion.window?.isVisible == true && duplicate?.isRunning == false {
                    precondition(duplicate?.terminationStatus == 0 && companion.running)
                    companion.window?.close()
                    stage = 2
                    let stop = menu.item(withTitle: "Stop Server")!
                    app.sendAction(stop.action!, to: stop.target, from: stop)
                } else if stage == 2 && titles.contains("Start Server") {
                    // Stopping the worker must not release the app lock.
                    duplicate = try! launch(home.appendingPathComponent("other-copy"), "duplicate", home)
                    stage = 3
                } else if stage == 3 && companion.window?.isVisible == true && duplicate?.isRunning == false {
                    precondition(duplicate?.terminationStatus == 0 && !companion.hasWorker)
                    stage = 4
                    app.stop(nil)
                    app.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [],
                        timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: false)
                }
            }
        }
        app.run()
        precondition(stage == 4)
        settings.synchronize()
    }
}

// Drive the real menu actions against the installed worker. The Node test
// holds the conflicting port and probes both transports between restarts.
extension MenuCheck {
    @MainActor static func waitFor(_ condition: () -> Bool) async {
        for _ in 0..<400 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(25))
        }
        fatalError("Menu operation timed out")
    }

    @MainActor static func checkRestarts(_ menu: Companion, _ settings: UserDefaults) async {
        let owner = menu.checkedSupervisor
        let ports = CommandLine.arguments.dropFirst(4).map { Int($0)! }
        func checkpoint(_ name: String) async {
            print(name)
            fflush(stdout)
            let reply = await Task.detached { readLine() }.value
            guard reply == name else { menu.stop(); exit(1) }
        }
        func ready() async {
            await waitFor { menu.running && menu.session == .missing }
            precondition(menu.clients == 0 && !menu.active)
        }
        menu.setPort(ports[0])
        await ready()
        await checkpoint("stdio")
        menu.toggleHTTP()
        await ready()
        precondition(menu.http && settings.bool(forKey: "http"))
        try! await checkReviews(menu)
        await checkpoint("enabled")
        let previous = owner.generation!
        let delayed = owner.onOutput!
        menu.setPort(ports[1])
        await ready()
        precondition(settings.integer(forKey: "port") == ports[1] && owner.generation != previous)
        delayed(previous, Data("clients 9\nverified\nactive\n".utf8))
        precondition(menu.clients == 0 && !menu.active && menu.session == .missing)
        await checkpoint("moved")
        respond = { _, _, button in precondition(button == "Replace"); return true }
        menu.rotate()
        await ready()
        await checkpoint("rotated")
        menu.setPort(ports[2])
        await waitFor { !menu.hasWorker }
        precondition(!menu.running && menu.clients == 0 && menu.state.contains("Start failed"))
        await checkpoint("conflict")
        menu.start()
        await ready()
        await checkpoint("recovered")
        menu.toggleHTTP()
        await ready()
        precondition(!menu.http && !settings.bool(forKey: "http"))
        await checkpoint("disabled")
        menu.stop()
        await waitFor { !menu.hasWorker }
        settings.removePersistentDomain(forName: menu.home.lastPathComponent)
        exit(0)
    }

    @MainActor static func checkReviews(_ menu: Companion) async throws {
        let file = menu.home.appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json")
        let backups = menu.home.appendingPathComponent(".config/mysterium/desktop/client-backups")
        let peer = Data(#"{"mcpServers":{"peer":{"command":"private-marker"}}}"#.utf8)
        let other = Data(#"{"mcpServers":{"mysterium":{"command":"private-marker"}}}"#.utf8)
        let files = FileManager.default
        let unexpected = respond
        defer { respond = unexpected }
        func review(_ steps: [(String, Bool)], edit: Data? = nil) async {
            var remaining = steps
            respond = { title, text, button in
                precondition(!text.contains("private-marker") && !title.contains("private-marker"))
                let (expected, answer) = remaining.removeFirst()
                precondition((button ?? title) == expected)
                if button == "Add" {
                    precondition(text.contains("Transport  stdio"))
                    if let edit { try! edit.write(to: file) }
                }
                return answer
            }
            menu.reviewClient(.desktop)
            await waitFor { !menu.reviewingClient }
            precondition(remaining.isEmpty)
        }
        await review([("Add", false)])
        precondition(!files.fileExists(atPath: file.path))
        try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try peer.write(to: file)
        let failure = ("Couldn’t confirm the client settings", false)
        await review([("Add", true), failure], edit: other)
        precondition(files.contents(atPath: file.path) == other)
        await review([("Review Replacement…", false)])
        await review([("Review Replacement…", true), ("Replace", false)])
        precondition(files.contents(atPath: file.path) == other)
        try Data().write(to: backups)
        await review([("Review Replacement…", true), ("Replace", true), failure])
        precondition(files.contents(atPath: file.path) == other)
        try files.removeItem(at: backups)
        await review([("Review Replacement…", true), ("Replace", true), ("Mysterium configured", true)])
        let installed = try Data(contentsOf: file)
        let json = try JSONSerialization.jsonObject(with: installed) as! NSDictionary
        let entry = (json["mcpServers"] as! NSDictionary)["mysterium"] as! NSDictionary
        precondition(entry.isEqual(to: ["command": menu.relay.path, "args": [String]()]))
        await review([("Remove", false)])
        precondition(files.contents(atPath: file.path) == installed)
        let copies = try files.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil)
        precondition(copies.count == 1)
        try Data(contentsOf: copies[0]).write(to: file)
        precondition(files.contents(atPath: file.path) == other)
        await review([("Review Replacement…", false)])
    }
}
