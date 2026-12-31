import AppKit

#if !MENU_CHECK
@main
#endif
@MainActor
final class Companion: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static func main() {
        let app = NSApplication.shared
        let delegate = Companion()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    var menuIcon: NSImage? { item.button?.image }
    private let settings = UserDefaults.standard
    private let root: URL
    private let home: URL

    init(root: URL = Bundle.main.bundleURL.appendingPathComponent("Contents"),
         home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.root = root
        self.home = home
        super.init()
    }
    private var worker: Process?
    private var input: FileHandle?
    private var lock: FileHandle?
    private var restarting = false
    private var state = "Stopped"
    private var session = "Session unchecked"
    private var running = false
    private var busy = false
    private var signing = false
    private var clients = 0
    private var active = false
    private var http: Bool { settings.bool(forKey: "http") }
    private var port: Int { settings.integer(forKey: "port") }

    func applicationDidFinishLaunching(_ notification: Notification) {
        settings.register(defaults: ["port": 47831])
        let mark = NSImage(contentsOf: root.appendingPathComponent("Resources/Menu.svg"))
        mark?.isTemplate = true
        mark?.accessibilityDescription = "Mysterium"
        item.button?.image = mark ?? NSImage(systemSymbolName: "book.closed", accessibilityDescription: "Mysterium")
        if settings.bool(forKey: "showInDock") { NSApp.setActivationPolicy(.regular) }
        item.button?.toolTip = "Mysterium"
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        signal(SIGPIPE, SIG_IGN)
        start()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { item.button?.performClick(nil) }
        return true
    }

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

    private func claimLock() throws {
        if lock != nil { return }
        let directory = home.appendingPathComponent(".config/mysterium/desktop")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let fd = open(directory.appendingPathComponent("app.lock").path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw CocoaError(.fileWriteFileExists) }
        lock = handle
    }

    @objc private func start() {
        guard worker == nil else { return }
        do {
            try claimLock()
            var config: [String: Any] = ["key": try Keychain.secret("session-key")]
            if http { config["http"] = ["port": port, "token": try Keychain.secret("http-token")] }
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
            _ = alert("Couldn’t start Mysterium", "Check Keychain access, folder permissions and whether another copy is running.")
        }
    }

    private func stopped(_ process: Process) {
        guard process === worker else { return }
        worker = nil
        input = nil
        running = false
        busy = false
        signing = false
        active = false
        clients = 0
        session = "Session unchecked"
        state = process.terminationStatus == 0 ? "Stopped" : "Start failed · check port and permissions"
        if restarting { restarting = false; start() }
    }

    private func receive(_ event: String) {
        switch event {
        case "ready": running = true; state = "Running"
        case "active": active = true
        case "idle": active = false
        case "opening": busy = true; session = "Opening browser…"
        case "signing": signing = true; session = "Waiting for browser sign-in"
        case "checking": signing = false; busy = true; session = "Checking session…"
        case "saved": session = "Session saved"
        case "missing": session = "Sign-in required"
        case "verified": busy = false; signing = false; session = "Session verified"
        case "failed", "forgetFailed":
            busy = false; signing = false
            session = event == "failed" ? "Verification failed · sign in again" : "Couldn’t remove session"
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
        add("Mysterium · " + state)
        if running {
            add("\(clients) clients · Browser " + (active ? "active" : "idle"))
            add(session)
            menu.addItem(.separator())
            add(signing ? "Finish Sign-In" : "Sign In to D&D Beyond…", #selector(login), signing || !busy)
            add("Verify Session", #selector(verify), !busy)
            add("Forget Session…", #selector(forget), !busy)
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
        add("Show in Dock", #selector(toggleDock))
        menu.items.last?.state = settings.bool(forKey: "showInDock") ? .on : .off
        if worker == nil { add("Start Server", #selector(start)) }
        else { add("Stop Server", #selector(stop)) }
        add("Quit Mysterium", #selector(quit))
    }

    private func send(_ command: String) {
        do { try input?.write(contentsOf: Data((command + "\n").utf8)) }
        catch { state = "Connection lost" }
    }
    @objc private func login() {
        if signing {
            send("finish")
        } else if alert("Sign in to D&D Beyond", "Use the browser window that opens. Once signed in, choose Finish Sign-In from this menu within five minutes. A successful sign-in disconnects existing MCP clients.", confirm: "Open Browser") {
            send("login")
        }
    }
    @objc private func verify() { send("verify") }
    @objc private func forget() {
        if alert("Forget this Mac’s session?", "Disconnects clients and removes the saved session. Your D&D Beyond login elsewhere is unaffected.", confirm: "Forget") { send("forget") }
    }
    @objc private func toggleDock() {
        let show = !settings.bool(forKey: "showInDock")
        if NSApp.setActivationPolicy(show ? .regular : .accessory) {
            settings.set(show, forKey: "showInDock")
        }
    }
    @objc private func stop() { try? input?.close() }
    @objc private func quit() { NSApp.terminate(nil) }
    private func restart() {
        if worker == nil { start() }
        else { restarting = true; stop() }
    }
    @objc private func toggleHTTP() {
        settings.set(!http, forKey: "http")
        restart()
    }
    @objc private func changePort() {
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
        settings.set(value, forKey: "port")
        restart()
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    private var command: String {
        let path = root.appendingPathComponent("MacOS/mysterium").path
        return String(decoding: try! JSONEncoder().encode(path), as: UTF8.self).replacingOccurrences(of: "\\/", with: "/")
    }
    @objc private func codex() { copy("[mcp_servers.mysterium]\ncommand = \(command)\n") }
    @objc private func claude() { copy("{\"mcpServers\":{\"mysterium\":{\"command\":\(command),\"args\":[]}}}") }
    @objc private func copyURL() { copy("http://127.0.0.1:\(port)/mcp") }
    @objc private func copyToken() {
        do {
            copy(try Keychain.secret("http-token"))
            let revision = NSPasteboard.general.changeCount
            DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
                if NSPasteboard.general.changeCount == revision { NSPasteboard.general.clearContents() }
            }
        }
        catch { _ = alert("Token unavailable", "Check Keychain access.") }
    }
    @objc private func rotate() {
        if alert("Replace the HTTP token?", "The server will restart. Update your HTTP clients with the new token.", confirm: "Replace") {
            do { _ = try Keychain.secret("http-token", rotate: true); restart() }
            catch { _ = alert("Couldn’t rotate token", "Check Keychain access.") }
        }
    }
}
