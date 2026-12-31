import AppKit
import SwiftUI

enum SessionStatus: String {
    case unchecked = "Session unchecked"
    case missing = "Sign-in required"
    case opening = "Opening browser…"
    case signing = "Waiting for browser sign-in"
    case checking = "Checking session…"
    case saved = "Session saved"
    case verified = "Session verified"
    case expired = "Session expired"
    case unavailable = "Unable to verify"
    case failed = "Verification failed · sign in again"
    case signingOut = "Signing out…"
    case signOutFailed = "Couldn’t sign out"

    var busy: Bool {
        self == .opening || self == .signing || self == .checking || self == .signingOut
    }

    var offersSignOut: Bool {
        self == .saved || self == .verified || self == .signOutFailed
    }

    var offersSignIn: Bool { self == .missing || self == .failed || self == .expired }
}

#if !MENU_CHECK
@main
#endif
@MainActor
final class Companion: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate, ObservableObject {
    static func main() {
        let app = NSApplication.shared
        // Exercise the shipped executable without touching the user's lock,
        // preferences, Keychain or server. A duplicate launch must not count.
        let check = CommandLine.arguments.dropFirst().elementsEqual(["--check-startup"])
        let delegate: Companion
        if check {
            guard let home = ProcessInfo.processInfo.environment["HOME"],
                  home.hasPrefix("/tmp/mysterium-startup-"),
                  let settings = UserDefaults(suiteName: UUID().uuidString) else { exit(1) }
            delegate = Companion(home: URL(fileURLWithPath: home), settings: settings)
        } else {
            delegate = Companion()
        }
        guard delegate.claimInstance() else { return }
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    private lazy var item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    var menuIcon: NSImage? { item.button?.image }
    private let settings: UserDefaults
    private let root: URL
    private let home: URL

    init(root: URL = Bundle.main.bundleURL.appendingPathComponent("Contents"),
         home: URL = FileManager.default.homeDirectoryForCurrentUser,
         settings: UserDefaults = .standard) {
        self.settings = settings
        self.root = root
        self.home = home
        super.init()
    }
    @Published private var worker: Process?
    private var input: FileHandle?
    private var instance: Instance?
    private(set) var window: NSWindow?
    var hasWorker: Bool { worker != nil }
    @Published private(set) var showInDock = false
    private var restarting = false
    // The native app outlives worker restarts caused by changing HTTP settings.
    private var lastCheck: SessionStatus?
    @Published private(set) var needsKeychain = false
    @Published private(set) var state = "Stopped"
    @Published private(set) var session: SessionStatus = .unchecked
    // A failed verification or replacement leaves any previous session on disk.
    @Published private(set) var hasSavedSession = false
    @Published private(set) var running = false
    var busy: Bool { session.busy }
    var signing: Bool { session == .signing }
    @Published private(set) var clients = 0
    @Published private(set) var active = false
    @Published private(set) var http = false
    @Published private(set) var port = 47831
    static let idleChoices = [1, 5, 10, 15, 30, 60]
    @Published private(set) var idleMinutes = 10

    static func idleLabel(_ minutes: Int) -> String {
        minutes == 1 ? "1 minute" : "\(minutes) minutes"
    }

    func setIdleMinutes(_ minutes: Int) {
        guard Self.idleChoices.contains(minutes), minutes != idleMinutes else { return }
        if hasWorker && !send("timeout \(minutes)") { return }
        idleMinutes = minutes
        settings.set(minutes, forKey: "idleMinutes")
    }

    @objc private func selectIdleTimeout(_ sender: NSMenuItem) {
        setIdleMinutes(sender.tag)
    }

    func claimInstance() -> Bool {
        if instance != nil { return true }
        do {
            instance = try Instance(home: home) { [weak self] in self?.showWindow() }
            return instance != nil
        } catch {
            _ = alert("Couldn’t open Mysterium", "Check permissions on ~/.config/mysterium/desktop and try again.")
            return false
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        settings.register(defaults: ["port": 47831])
        port = settings.integer(forKey: "port")
        let savedIdle = settings.integer(forKey: "idleMinutes")
        if Self.idleChoices.contains(savedIdle) { idleMinutes = savedIdle }
        http = settings.bool(forKey: "http")
        showInDock = settings.bool(forKey: "showInDock")
        let mark = NSImage(contentsOf: root.appendingPathComponent("Resources/Menu.svg"))
        mark?.isTemplate = true
        mark?.accessibilityDescription = "Mysterium"
        item.button?.image = mark ?? NSImage(systemSymbolName: "book.closed", accessibilityDescription: "Mysterium")
        if showInDock { NSApp.setActivationPolicy(.regular) }
        item.button?.toolTip = "Mysterium"
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        signal(SIGPIPE, SIG_IGN)
        if CommandLine.arguments.dropFirst().elementsEqual(["--check-startup"]) {
            explainKeychain()
            DispatchQueue.main.async {
                guard self.window?.isVisible == true, self.menuIcon != nil,
                      self.needsKeychain, !self.hasWorker else { exit(1) }
                print("Mysterium welcome window ready")
                NSApp.terminate(nil)
            }
        } else if settings.bool(forKey: "didExplainKeychain") {
            startWorker(interactive: false)
        } else {
            explainKeychain()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return false
    }

    @objc func showWindow() {
        if window == nil {
            let welcome = !settings.bool(forKey: "didExplainKeychain")
            let dashboard = Dashboard(companion: self, welcome: welcome)
            let host = NSHostingController(rootView: dashboard)
            let panel = NSWindow(contentViewController: host)
            panel.title = welcome ? "Welcome to Mysterium" : "Mysterium"
            panel.styleMask = [.titled, .closable, .miniaturizable]
            panel.isReleasedWhenClosed = false
            panel.isRestorable = false
            panel.collectionBehavior = [.moveToActiveSpace]
            panel.delegate = self
            // Center the complete view before AppKit's first layout pass.
            panel.setContentSize(host.view.fittingSize)
            panel.center()
            window = panel
        }
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        #if !MENU_CHECK
        NSApp.activate(ignoringOtherApps: true)
        #endif
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { window = nil }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        try? input?.close()
    }

    private func alert(_ title: String, _ message: String, confirm: String? = nil) -> Bool {
        #if MENU_CHECK
        fatalError("Unexpected alert: " + title)
        #else
        let dialog = NSAlert()
        dialog.messageText = title
        dialog.informativeText = message
        dialog.addButton(withTitle: confirm ?? "OK")
        if confirm != nil { dialog.addButton(withTitle: "Cancel") }
        NSApp.activate(ignoringOtherApps: true)
        return dialog.runModal() == .alertFirstButtonReturn
        #endif
    }

    private func explainKeychain() {
        needsKeychain = true
        state = "Waiting for Keychain access"
        showWindow()
    }

    @objc func start() {
        if needsKeychain { showWindow(); return }
        startWorker(interactive: true)
    }

    func continueSetup() {
        guard needsKeychain else { return }
        startWorker(interactive: true)
    }

    private func startWorker(interactive: Bool) {
        guard worker == nil else { return }
        var config: [String: Any]
        do {
            config = ["key": try Keychain.secret("session-key", interactive: interactive), "idleMinutes": idleMinutes]
            if http {
                config["http"] = ["port": port, "token": try Keychain.secret("http-token", interactive: interactive)]
            }
        } catch {
            explainKeychain()
            if interactive { state = "Keychain unavailable · try again" }
            return
        }
        needsKeychain = false
        settings.set(true, forKey: "didExplainKeychain")
        do {
            var message = try JSONSerialization.data(withJSONObject: config)
            message.append(10)
            let process = Process()
            let commands = Pipe(), events = Pipe()
            let resources = root.appendingPathComponent("Resources")
            process.executableURL = root.appendingPathComponent("MacOS/node")
            process.arguments = [resources.appendingPathComponent("dist/desktop/main.js").path]
            process.currentDirectoryURL = resources
            process.environment = [
                "HOME": home.path,
                "TMPDIR": NSTemporaryDirectory(), "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                "PLAYWRIGHT_BROWSERS_PATH": resources.appendingPathComponent("browsers").path
            ]
            process.standardInput = commands
            process.standardOutput = events
            process.terminationHandler = { [weak self] process in
                DispatchQueue.main.async { self?.stopped(process) }
            }
            try process.run()
            worker = process
            state = "Starting…"
            input = commands.fileHandleForWriting
            Task { [weak self] in
                do {
                    for try await event in events.fileHandleForReading.bytes.lines {
                        guard self?.worker === process else { return }
                        self?.receive(event)
                    }
                } catch { return }
            }
            try input?.write(contentsOf: message)
        } catch {
            try? input?.close()
            state = "Start failed"
            _ = alert("Couldn’t start Mysterium", "Check Keychain access and folder permissions, then try starting the server again.")
        }
    }

    private func stopped(_ process: Process) {
        guard process === worker else { return }
        worker = nil
        input = nil
        running = false
        hasSavedSession = false
        active = false
        clients = 0
        session = .unchecked
        state = process.terminationStatus == 0 ? "Stopped" : "Start failed · check port and permissions"
        if restarting { restarting = false; start() }
    }

    private func checked(_ result: SessionStatus) {
        lastCheck = result
        hasSavedSession = true
        session = result
    }

    func receive(_ event: String) {
        switch event {
        case "ready": running = true; state = "Running"
        case "active": active = true
        case "idle": active = false
        case "opening": session = .opening
        case "signing": session = .signing
        case "checking": session = .checking
        case "saved":
            hasSavedSession = true
            if let lastCheck {
                session = lastCheck
            } else {
                session = .saved
                lastCheck = .saved
                verify()
            }
        case "missing": lastCheck = nil; hasSavedSession = false; session = .missing
        case "verified": checked(.verified)
        case "expired": checked(.expired)
        case "unavailable": checked(.unavailable)
        case "failed": session = .failed
        case "forgetFailed": session = .signOutFailed
        default:
            if event.hasPrefix("clients ") { clients = Int(event.dropFirst(8)) ?? 0 }
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector? = nil, _ enabled: Bool = true) {
            let row = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            row.target = self
            row.isEnabled = action != nil && enabled
        }
        add("Open Mysterium…", #selector(showWindow))
        menu.addItem(.separator())
        add("Mysterium · " + state)
        if needsKeychain {
            menu.addItem(.separator())
            add("Quit Mysterium", #selector(quit))
            return
        }
        if running {
            add("\(clients) clients · Browser " + (active ? "active" : "idle"))
            add(session.rawValue)
            menu.addItem(.separator())
            if session.offersSignIn || signing {
                add(signing ? "Finish Sign-In" : "Sign In to D&D Beyond…", #selector(login))
            }
            if hasSavedSession {
                add(session == .unavailable ? "Retry Verification" : "Verify Session", #selector(verify), !busy)
                add("Sign Out…", #selector(signOut), !busy)
            }
        }
        menu.addItem(.separator())
        add("Copy Codex / ChatGPT Configuration", #selector(codex))
        add("Copy Claude Desktop Configuration", #selector(claude))
        add("Streamable HTTP", #selector(toggleHTTP), !busy)
        menu.items.last?.state = http ? .on : .off
        if http {
            add("Copy HTTP URL · \(port)", #selector(copyURL))
            add("Copy Bearer Token", #selector(copyToken))
            add("Rotate Bearer Token…", #selector(rotate), !busy)
            add("Change Port…", #selector(changePort), !busy)
        }
        menu.addItem(.separator())
        let timeout = menu.addItem(withTitle: "Browser Idle Timeout", action: nil, keyEquivalent: "")
        let choices = NSMenu()
        for minutes in Self.idleChoices {
            let option = choices.addItem(withTitle: Self.idleLabel(minutes), action: #selector(selectIdleTimeout(_:)), keyEquivalent: "")
            option.tag = minutes
            option.target = self
            option.state = idleMinutes == minutes ? .on : .off
        }
        timeout.submenu = choices
        add("Show in Dock", #selector(toggleDock))
        menu.items.last?.state = showInDock ? .on : .off
        if worker == nil { add("Start Server", #selector(start)) }
        else { add("Stop Server", #selector(stop)) }
        add("Quit Mysterium", #selector(quit))
    }

    @discardableResult
    private func send(_ command: String) -> Bool {
        guard let input else { return false }
        do {
            try input.write(contentsOf: Data((command + "\n").utf8))
            return true
        } catch {
            state = "Connection lost"
            return false
        }
    }
    @objc func login() {
        if signing { send("finish"); return }
        guard running && session.offersSignIn else { return }
        let chrome = LoginBrowser.installedChrome(home: home)
        let dialog = NSAlert()
        dialog.messageText = "Sign in to D&D Beyond"
        let browser = chrome == nil ? "the bundled Chrome for Testing" : "Google Chrome"
        dialog.informativeText = "Mysterium will open " + browser +
            " with a temporary profile. If the page stays blank, press ⌘R. Leave the window open and choose Finish Sign-In in Mysterium within five minutes. Signing in disconnects existing MCP clients."
        dialog.addButton(withTitle: chrome == nil ? "Open Browser" : "Open Chrome")
        dialog.addButton(withTitle: "Cancel")
        if chrome != nil { dialog.addButton(withTitle: "Use Bundled Browser") }
        NSApp.activate(ignoringOtherApps: true)
        let result = dialog.runModal()
        if result == .alertFirstButtonReturn, let chrome {
            send(chrome.rawValue)
        } else if result == .alertFirstButtonReturn || result == .alertThirdButtonReturn {
            send("login")
        }
    }
    @objc func verify() {
        guard running && hasSavedSession && !busy else { return }
        if send("verify") { session = .checking }
    }

    @objc func signOut() {
        requestSignOut {
            alert("Sign out of Mysterium on this Mac?",
                  "This removes the saved session and disconnects all Mysterium clients. You’ll stay signed in to D&D Beyond in your browser.",
                  confirm: "Sign Out")
        }
    }

    func requestSignOut(confirm: () -> Bool) {
        guard running && hasSavedSession && !busy && confirm() else { return }
        // Only the worker's missing event confirms removal.
        session = send("forget") ? .signingOut : .signOutFailed
    }
    @objc func toggleDock() {
        let show = !showInDock
        if NSApp.setActivationPolicy(show ? .regular : .accessory) {
            showInDock = show
            settings.set(show, forKey: "showInDock")
        }
    }
    @objc func stop() { try? input?.close() }
    @objc func quit() { NSApp.terminate(nil) }
    private func restart() {
        if worker == nil { start() }
        else { restarting = true; stop() }
    }
    @objc func toggleHTTP() {
        http.toggle()
        settings.set(http, forKey: "http")
        restart()
    }
    @objc func changePort() {
        let dialog = NSAlert()
        dialog.messageText = "Local HTTP port"
        dialog.informativeText = "Choose a port from 1024 to 65535. Changing it restarts the server."
        let field = NSTextField(string: String(port))
        field.frame.size = NSSize(width: 180, height: 24)
        dialog.accessoryView = field
        dialog.addButton(withTitle: "Save")
        dialog.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard dialog.runModal() == .alertFirstButtonReturn, let value = Int(field.stringValue),
              (1024...65535).contains(value) else { return }
        port = value
        settings.set(value, forKey: "port")
        restart()
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    var appPath: String { root.deletingLastPathComponent().path }
    private var command: String {
        let path = root.appendingPathComponent("MacOS/mysterium").path
        return String(decoding: try! JSONEncoder().encode(path), as: UTF8.self).replacingOccurrences(of: "\\/", with: "/")
    }
    @objc func codex() { copy("[mcp_servers.mysterium]\ncommand = \(command)\n") }
    @objc func claude() { copy("{\"mcpServers\":{\"mysterium\":{\"command\":\(command),\"args\":[]}}}") }
    @objc func copyURL() { copy("http://127.0.0.1:\(port)/mcp") }
    @objc func copyToken() {
        do {
            copy(try Keychain.secret("http-token"))
            let revision = NSPasteboard.general.changeCount
            DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
                if NSPasteboard.general.changeCount == revision { NSPasteboard.general.clearContents() }
            }
        }
        catch { _ = alert("Token unavailable", "Check Keychain access.") }
    }
    @objc func rotate() {
        if alert("Replace the HTTP token?", "The server will restart. Update your HTTP clients with the new token.", confirm: "Replace") {
            do { _ = try Keychain.secret("http-token", rotate: true); restart() }
            catch { _ = alert("Couldn’t rotate token", "Check Keychain access.") }
        }
    }
}
