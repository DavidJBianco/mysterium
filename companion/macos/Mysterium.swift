import ArtificiumDesktop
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
    private static let checkServer = CommandLine.arguments.dropFirst().elementsEqual(["--check-server"])

    static func main() {
        let app = NSApplication.shared
        // Exercise the shipped executable without touching the user's lock,
        // preferences, Keychain or server. A duplicate launch must not count.
        let check = CommandLine.arguments.dropFirst().elementsEqual(["--check-startup"])
        let delegate: Companion
        if check || checkServer {
            guard let home = ProcessInfo.processInfo.environment["HOME"],
                  home.hasPrefix("/tmp/mysterium-startup-"),
                  let settings = UserDefaults(suiteName: UUID().uuidString) else { exit(1) }
            var directory = URL(fileURLWithPath: home)
            if checkServer {
                directory.appendPathComponent("probe")
                guard mkdir(directory.path, 0o700) == 0 else { exit(1) }
            }
            delegate = Companion(home: directory, settings: settings)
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
    private(set) var about: NSWindow?
    @Published private(set) var destination = Destination.overview
    @Published private(set) var appearance = Appearance.system
    @Published private(set) var copyFeedback: String?
    private var feedbackTask: Task<Void, Never>?
    private let pasteboard: NSPasteboard
    @Published private(set) var failureHint: String?

    var connectionLabel: String {
        clients == 1 ? "1 connection" : "\(clients) connections"
    }

    static func info(_ root: URL, _ key: String) -> String? {
        Bundle(url: root.deletingLastPathComponent())?.object(forInfoDictionaryKey: key) as? String
    }

    static func version(_ root: URL) -> String { info(root, "MysteriumVersion") ?? "unknown" }

    func setAppearance(_ value: Appearance) {
        appearance = value
        settings.set(value.rawValue, forKey: "appearance")
        NSApp.appearance = value.native
    }

    static let dashboardSize = NSSize(width: 848, height: 560)
    @Published var selectedClient = ClientTarget.codex
    @Published var clientProject: URL?
    @Published var inspection: ClientSetup.Review?
    @Published var inspecting = false
    var inspectionID = UUID()

    func navigate(_ page: Destination) {
        guard !needsKeychain else { return }
        copyFeedback = nil
        destination = page
        refreshClient()
    }

    @objc func showClients() { navigate(.clients); showWindow() }
    @objc func showSettings() { navigate(.settings); showWindow() }
    @objc func showOverview() { navigate(.overview); showWindow() }
    @objc func showHelp() { navigate(.help); showWindow() }

    @objc func showAbout() {
        if about == nil {
            let panel = NSWindow(contentViewController: NSHostingController(rootView: About(root: root)))
            panel.title = "About Mysterium"
            panel.styleMask = [.titled, .closable]
            panel.isReleasedWhenClosed = false
            panel.isRestorable = false
            panel.setContentSize(panel.contentView!.fittingSize)
            panel.center()
            panel.delegate = self
            about = panel
        }
        #if !MENU_CHECK
        NSApp.activate(ignoringOtherApps: true)
        #endif
        about?.makeKeyAndOrderFront(nil)
    }

    let root: URL
    let home: URL
    @Published var reviewingClient = false

    init(root: URL = Bundle.main.bundleURL.appendingPathComponent("Contents"),
         home: URL = FileManager.default.homeDirectoryForCurrentUser,
         settings: UserDefaults = .standard, pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
        self.settings = settings
        self.root = root
        self.home = home
        super.init()
    }
    private let supervisor = ServerSupervisor()
    #if MENU_CHECK
    var checkedSupervisor: ServerSupervisor { supervisor }
    #endif
    private var eventBuffer = Data()
    @Published private(set) var hasWorker = false
    private var instance: ApplicationInstance?
    private(set) var window: NSWindow?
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
    var changingServer: Bool { hasWorker && !running }
    var canChangeServer: Bool { !needsKeychain && !busy && !changingServer }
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

    func claimInstance() -> Bool {
        if instance != nil { return true }
        do {
            instance = try claimMenu(home: home) { [weak self] in self?.showWindow() }
            return instance != nil
        } catch {
            _ = alert("Couldn’t open Mysterium", "Check permissions on ~/.config/mysterium/desktop and try again.")
            return false
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if Self.checkServer {
            // The installed smoke test has a newly created, empty home, no UI
            // actions, HTTP or Keychain, and no externally supplied startup data.
            let key = Data((0..<32).map { _ in UInt8.random(in: 0...255) })
            launchWorker(["key": key.base64EncodedString(), "idleMinutes": idleMinutes])
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { exit(1) }
            return
        }
        appearance = Appearance(rawValue: settings.string(forKey: "appearance") ?? "") ?? .system
        if appearance != .system { NSApp.appearance = appearance.native }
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
        guard !Self.checkServer else { return }
        if window == nil {
            let welcome = !settings.bool(forKey: "didExplainKeychain")
            let dashboard = Dashboard(companion: self, welcome: welcome)
            let host = NSHostingController(rootView: dashboard)
            let panel = CompanionWindow(contentViewController: host)
            panel.owner = self
            panel.title = welcome ? "Welcome to Mysterium" : "Mysterium"
            panel.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            panel.isReleasedWhenClosed = false
            panel.isRestorable = false
            panel.collectionBehavior = [.moveToActiveSpace]
            panel.delegate = self
            // Center the complete view before AppKit's first layout pass.
            panel.setContentSize(needsKeychain ? NSSize(width: 492, height: 318) : Self.dashboardSize)
            panel.center()
            window = panel
        }
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        #if !MENU_CHECK
        NSApp.activate(ignoringOtherApps: true)
        #endif
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }
        if closing === about { about = nil }
        if closing === window {
            window = nil
            navigate(.overview)
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        restarting = false
        supervisor.stop()
    }

    func alert(_ title: String, _ message: String, confirm: String? = nil, preview: NSView? = nil) -> Bool {
        let dialog = NSAlert()
        dialog.icon = NSImage(contentsOf: root.appendingPathComponent("Resources/Mysterium.icns"))
        dialog.messageText = title
        dialog.informativeText = message
        dialog.addButton(withTitle: confirm ?? "OK")
        if let confirm {
            dialog.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
            if ["Remove", "Replace", "Sign Out", "Stop Server"].contains(confirm) {
                dialog.buttons[0].hasDestructiveAction = true
                dialog.buttons[0].keyEquivalent = ""
                dialog.window.defaultButtonCell = nil
            }
        }
        dialog.accessoryView = preview
        #if MENU_CHECK
        MenuCheck.inspectAlert?(dialog)
        return MenuCheck.respond(title, message, confirm)
        #else
        NSApp.activate(ignoringOtherApps: true)
        return dialog.runModal() == .alertFirstButtonReturn
        #endif
    }

    private func explainKeychain() {
        destination = .overview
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
        guard !hasWorker else { return }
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
        if needsKeychain, let panel = window, panel.contentLayoutRect.width == 492 {
            panel.setContentSize(Self.dashboardSize)
            panel.center()
        }
        needsKeychain = false
        settings.set(true, forKey: "didExplainKeychain")
        launchWorker(config)
    }

    private func launchWorker(_ config: [String: Any]) {
        guard var startup = try? JSONSerialization.data(withJSONObject: config) else {
            state = "Start failed"
            return
        }
        startup.append(10)
        let resources = root.appendingPathComponent("Resources")
        eventBuffer.removeAll()
        supervisor.onChange = { [weak self] state in self?.workerChanged(state) }
        supervisor.onOutput = { [weak self] id, data in
            guard let self, self.supervisor.generation == id else { return }
            self.eventBuffer.append(data)
            while let end = self.eventBuffer.firstIndex(of: 10) {
                let line = String(decoding: self.eventBuffer[..<end], as: UTF8.self)
                self.eventBuffer.removeSubrange(...end)
                self.receive(line)
            }
            if self.eventBuffer.count > 4096 { self.supervisor.stop() }
        }
        supervisor.start(executable: root.appendingPathComponent("MacOS/node"),
                         arguments: [resources.appendingPathComponent("dist/desktop/main.js").path],
                         directory: resources,
                         environment: [
                            "HOME": home.path, "TMPDIR": NSTemporaryDirectory(),
                            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                            "PLAYWRIGHT_BROWSERS_PATH": resources.appendingPathComponent("browsers").path
                         ], ready: Data("ready\n".utf8), startup: startup)
    }

    private func workerChanged(_ next: ServerSupervisor.State) {
        switch next {
        case .starting:
            failureHint = nil
            hasWorker = true
            state = "Starting…"
        case .ready:
            receive("ready")
        case .stopping, .failing:
            state = "Stopping…"
            running = false
        case .stopped, .failed:
            if Self.checkServer { exit(next == .stopped ? 0 : 1) }
            hasWorker = false
            running = false
            hasSavedSession = false
            active = false
            clients = 0
            session = .unchecked
            if next == .stopped {
                state = "Stopped"
                failureHint = nil
            } else {
                switch supervisor.failure {
                case .launch, .configuration:
                    state = "Start failed"
                    failureHint = "Check the app installation and folder permissions, then start the server again."
                case .timeout:
                    state = "Start timed out"
                    failureHint = "Try starting the server again. If it keeps timing out, quit and reopen Mysterium."
                case .control, .readiness:
                    state = "Server unavailable"
                    failureHint = "Restart the server and reconnect your AI clients."
                default:
                    state = state == "Running" ? "Server interrupted" : "Start failed"
                    failureHint = http ? "Check that the local port is available in Settings, then restart the server." :
                        "Check folder permissions and restart the server. Reconnect your AI clients afterward."
                }
            }
            if restarting { restarting = false; start() }
        }
    }

    private func checked(_ result: SessionStatus) {
        lastCheck = result
        hasSavedSession = true
        session = result
    }

    func receive(_ event: String) {
        if Self.checkServer && event == "missing", running, let pid = supervisor.pid {
            print("Ready \(pid)")
            fflush(stdout)
            DispatchQueue.global().async {
                _ = readLine()
                DispatchQueue.main.async { self.stop() }
            }
        }
        let previousSession = session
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
            if event.hasPrefix("clients "), let count = Int(event.dropFirst(8)), count >= 0 { clients = count }
        }
        if previousSession != session {
            if window?.isVisible == true, let window {
                NSAccessibility.post(element: window, notification: .announcementRequested,
                                     userInfo: [.announcement: session.rawValue, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
            }
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector? = nil, _ enabled: Bool = true) {
            let row = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            if action == #selector(quit) { row.keyEquivalent = "q" }
            row.target = self
            row.isEnabled = action != nil && enabled
        }
        add("Show Mysterium", #selector(showOverview))
        menu.addItem(.separator())
        add("Server · " + state)
        if needsKeychain {
            menu.addItem(.separator())
            add("About Mysterium", #selector(showAbout))
            add("Quit Mysterium", #selector(quit))
            return
        }
        if running {
            add("AI Clients · " + connectionLabel)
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
        add("Settings…", #selector(showSettings))
        menu.items.last?.keyEquivalent = ","
        add("AI Clients…", #selector(showClients))
        add("Help", #selector(showHelp))
        let quick = NSMenu()
        quick.autoenablesItems = false
        func shortcut(_ title: String, _ action: Selector, _ enabled: Bool = true) {
            let row = quick.addItem(withTitle: title, action: action, keyEquivalent: "")
            row.target = self
            row.isEnabled = enabled
        }
        shortcut("Copy Codex / ChatGPT Configuration", #selector(codex))
        shortcut("Copy Claude Desktop Configuration", #selector(claude))
        quick.addItem(.separator())
        shortcut("Streamable HTTP", #selector(toggleHTTP), canChangeServer)
        quick.items.last?.state = http ? .on : .off
        if http {
            shortcut("Copy HTTP URL · \(port)", #selector(copyURL))
            shortcut("Copy Bearer Token", #selector(copyToken))
            shortcut("Rotate Bearer Token…", #selector(rotate), canChangeServer)
            shortcut("Change Port…", #selector(changePort), canChangeServer)
        }
        quick.addItem(.separator())
        shortcut("Show in Dock", #selector(toggleDock))
        quick.items.last?.state = showInDock ? .on : .off
        menu.addItem(withTitle: "Quick Actions", action: nil, keyEquivalent: "").submenu = quick
        menu.addItem(.separator())
        if !hasWorker { add("Start Server", #selector(start)) }
        else { add("Stop Server", #selector(requestStop), canChangeServer) }
        menu.addItem(.separator())
        add("About Mysterium", #selector(showAbout))
        add("Quit Mysterium", #selector(quit))
    }

    @discardableResult
    private func send(_ command: String) -> Bool {
        guard let id = supervisor.generation else { return false }
        return supervisor.send(Data((command + "\n").utf8), generation: id)
    }
    @objc func login() {
        if signing && running { send("finish"); return }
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
    // Explicit stops ask first. Internal restarts and shutdown already have
    // their own sequencing and must never wait on a modal confirmation.
    @objc func requestStop() {
        guard running, canChangeServer, let generation = supervisor.generation else { return }
        guard alert("Stop the server?", "This disconnects your AI clients and closes their browsers. Your saved sign-in stays on this Mac.",
                    confirm: "Stop Server"), supervisor.generation == generation else { return }
        stop()
    }

    @objc func stop() { if canChangeServer { supervisor.stop() } }
    @objc func quit() { NSApp.terminate(nil) }
    private func restart() {
        if !hasWorker { start() }
        else { restarting = true; stop() }
    }
    @objc func toggleHTTP() {
        guard canChangeServer else { return }
        http.toggle()
        settings.set(http, forKey: "http")
        restart()
    }
    @objc func changePort() {
        guard canChangeServer else { return }
        let dialog = NSAlert()
        dialog.messageText = "Local HTTP port"
        dialog.informativeText = "Choose a port from 1024 to 65535. Changing it restarts the server."
        let field = NSTextField(string: String(port))
        field.frame.size = NSSize(width: 180, height: 24)
        dialog.accessoryView = field
        dialog.addButton(withTitle: "Save")
        dialog.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        dialog.window.initialFirstResponder = field
        while dialog.runModal() == .alertFirstButtonReturn {
            if let value = Self.validPort(field.stringValue) {
                if value != port { setPort(value) }
                return
            }
            dialog.messageText = "Enter a port from 1024 to 65535"
            field.selectText(nil)
        }
    }

    static func validPort(_ text: String) -> Int? {
        guard let value = Int(text), (1024...65535).contains(value) else { return nil }
        return value
    }

    func setPort(_ value: Int) {
        guard canChangeServer, (1024...65535).contains(value) else { return }
        port = value
        settings.set(value, forKey: "port")
        restart()
    }

    @discardableResult
    private func copy(_ text: String, secret: Bool = false) -> Bool {
        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else {
            _ = alert("Couldn’t copy", "Check clipboard access and try again.")
            return false
        }
        feedbackTask?.cancel()
        copyFeedback = secret ? "Token copied. Cleared in one minute if unchanged." : "Copied to clipboard."
        feedbackTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { self?.copyFeedback = nil }
        }
        return true
    }
    func copyConfiguration(_ value: String) -> Bool { copy(value) }

    var appPath: String { root.deletingLastPathComponent().path }
    var relay: URL { root.appendingPathComponent("MacOS/mysterium") }
    func registration() throws -> ServerRegistration {
        try ServerRegistration(command: relay.path, args: [])
    }

    private func copyRegistration(_ client: ClientTarget) {
        guard let text = snippet(for: client) else {
            _ = alert("Couldn’t copy settings", "Check the app’s installation path.")
            return
        }
        copy(text)
    }

    @objc func codex() { copyRegistration(.codex) }
    @objc func claude() { copyRegistration(.desktop) }
    var httpURL: String { "http://127.0.0.1:\(port)/mcp" }
    @objc func copyURL() { copy(httpURL) }

    func clearToken(revision: Int) {
        if pasteboard.changeCount == revision { pasteboard.clearContents() }
    }
    @objc func copyToken() {
        do {
            guard copy(try Keychain.secret("http-token"), secret: true) else { return }
            let revision = pasteboard.changeCount
            DispatchQueue.main.asyncAfter(deadline: .now() + 60) { self.clearToken(revision: revision) }
        }
        catch { _ = alert("Token unavailable", "Check Keychain access.") }
    }
    @objc func rotate() {
        guard canChangeServer else { return }
        if alert("Replace the HTTP token?", "The server will restart. Update your HTTP clients with the new token.", confirm: "Replace") {
            do { _ = try Keychain.secret("http-token", rotate: true); restart() }
            catch { _ = alert("Couldn’t rotate token", "Check Keychain access.") }
        }
    }
}


// Menu bar apps have no main menu to dispatch these equivalents. Keep them
// local to the dashboard, including when the sidebar collapses into a menu.
final class CompanionWindow: NSWindow {
    weak var owner: Companion?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let owner, attachedSheet == nil, NSApp.modalWindow == nil else {
            return super.performKeyEquivalent(with: event)
        }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if flags == .command && event.charactersIgnoringModifiers == "w" {
            performClose(nil)
            return true
        }
        if !owner.needsKeychain {
            if flags.isEmpty && event.keyCode == 53 && owner.destination != .overview {
                owner.navigate(.overview)
                return true
            }
            if flags == .command, let key = event.charactersIgnoringModifiers {
                if key == "," { owner.navigate(.settings); return true }
                if let index = Int(key), (1...Destination.allCases.count).contains(index) {
                    owner.navigate(Destination.allCases[index - 1])
                    return true
                }
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}
