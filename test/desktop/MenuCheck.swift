import AppKit
import ArtificiumDesktop
import ArtificiumUI
import SwiftUI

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
    @MainActor static var inspectAlert: ((NSAlert) -> Void)?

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

    static let checkAccessibility = ProcessInfo.processInfo.environment["MYSTERIUM_TEST_AX"] == "1"
    static let preview = ProcessInfo.processInfo.environment["MYSTERIUM_TEST_MENU_PREVIEW"] == "1"

    // Only capture the test process's own windows, and only during a local visual review.
    @MainActor static func capture(_ number: Int, _ name: String) throws {
        guard preview, number > 0 else { return }
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        tool.arguments = ["-x", "-o", "-l", String(number), "bin/artwork/Mysterium-\(name)-window.png"]
        try tool.run()
        tool.waitUntilExit()
        precondition(tool.terminationStatus == 0)
    }

    @MainActor static func bothAppearances(_ owner: Companion, _ name: String) async {
        if preview || checkAccessibility { NSApp.activate(ignoringOtherApps: true) }
        for mode in [Appearance.light, .dark] {
            owner.setAppearance(mode)
            try? await Task.sleep(for: .milliseconds(190))
            try! render(owner.window!, name + "-" + mode.rawValue.lowercased())
        }
        owner.setAppearance(.system)
    }

    @MainActor static func render(_ panel: NSWindow, _ name: String) throws {
        panel.layoutIfNeeded()
        panel.displayIfNeeded()
        // A regular developer build can live under a personal home directory.
        // Export path-bearing views only on explicit opt-in with a disposable copy.
        let review = name.hasPrefix("review-")
        if review || ["manual-", "details-", "settings-"].contains(where: name.contains) {
            guard preview, CommandLine.arguments[1].hasPrefix("/private/tmp/") else { return }
        }
        if preview && !review {
            if panel is CompanionWindow, !panel.isKeyWindow {
                NSApp.activate(ignoringOtherApps: true)
                panel.makeKeyAndOrderFront(nil)
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.12))
            CATransaction.flush()
            try capture(panel.windowNumber, name)
        }
        let view = panel.contentView!
        let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: image)
        // The alert backdrop is composited by the window server and is absent
        // from cacheDisplay. Supply the matching system color in this render.
        if review {
            panel.effectiveAppearance.performAsCurrentDrawingAppearance {
                NSGraphicsContext.saveGraphicsState()
                defer { NSGraphicsContext.restoreGraphicsState() }
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
                NSColor.windowBackgroundColor.setFill()
                NSRect(origin: .zero, size: image.size).fill(using: .destinationOver)
            }
        }
        try image.representation(using: .png, properties: [:])!.write(
            to: URL(fileURLWithPath: "bin/artwork/Mysterium-\(name).png"))
    }

    @MainActor static func checkSessionActions(_ companion: Companion,
                                               _ panel: NSWindow, renderVerified: Bool, board: NSPasteboard) async {
        func checkMenu(signIn: Bool, signOut: Bool) {
            let primary = StatusPage(companion, quick: false)
            let quick = StatusPage(companion, quick: true)
            precondition((primary[.login]?.enabled == true) == signIn)
            precondition((quick[.signOut]?.enabled == true) == signOut)
            precondition((quick[.verify]?.enabled == true) == signOut)
            if companion.session == .unavailable { precondition(primary[.verify]?.urgent == true) }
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
        if renderVerified {
            try? await Task.sleep(for: .milliseconds(100))
            try! render(panel, "recovery")
        }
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
        precondition(StatusPage(companion, quick: false)[.finish]?.enabled == true)
        let quick = StatusPage(companion, quick: true)
        precondition(quick[.stop]?.enabled == false && quick[.http]?.enabled == false)
        let before = companion.port
        companion.requestStop()
        companion.stop()
        companion.toggleHTTP()
        companion.setPort(before + 1)
        companion.rotate()
        precondition(companion.running && companion.signing && !companion.http && companion.port == before)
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
            panel.close()
            companion.showWindow()
            await checkPresentation(companion, companion.window!, board)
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
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let unsafe = Companion(root: directory.appendingPathComponent("${UNSAFE}/Contents"), home: directory,
                               settings: UserDefaults(suiteName: home.lastPathComponent)!, pasteboard: board)
        precondition(unsafe.snippet(for: .project) == nil)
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
            precondition(companion.snippet(for: client) == String(decoding: snippet, as: UTF8.self))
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
            if checkAccessibility,
               (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true {
                print("Interactive accessibility verification requires an unlocked desktop.")
                exit(2)
            }
            let home = URL(fileURLWithPath: "/private/tmp").appendingPathComponent("myst-" + UUID().uuidString)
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
        app.setActivationPolicy(CommandLine.arguments[2] == "first" ? .accessory : .prohibited)
        let contents = URL(fileURLWithPath: CommandLine.arguments[1])
        let mode = CommandLine.arguments[2]
        let home = URL(fileURLWithPath: CommandLine.arguments[3])
        let settings = UserDefaults(suiteName: home.lastPathComponent)!
        if mode == "first", checkAccessibility { settings.set(Int.random(in: 50000...64000), forKey: "port") }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let companion = Companion(root: contents, home: home, settings: settings, pasteboard: board)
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
        var stage = mode == "quiet" ? 0 : -1
        var duplicate: Process?
        app.applicationIconImage = NSImage(contentsOf: contents.appendingPathComponent("Resources/Mysterium.icns"))
        app.delegate = companion
        DispatchQueue.main.asyncAfter(deadline: .now() + (preview || checkAccessibility ? 150 : 70)) { fatalError("Menu check failed to exit") }
        let deadline = Date().addingTimeInterval(preview || checkAccessibility ? 145 : 65)
        Task { @MainActor in
            while stage < 4 {
                try? await Task.sleep(for: .milliseconds(100))
                guard Date() < deadline else { fatalError("Companion lifecycle timed out at stage \(stage)") }
                let primary = StatusPage(companion, quick: false)
                let quick = StatusPage(companion, quick: true)
                if stage == -1 {
                    precondition(companion.needsKeychain && !companion.hasWorker)
                    precondition(companion.window?.isVisible == true)
                    precondition(primary.commands.map(\.id) == [.show, .about, .quit])
                    precondition(primary == quick && !primary.ready)
                    if mode == "first" {
                        precondition(Keychain.requests.isEmpty)
                        precondition(companion.destination == .overview)
                        companion.pressStatusItem()
                        let menu = companion.statusMenu!
                        precondition(key(menu.panel!, ",", 43) && menu.panel != nil)
                        precondition(key(menu.panel!, "", 53, modifiers: []))
                        _ = key(companion.window!, "2", 19)
                        _ = key(companion.window!, ",", 43)
                        _ = key(companion.window!, "3", 20)
                        companion.showClients()
                        companion.showSettings()
                        precondition(!companion.inspecting && companion.inspection == nil)
                        precondition(companion.destination == .overview)
                        try! render(companion.window!, "keychain")
                        await bothAppearances(companion, "keychain")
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
                } else if stage == 0 && companion.running && companion.session == .missing {
                    precondition(primary.clients == "0 connections" && primary.service == "Sign-in required")
                    precondition(primary.commands.map(\.id) == [.login, .show, .settings, .clients, .quick, .help, .about, .quit])
                    precondition(primary[.login]?.urgent == true && quick[.http]?.checked == false)
                    precondition(quick[.dock]?.checked == (mode == "quiet"))
                    if mode == "quiet" {
                        precondition(app.activationPolicy() == .regular)
                        choose(companion, .dock, quick: true)
                        precondition(!companion.showInDock && app.activationPolicy() == .accessory)
                    }
                    precondition(!quick.commands.contains { $0.title.contains("Idle Timeout") })
                    precondition(companion.idleMinutes == (mode == "first" ? 10 : 15))
                    companion.setIdleMinutes(15)
                    companion.setIdleMinutes(0)
                    precondition(companion.idleMinutes == 15 && companion.running)
                    precondition(settings.integer(forKey: "idleMinutes") == 15)
                    precondition(companion.menuIcon?.isTemplate == true)
                    precondition(companion.menuIcon?.size == NSSize(width: 18, height: 18))
                    if mode == "first" {
                        precondition(companion.window?.title == "Welcome to Mysterium")
                        precondition(companion.window?.isVisible == true)
                        precondition(companion.window!.contentLayoutRect.size == Companion.dashboardSize)
                        try! render(companion.window!, "welcome")
                        await bothAppearances(companion, "welcome")
                        try! await checkSetup(companion, contents: contents, home: home)
                        await checkUnexpectedExit(in: home)
                        companion.window?.close()
                        precondition(Keychain.requests == [true])
                    } else if mode == "quiet" {
                        precondition(companion.window == nil && Keychain.requests == [false])
                        precondition(companion.appearance == .dark)
                        companion.setAppearance(.system)
                        precondition(NSApp.appearance == nil)
                    } else {
                        precondition(Keychain.requests == [false, true, true])
                        companion.window?.close()
                    }
                    precondition(companion.running && settings.bool(forKey: "didExplainKeychain"))
                    choose(companion, .show)
                    let panel = companion.window!
                    precondition(panel.title == "Mysterium")
                    precondition(panel.frame.height > 400, "Center the full window, not just the title bar")
                    _ = companion.applicationShouldHandleReopen(app, hasVisibleWindows: true)
                    precondition(companion.window === panel)
                    await checkSessionActions(companion, panel, renderVerified: mode == "first", board: board)
                    if mode == "first" {
                        precondition(board.string(forType: .string) == nil)
                        companion.codex()
                        precondition(board.string(forType: .string)?.contains("mcp_servers") == true)
                        companion.claude()
                        precondition(board.string(forType: .string)?.contains("mcpServers") == true)
                        companion.copyURL()
                        precondition(board.string(forType: .string) == companion.httpURL)
                        companion.copyToken()
                        let revision = board.changeCount
                        companion.codex()
                        companion.clearToken(revision: revision)
                        precondition(board.string(forType: .string)?.contains("mcp_servers") == true)
                        companion.copyToken()
                        companion.clearToken(revision: board.changeCount)
                        precondition(board.string(forType: .string) == nil)
                        choose(companion, .dock, quick: true)
                        precondition(companion.showInDock && settings.bool(forKey: "showInDock"))
                    }
                    if mode == "first", checkAccessibility {
                        companion.showSettings()
                        try? await Task.sleep(for: .milliseconds(300))
                        _ = menuAX(press: "Advanced")
                        await waitFor { menuAX().contains("Allow local HTTP connections") }
                        for enabled in [true, false] {
                            _ = menuAX(press: "Allow local HTTP connections")
                            await waitFor { companion.http == enabled && companion.running && companion.session == .missing }
                            precondition(settings.bool(forKey: "http") == enabled)
                            if enabled {
                                try! render(panel, "http-dark")
                                companion.receive("verified")
                                for mode in [Appearance.light, .dark] {
                                    companion.setAppearance(mode)
                                    companion.pressStatusItem()
                                    let menu = companion.statusMenu!
                                    menu.activate(menu.page[.quick]!)
                                    menu.selection = nil
                                    await waitFor { menuAX().contains("Change Port…") }
                                    precondition(menu.page.commands.count == 12 && menu.panel!.frame.width == 284)
                                    precondition(menu.panel!.screen!.visibleFrame.contains(menu.panel!.frame))
                                    try! render(menu.panel!, "quick-http-" + mode.rawValue.lowercased())
                                    menu.dismiss()
                                }
                                companion.receive("missing")
                                companion.setAppearance(.dark)
                            }
                        }
                        print("Verified HTTP switch persistence and worker restarts.")
                        companion.showOverview()
                    }
                    precondition(key(companion.window!, "w", 13))
                    precondition(companion.window == nil)
                    stage = 1
                    duplicate = try! launch(home.appendingPathComponent("other-copy"), "duplicate", home)
                } else if stage == 1 && companion.window?.isVisible == true && duplicate?.isRunning == false {
                    precondition(duplicate?.terminationStatus == 0 && companion.running)
                    let useUI = checkAccessibility && mode == "first"
                    if useUI { try? await Task.sleep(for: .milliseconds(200)) }
                    stage = 2
                    precondition(quick[.stop]?.enabled == true)
                    let unexpected = respond
                    var approvals = [false, true]
                    respond = { _, message, action in
                        precondition(action == "Stop Server" && message.contains("disconnects"))
                        return approvals.removeFirst()
                    }
                    inspectAlert = { dialog in
                        precondition(dialog.buttons[0].hasDestructiveAction && dialog.buttons[0].keyEquivalent.isEmpty)
                        precondition(dialog.buttons[1].keyEquivalent == "\u{1b}")
                        if useUI {
                            let approve = approvals.first!
                            let click: @MainActor @Sendable () -> Void = {
                                dialog.buttons[approve ? 0 : 1].performClick(nil)
                            }
                            let timer = Timer(fire: Date().addingTimeInterval(0.3), interval: 0, repeats: false) { _ in
                                MainActor.assumeIsolated { click() }
                            }
                            RunLoop.main.add(timer, forMode: .modalPanel)
                            precondition(dialog.runModal() == (approve ? .alertFirstButtonReturn : .alertSecondButtonReturn))
                        }
                    }
                    for count in [1, 0] {
                        if useUI {
                            _ = menuAX(press: "Stop Server")
                            await waitFor { approvals.count == count }
                        } else {
                            choose(companion, .stop, quick: true)
                        }
                        precondition(approvals.count == count)
                        if count == 1 { precondition(companion.running) }
                    }
                    companion.window?.close()
                    inspectAlert = nil
                    respond = unexpected
                } else if stage == 2 && quick[.start] != nil {
                    precondition(quick[.signOut] == nil && quick[.verify] == nil && primary.service == "Not checked")
                    companion.verify()
                    companion.requestSignOut { fatalError("Asked to sign out with no worker") }
                    // Stopping the worker must not release the app lock.
                    duplicate = try! launch(home.appendingPathComponent("other-copy"), "duplicate", home)
                    stage = 3
                } else if stage == 3 && companion.window?.isVisible == true && duplicate?.isRunning == false {
                    precondition(duplicate?.terminationStatus == 0 && !companion.hasWorker)
                    stage = 4
                    // Termination exits this disposable child. The parent checks its exit status.
                    if mode == "locked" {
                        settings.synchronize()
                        board.releaseGlobally()
                        companion.pressStatusItem()
                        print("Verified locked launch, Command-W and stop confirmation. Quitting with Command-Q.")
                        fflush(stdout)
                        precondition(key(companion.statusMenu!.panel!, "q", 12))
                        fatalError("Command-Q did not terminate the test companion")
                    }
                    app.stop(nil)
                    app.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [],
                        timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: false)
                }
            }
        }
        app.run()
        precondition(stage == 4)
        print("Verified", mode, "launch, Command-W, stop cancellation and confirmation.")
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
        let quick = StatusPage(menu, quick: true)
        precondition(quick[.http]?.checked == true && quick[.url]?.title.contains(String(ports[0])) == true)
        precondition(quick[.token] != nil && quick[.rotate]?.enabled == true && quick[.port]?.enabled == true)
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
        precondition(menu.failureHint?.contains("port") == true)
        let failure = StatusPage(menu, quick: false)
        precondition(failure.failed && failure[.start]?.urgent == true)
        await checkpoint("conflict")
        menu.start()
        await ready()
        precondition(menu.failureHint == nil)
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
        menu.selectClient(.desktop)
        menu.navigate(.clients)
        defer { menu.navigate(.overview) }
        func review(_ steps: [(String, Bool)], edit: Data? = nil, beforePress: Data? = nil) async {
            menu.refreshClient()
            await waitFor { !menu.inspecting }
            if let beforePress { try! beforePress.write(to: file) }
            var remaining = steps
            respond = { title, text, button in
                precondition(!text.contains("private-marker") && !title.contains("private-marker"))
                let (expected, answer) = remaining.removeFirst()
                precondition((button ?? title) == expected)
                if button == "Configure" {
                    precondition(text.contains("Review this local registration"))
                    if let edit { try! edit.write(to: file) }
                }
                return answer
            }
            menu.reviewClient(.desktop, displayed: menu.inspection!)
            await waitFor { !menu.reviewingClient }
            precondition(remaining.isEmpty)
        }
        inspectAlert = { dialog in
            guard let preview = dialog.accessoryView else { fatalError("Missing registration preview") }
            precondition(preview.frame.width >= 360 && preview.frame.height >= 160)
        }
        await review([("Configure", false)])
        inspectAlert = nil
        precondition(!files.fileExists(atPath: file.path))
        try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Even an edit that leaves the action title unchanged invalidates review.
        await review([("Client settings changed", true)], beforePress: peer)
        precondition(files.contents(atPath: file.path) == peer && menu.inspection?.state == .missing)
        let failure = ("Couldn’t confirm the client settings", false)
        await review([("Configure", true), failure], edit: other)
        precondition(files.contents(atPath: file.path) == other)
        await review([("Review Replacement…", false)])
        inspectAlert = { dialog in
            if dialog.buttons.first?.title == "Replace" {
                precondition(dialog.buttons[0].hasDestructiveAction && dialog.buttons[0].keyEquivalent.isEmpty)
                precondition(dialog.buttons[1].keyEquivalent == "\u{1b}")
            }
        }
        await review([("Review Replacement…", true), ("Replace", false)])
        inspectAlert = nil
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

// Exercise AppKit actions and the SwiftUI accessibility hierarchy in-process.
// No System Events access, global key events, real clipboard or Keychain.
extension MenuCheck {
    @MainActor static func menuAX(press title: String? = nil) -> [String] {
        var target: AXUIElement?
        func walk(_ node: AXUIElement, _ depth: Int) -> [String] {
            if depth > 22 { return [] }
            var items: CFTypeRef?
            var result: [String] = []
            for key in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute] {
                if AXUIElementCopyAttributeValue(node, key as CFString, &items) == .success, let s = items as? String {
                    result.append(s)
                }
            }
            if let title, result.contains(title) {
                var actions: CFArray?
                if AXUIElementCopyActionNames(node, &actions) == .success,
                   (actions as? [String])?.contains(kAXPressAction) == true {
                    target = node
                }
            }
            if AXUIElementCopyAttributeValue(node, kAXChildrenAttribute as CFString, &items) == .success,
               let children = items as? [AXUIElement] {
                result += children.flatMap { walk($0, depth + 1) }
            }
            return result
        }
        let app = AXUIElementCreateApplication(getpid())
        // A nonactivating status panel can appear only under AXWindows.
        var labels = walk(app, 0)
        var value: CFTypeRef?
        if NSApp.keyWindow?.title == "Mysterium Menu",
           AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
           let windows = value as? [AXUIElement] {
            labels += windows.flatMap { walk($0, 0) }
        }
        if let target, let title {
            precondition(AXUIElementPerformAction(target, kAXPressAction as CFString) == .success)
            print("AXPress", title)
            fflush(stdout)
        } else if let title {
            print("Missing accessible control", title)
            fflush(stdout)
            fatalError("Missing accessible control " + title)
        }
        return labels
    }

    @MainActor static func key(_ panel: NSWindow, _ text: String, _ code: UInt16,
                                modifiers: NSEvent.ModifierFlags = .command) -> Bool {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
            timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: text,
            charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
        return panel.performKeyEquivalent(with: event)
    }

    @MainActor static func checkLicense(_ owner: Companion, _ about: NSWindow, _ suffix: String) async {
        let bundled = try! String(contentsOf: owner.root.appendingPathComponent("Resources/LICENSE"), encoding: .utf8)
        let blocks = bundled.trimmingCharacters(in: .newlines).components(separatedBy: "\n\n")
        precondition(blocks.count == 5)
        let paragraphs = blocks.dropFirst(2).map { $0.replacingOccurrences(of: "\n", with: " ") }
        let expected = (Array(blocks.prefix(2)) + paragraphs).joined(separator: "\n\n")
        await waitFor { about.attachedSheet != nil && menuAX().joined().contains(expected) }
        let sheet = about.attachedSheet!
        try? await Task.sleep(for: .milliseconds(350))
        try! render(sheet, "license-" + suffix)
        func findScroll(_ view: NSView) -> NSScrollView? {
            if let pane = view as? NSScrollView, pane.documentView != nil { return pane }
            return view.subviews.compactMap(findScroll).first
        }
        guard let pane = findScroll(sheet.contentView!), let document = pane.documentView else {
            fatalError("The license must scroll to the final disclaimer")
        }
        let initial = pane.documentVisibleRect
        document.scroll(NSPoint(x: 0, y: document.frame.height - pane.contentSize.height))
        await waitFor {
            pane.documentVisibleRect.minY > initial.minY &&
                pane.documentVisibleRect.maxY >= document.bounds.maxY - 1
        }
        try? await Task.sleep(for: .milliseconds(350))
        try! render(sheet, "license-bottom-" + suffix)
        print("Verified separate credits, unbroken MIT paragraphs and scroll to final disclaimer", suffix)
        fflush(stdout)
    }

    @MainActor static func checkManual(_ owner: Companion, _ panel: NSWindow, _ board: NSPasteboard,
                                       _ suffix: String, expanded: Bool = false) async {
        func copy(_ field: String, _ expected: String) async {
            board.clearContents()
            _ = menuAX(press: "Copy " + field)
            await waitFor { board.string(forType: .string) == expected }
            board.clearContents()
        }
        await copy("test question", ClientPanel.question)
        if !expanded { _ = menuAX(press: "Manual setup") }
        await waitFor { menuAX().contains("Copy settings") }
        try? await Task.sleep(for: .milliseconds(350))
        func scroll(_ view: NSView) {
            if let pane = view as? NSScrollView, let doc = pane.documentView {
                doc.scroll(NSPoint(x: 0, y: max(0, doc.frame.height - pane.contentSize.height)))
            } else { view.subviews.forEach(scroll) }
        }
        scroll(panel.contentView!)
        try? await Task.sleep(for: .milliseconds(350))
        try! render(panel, "manual-" + suffix)
        await copy("file to edit", owner.inspection!.file)
        await copy("settings", owner.snippet(for: owner.selectedClient)!)
        print("Verified all three copies", suffix)
        fflush(stdout)
    }

    @MainActor private final class CompactMenuCheck: NSObject {
        @objc func chooseSettings(_ timer: Timer) {
            guard let menu = timer.userInfo as? NSMenu else { fatalError("Missing compact menu") }
            defer { menu.cancelTracking() }
            let titles = menu.items.map(\.title).filter { !$0.isEmpty }
            precondition(titles == Destination.allCases.map(\.rawValue) + ["About Mysterium"])
            menu.performActionForItem(at: menu.indexOfItem(withTitle: "Settings"))
        }
    }

    // AppKit creates the compact SwiftUI menu lazily. Inspect only this process’s
    // menu and dispatch its own item action while it is tracking.
    @MainActor static func checkCompactMenu(_ owner: Companion) async {
        let observer = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification,
            object: nil, queue: .main) { note in
            MainActor.assumeIsolated {
                let timer = Timer(fireAt: Date().addingTimeInterval(0.25), interval: 0,
                    target: CompactMenuCheck(), selector: #selector(CompactMenuCheck.chooseSettings(_:)),
                    userInfo: note.object, repeats: false)
                RunLoop.main.add(timer, forMode: .eventTracking)
                RunLoop.main.add(timer, forMode: .common)
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        _ = menuAX(press: "Navigate")
        await waitFor { owner.destination == .settings }
        print("Verified compact menu destinations and Settings action.")
    }

    // Exercise the displayed action, including a settings edit after display
    // but before the press. Only checkSetup's disposable Claude file is used.
    @MainActor static func checkRegistration(_ owner: Companion, _ panel: NSWindow, _ suffix: String) async throws {
        let file = owner.home.appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json")
        let files = FileManager.default
        let original = try Data(contentsOf: file)
        let matching = Data(owner.snippet(for: .desktop)!.utf8)
        let different = Data(#"{"mcpServers":{"mysterium":{"command":"private-marker"}}}"#.utf8)
        let unexpected = respond
        defer { inspectAlert = nil; respond = unexpected }

        func action(_ name: String, _ steps: [(String, Bool, String?)]) async {
            var remaining = steps
            var clicked: Bool?
            inspectAlert = { dialog in
                let (_, answer, capture) = remaining.first!
                guard dialog.accessoryView != nil || capture != nil else { return }
                let before = files.contents(atPath: file.path)
                dialog.layout()
                dialog.window.animationBehavior = .none
                let perform: @MainActor @Sendable () -> Void = {
                    if checkAccessibility {
                        let details = menuAX().joined(separator: " ")
                        if dialog.accessoryView != nil {
                            precondition(details.contains("stdio") && details.contains("mysterium") && details.contains("Claude Desktop"))
                        }
                        precondition(!details.contains("private-marker"))
                    }
                    if let capture { try! render(dialog.window, "review-" + capture + suffix) }
                    precondition(files.contents(atPath: file.path) == before)
                    dialog.buttons[answer ? 0 : 1].performClick(nil)
                }
                let timer = Timer(fire: Date().addingTimeInterval(0.35), interval: 0, repeats: false) { _ in
                    MainActor.assumeIsolated { perform() }
                }
                RunLoop.main.add(timer, forMode: .modalPanel)
                let result = dialog.runModal()
                precondition(result == (answer ? .alertFirstButtonReturn : .alertSecondButtonReturn))
                clicked = result == .alertFirstButtonReturn
            }
            respond = { title, _, button in
                let (expected, answer, _) = remaining.removeFirst()
                precondition((button ?? title) == expected)
                if button != nil { precondition(clicked == answer) }
                defer { clicked = nil }
                return clicked ?? answer
            }
            precondition(owner.inspection?.state.actionTitle == name)
            if checkAccessibility {
                await waitFor { menuAX().contains(name) }
                _ = menuAX(press: name)
            } else { owner.reviewClient(.desktop, displayed: owner.inspection!) }
            await waitFor { remaining.isEmpty && !owner.reviewingClient }
        }

        func captureState(_ name: String, title: String) async throws {
            for narrow in [false, true] {
                panel.setContentSize(narrow ? NSSize(width: 390, height: 480) : Companion.dashboardSize)
                try? await Task.sleep(for: .milliseconds(200))
                if checkAccessibility {
                    let labels = menuAX()
                    precondition(labels.contains(title) && !labels.contains("Review Settings…"))
                }
                try render(panel, (narrow ? "narrow-" : "") + name + "-" + suffix)
            }
            panel.setContentSize(Companion.dashboardSize)
            try? await Task.sleep(for: .milliseconds(180))
        }

        let configure = "Configure Automatically…", remove = "Review Removal…", change = "Review Changes…"
        await action(configure, [("Configure", false, "")])
        precondition(files.contents(atPath: file.path) == original)
        try matching.write(to: file)
        await action(configure, [("Client settings changed", true, "stale-")])
        precondition(owner.inspection?.state == .configured && files.contents(atPath: file.path) == matching)
        try await captureState("configured", title: remove)
        await action(remove, [("Remove", false, "remove-")])
        precondition(files.contents(atPath: file.path) == matching)
        try different.write(to: file)
        owner.refreshClient()
        await waitFor { !owner.inspecting }
        try await captureState("different", title: change)
        await action(change, [("Review Replacement…", true, "changes-"), ("Replace", false, "replace-")])
        precondition(files.contents(atPath: file.path) == different)
        try original.write(to: file)
        owner.refreshClient()
        await waitFor { !owner.inspecting }
        await action(configure, [("Configure", true, nil), ("Mysterium configured", true, nil)])
        precondition(owner.inspection?.state == .configured)
        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! NSDictionary
        let expected = try JSONSerialization.jsonObject(with: matching) as! NSDictionary
        precondition(saved == expected)
        await action(remove, [("Remove", true, nil), ("Mysterium removed", true, nil)])
        precondition(owner.inspection?.state == .missing)
        let removed = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! NSDictionary
        let initial = try JSONSerialization.jsonObject(with: original) as! NSDictionary
        precondition(removed == initial)
        print("Verified all setup titles, cancellation, stale preflight, Configure and Remove with file checks", suffix)
    }

    @MainActor static func choose(_ owner: Companion, _ id: StatusCommand.ID, quick: Bool = false) {
        owner.pressStatusItem()
        let menu = owner.statusMenu!
        precondition(menu.panel != nil && !menu.page.quick)
        if quick { menu.activate(menu.page[.quick]!) }
        let row = menu.page[id]!
        precondition(row.enabled)
        menu.activate(row)
        precondition(menu.panel == nil)
    }

    @MainActor static func checkStatusMenu(_ owner: Companion, _ suffix: String) async {
        let menu = owner.statusMenu!
        owner.receive("clients 1")
        owner.pressStatusItem()
        let popup = menu.panel!
        func pause() async { try? await Task.sleep(for: .milliseconds(140)) }
        await pause()
        precondition(menu.page.commands.map(\.id) == [.show, .settings, .clients, .quick, .help, .about, .quit])
        precondition(menu.page.clients == "1 connection" && menu.page.service == "Verified")
        precondition(popup.frame.width == 284 && popup.frame.height >= 350)
        let height = popup.frame.height
        try! render(popup, "menu-" + suffix)
        if checkAccessibility {
            precondition(popup.isVisible && popup.isKeyWindow)
            await waitFor {
                let text = menuAX().joined(separator: " ")
                return text.contains("1 connection") && text.contains("Client activity")
            }
            _ = menuAX(press: "Quick Actions")
            await waitFor { menu.page.quick && menuAX().contains("Back to Mysterium menu") }
            _ = menuAX(press: "Back to Mysterium menu")
            await waitFor { menu.selection == .quick && !menu.page.quick }
            menu.selection = nil
        }
        owner.receive("clients 0")
        owner.receive("missing")
        await pause()
        precondition(menu.page.clients == "0 connections" && menu.page[.login]?.urgent == true)
        precondition(popup.frame.height == height + 29)
        try! render(popup, "attention-" + suffix)
        let stale = menu.page[.login]!
        owner.receive("verified")
        menu.activate(stale)
        await pause()
        precondition(menu.panel === popup && menu.page[.login] == nil && popup.frame.height == height)
        func send(_ code: UInt16) { precondition(key(popup, "", code, modifiers: [])) }
        menu.selection = nil
        precondition(key(popup, "", 48, modifiers: [.shift]) && menu.selection == .quit)
        send(48)
        precondition(menu.selection == .show)
        for _ in 0..<3 { send(125) }
        precondition(menu.selection == .quick)
        send(124)
        await pause()
        precondition(menu.page.quick && menu.selection == .verify)
        menu.selection = nil
        precondition(menu.page[.stop]?.title == "Stop Server…")
        try! render(popup, "quick-" + suffix)
        for back: UInt16 in [123, 53] {
            send(back)
            precondition(menu.selection == .quick && !menu.page.quick)
            send(36)
            precondition(menu.page.quick)
        }
        owner.pressStatusItem()
        precondition(menu.panel == nil)
        owner.pressStatusItem()
        precondition(!menu.page.quick)
        precondition(key(menu.panel!, "", 53, modifiers: []))
        precondition(menu.panel == nil)
        owner.pressStatusItem()
        menu.selection = .show
        precondition(key(menu.panel!, "", 49, modifiers: []))
        precondition(menu.panel == nil && owner.destination == .overview)
        owner.pressStatusItem()
        precondition(menu.panel != nil && !menu.page.quick)
        if checkAccessibility {
            let outside = NSEvent.mouseEvent(with: .otherMouseDown, location: NSPoint(x: 0, y: 0),
                modifierFlags: [], timestamp: 0, windowNumber: owner.window!.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
            NSApp.sendEvent(outside)
            precondition(menu.panel == nil)
            print("Verified status panel AX activation, back focus and outside mouse dismissal", suffix)
            owner.pressStatusItem()
        }
        precondition(key(menu.panel!, ",", 43))
        precondition(menu.panel == nil && owner.destination == .settings)
        owner.showOverview()
        await pause()
        print("Verified status item, live updates, stale action, arrows, Return, Escape and Command-comma", suffix)
    }

    @MainActor static func checkPresentation(_ owner: Companion, _ panel: NSWindow, _ board: NSPasteboard) async {
        func pause() async { try? await Task.sleep(for: .milliseconds(130)) }
        // Start a read-only check, leave the page and ensure no response leaks into another view.
        owner.navigate(.clients)
        precondition(owner.inspecting)
        owner.navigate(.overview)
        precondition(!owner.inspecting && owner.inspection == nil)
        precondition(Destination.allCases.map(\.rawValue) == ["Overview", "Settings", "AI Clients", "Help"])
        precondition(Companion.validPort("1024") == 1024 && Companion.validPort("65535") == 65535)
        for bad in ["", "123x", "1023", "65536"] { precondition(Companion.validPort(bad) == nil) }
        precondition(Companion.version(owner.root).contains("."))
        let longPath = "/Sample/" + String(repeating: "Mélange", count: 300)
        let scroll = reviewAccessory(ClientReviewSummary(client: "Claude Code", scope: "Selected project",
            transport: "stdio", destination: longPath, change: "Replace", risk: "Review local paths.")) as! NSScrollView
        precondition(scroll.documentView!.frame.height > scroll.frame.height && scroll.frame.height <= 330)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: scroll.documentView!.frame.height - scroll.contentSize.height))
        precondition(scroll.documentVisibleRect.minY > 0)
        for mode in [Appearance.light, .dark] {
            let suffix = mode.rawValue.lowercased()
            owner.setAppearance(mode)
            choose(owner, .show)
            await pause()
            await checkStatusMenu(owner, suffix)
            // Interactive AX checks require an accessible foreground window.
            // Keep headless installer runs independent of the desktop session.
            if checkAccessibility {
                let expected = ["Server Running", "D&D Beyond Session verified",
                                "AI Clients 0 connections", "Verify Session", "Sign Out"]
                await waitFor {
                    let overview = menuAX().joined(separator: " ").components(separatedBy:
                        CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",")))
                        .filter { !$0.isEmpty }.joined(separator: " ")
                    return expected.allSatisfy { overview.contains($0) } && !overview.contains("Browser") &&
                        !overview.contains("Review AI Clients") && !overview.contains("Recent Activity")
                }
                print("Verified accessible status rows and account actions in " + suffix)
            }
            precondition(panel.contentLayoutRect.size == Companion.dashboardSize)
            try! render(panel, "overview-" + suffix)
            owner.receive("unavailable")
            await pause()
            precondition(panel.contentLayoutRect.size == Companion.dashboardSize)
            try! render(panel, "recovery-" + suffix)
            owner.receive("verified")
            await pause()
            precondition(key(panel, ",", 43))
            await pause()
            precondition(owner.destination == .settings)
            try! render(panel, "settings-" + suffix)
            if checkAccessibility {
                _ = menuAX(press: mode == .light ? "Dark" : "Light")
                await waitFor { owner.appearance != mode }
                _ = menuAX(press: mode.rawValue)
                await waitFor { owner.appearance == mode }
                _ = menuAX(press: "Advanced")
                await waitFor { menuAX().contains("Allow local HTTP connections") }
                try? await Task.sleep(for: .milliseconds(400))
                try! render(panel, "advanced-" + suffix)
            }
            precondition(key(panel, "\u{1b}", 53, modifiers: []))
            await pause()
            precondition(owner.destination == .overview)
            if checkAccessibility { _ = menuAX(press: "AI Clients") }
            else { choose(owner, .clients) }
            await pause()
            precondition(owner.destination == .clients)
            await waitFor { !owner.inspecting }
            precondition(owner.inspection?.state == .missing)
            await pause()
            try! render(panel, "clients-" + suffix)
            if checkAccessibility {
                let previous = owner.inspectionID
                _ = menuAX(press: "Check settings again")
                await waitFor { previous != owner.inspectionID && !owner.inspecting }
                precondition(owner.inspection?.state == .missing)
                await pause()
                await checkManual(owner, panel, board, suffix)
                _ = menuAX(press: "Claude Code")
                await waitFor { owner.selectedClient == .project && !owner.inspecting }
                precondition(owner.inspection == nil)
                // Stand in for the open-panel result with the disposable project from checkSetup.
                owner.clientProject = owner.home.appendingPathComponent("Sample Project")
                owner.refreshClient()
                await waitFor { !owner.inspecting }
                precondition(owner.inspection?.file.hasSuffix("/Sample Project/.mcp.json") == true)
                await pause()
                await checkManual(owner, panel, board, "project-" + suffix, expanded: true)
                owner.clientProject = nil
            }
            precondition(key(panel, "1", 18) && owner.destination == .overview)
            owner.selectClient(.codex)
            await pause()
            precondition(key(panel, "2", 19) && owner.destination == .settings)
            precondition(key(panel, "3", 20) && owner.destination == .clients)
            await waitFor { !owner.inspecting }
            await pause()
            if checkAccessibility { _ = menuAX(press: "Claude Desktop") }
            else { owner.selectClient(.desktop) }
            await waitFor { owner.selectedClient == .desktop && !owner.inspecting }
            await pause()
            try! await checkRegistration(owner, panel, suffix)
            if checkAccessibility {
                await pause()
                await checkManual(owner, panel, board, "desktop-" + suffix)
            }
            precondition(key(panel, "4", 21) && owner.destination == .help)
            _ = key(panel, "5", 23)
            precondition(owner.destination == .help)
            await pause()
            try! render(panel, "help-" + suffix)
            if checkAccessibility {
                _ = menuAX(press: "Connect an AI client")
                await waitFor { menuAX().joined().contains("Configure Automatically…") }
                try? await Task.sleep(for: .milliseconds(400))
                try! render(panel, "setup-help-" + suffix)
                _ = menuAX(press: "Connect an AI client")
                try? await Task.sleep(for: .milliseconds(400))
                _ = menuAX(press: "Technical details")
                await waitFor { menuAX().contains("Running copy") }
                try? await Task.sleep(for: .milliseconds(400))
                try! render(panel, "details-" + suffix)
                _ = menuAX(press: "About Mysterium")
                await waitFor { owner.about != nil }
            } else { choose(owner, .about) }
            await pause()
            let about = owner.about!
            precondition(about.isVisible)
            if checkAccessibility {
                await waitFor {
                    let aboutText = menuAX().joined()
                    return aboutText.contains(Companion.version(owner.root)) &&
                        aboutText.contains("© 2026 DavidJBianco and Mysterium contributors") &&
                        aboutText.contains("Portions © 2026 ddb-mcp contributors")
                }
            }
            try! render(about, "about-" + suffix)
            if checkAccessibility {
                _ = menuAX(press: "View MIT License")
                await checkLicense(owner, about, suffix)
                if mode == .light {
                    _ = menuAX(press: "Done")
                } else {
                    precondition(key(about.attachedSheet!, "\u{1b}", 53, modifiers: []))
                }
                await waitFor { about.attachedSheet == nil }
            }
            about.close()
            precondition(owner.about == nil && owner.window === panel)
            owner.selectClient(.codex)
            choose(owner, .show)
            owner.receive("signing")
            await pause()
            precondition(!owner.canChangeServer)
            try! render(panel, "signing-" + suffix)
            owner.receive("verified")
            let small = NSSize(width: 390, height: 480)
            panel.setContentSize(small)
            for (shortcut, code, page) in [("1", UInt16(18), Destination.overview), ("2", 19, .settings),
                                           ("3", 20, .clients), ("4", 21, .help)] {
                precondition(key(panel, shortcut, code))
                await waitFor { !owner.inspecting }
                await pause()
                precondition(owner.destination == page && panel.contentLayoutRect.size == small)
                try! render(panel, "narrow-" + String(describing: page) + "-" + suffix)
                if checkAccessibility && page == .overview { await checkCompactMenu(owner) }
                if checkAccessibility && page == .clients {
                    precondition(menuAX().contains("Configure Automatically…"))
                    _ = menuAX(press: "Claude Desktop")
                    await waitFor { owner.selectedClient == .desktop && !owner.inspecting }
                    await pause()
                    _ = menuAX(press: "Codex")
                    await waitFor { owner.selectedClient == .codex && !owner.inspecting }
                    await pause()
                    await checkManual(owner, panel, board, "narrow-" + suffix)
                }
                if checkAccessibility && page == .settings {
                    precondition(menuAX().contains("Navigate"))
                    _ = menuAX(press: "Advanced")
                    await waitFor { menuAX().contains("Allow local HTTP connections") }
                    try? await Task.sleep(for: .milliseconds(400))
                    try! render(panel, "narrow-advanced-" + suffix)
                    let labels = menuAX().joined()
                    precondition(labels.contains("Show in Dock") && labels.contains("Allow local HTTP connections"))
                }
            }
            precondition(key(panel, "\u{1b}", 53, modifiers: []) && owner.destination == .overview)
            choose(owner, .settings)
            precondition(owner.destination == .settings)
            panel.setContentSize(Companion.dashboardSize)
            await pause()
            precondition(owner.destination == .settings && panel.contentLayoutRect.size == Companion.dashboardSize)
            choose(owner, .show)
        }
        if checkAccessibility { print("Verified registration and About accessibility in both appearances.") }
        print("Verified wide and narrow navigation, native Cancel, Command-1/2/3/4, Command-comma, Escape and appearance.")
    }
}
