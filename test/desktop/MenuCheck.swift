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
                        try! render(companion.window!, "keychain")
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
