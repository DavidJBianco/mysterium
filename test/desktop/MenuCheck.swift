import AppKit

// Link this test substitute instead of the production Keychain adapter.
enum Keychain {
    static var requests: [Bool] = []
    static func secret(_ account: String, rotate: Bool = false, interactive: Bool = true) throws -> String {
        requests.append(interactive)
        if CommandLine.arguments[2] == "locked" && requests.count <= 2 {
            throw CocoaError(.fileReadNoPermission)
        }
        return Data(repeating: 7, count: 32).base64EncodedString()
    }
}

@main
struct MenuCheck {
    static func launch(_ executable: URL, _ mode: String, _ home: URL) throws -> Process {
        let child = Process()
        child.executableURL = executable
        child.arguments = [CommandLine.arguments[1], mode, home.path]
        try child.run()
        return child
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
            while stage < 3 {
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
                        let view = companion.window!.contentView!
                        let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                        view.cacheDisplay(in: view.bounds, to: image)
                        try! image.representation(using: .png, properties: [:])!.write(
                            to: URL(fileURLWithPath: "bin/artwork/Mysterium-keychain.png"))
                    } else {
                        precondition(Keychain.requests == [false])
                        companion.continueSetup()
                        precondition(companion.needsKeychain && !companion.hasWorker)
                    }
                    companion.continueSetup()
                    precondition(!companion.needsKeychain)
                    stage = 0
                } else if stage == 0 && titles.contains("Sign-in required") {
                    precondition(titles.contains("0 clients · Browser idle"))
                    precondition(titles.contains("Sign In to D&D Beyond…"))
                    precondition(titles.contains("Streamable HTTP"))
                    precondition(menu.item(withTitle: "Show in Dock")?.state == .off)
                    precondition(companion.menuIcon?.isTemplate == true)
                    precondition(companion.menuIcon?.size == NSSize(width: 18, height: 18))
                    if mode == "first" {
                        precondition(companion.window?.title == "Welcome to Mysterium")
                        precondition(companion.window?.isVisible == true)
                        let view = companion.window!.contentView!
                        precondition(view.bounds.width >= 536 && view.bounds.height >= 400)
                        let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                        view.cacheDisplay(in: view.bounds, to: image)
                        try! image.representation(using: .png, properties: [:])!.write(
                            to: URL(fileURLWithPath: "bin/artwork/Mysterium-welcome.png"))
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
                    // Exercise status changes without opening a browser or reading a session.
                    companion.receive("opening")
                    companion.receive("signing")
                    precondition(companion.signing && companion.busy)
                    companion.receive("verified")
                    precondition(!companion.signing && !companion.busy)
                    companion.receive("missing")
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
                    precondition(try! Instance(home: home, reopen: {}) == nil)
                    stage = 3
                    app.stop(nil)
                    app.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [],
                        timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: false)
                }
            }
        }
        app.run()
        precondition(stage == 3)
        settings.synchronize()
    }
}
