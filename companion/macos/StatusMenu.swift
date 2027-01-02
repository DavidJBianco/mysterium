import AppKit
import SwiftUI
import Combine

struct StatusCommand: Identifiable, Equatable {
    enum ID: Hashable {
        case show, settings, clients, quick, help, about, quit, back
        case login, finish, verify, signOut, start, stop, dock
        case codex, claude, http, url, token, rotate, port
    }
    let id: ID
    let title: String
    let symbol: String
    var enabled = true
    var checked: Bool?
    var shortcut = ""
    var urgent = false
    var divider = false

    init(_ id: ID, _ title: String, _ symbol: String, enabled: Bool = true,
         checked: Bool? = nil, shortcut: String = "", urgent: Bool = false, divider: Bool = false) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.enabled = enabled
        self.checked = checked
        self.shortcut = shortcut
        self.urgent = urgent
        self.divider = divider
    }
}

extension SessionStatus {
    var menuLabel: String {
        switch self {
        case .unchecked: return "Not checked"
        case .missing: return "Sign-in required"
        case .opening: return "Opening…"
        case .signing: return "Signing in…"
        case .checking: return "Checking…"
        case .saved: return "Saved"
        case .verified: return "Verified"
        case .expired: return "Session expired"
        case .unavailable: return "Unable to verify"
        case .failed: return "Verification failed"
        case .signingOut: return "Signing out…"
        case .signOutFailed: return "Sign-out failed"
        }
    }
}

struct StatusPage: Equatable {
    let quick: Bool
    let server: String
    let ready: Bool
    let failed: Bool
    let service: String
    let verified: Bool
    let attention: Bool
    let clients: String
    var commands: [StatusCommand] = []

    subscript(id: StatusCommand.ID) -> StatusCommand? { commands.first { $0.id == id } }

    @MainActor init(_ app: Companion, quick: Bool) {
        self.quick = quick && !app.needsKeychain
        ready = app.running
        failed = app.failureHint != nil || app.needsKeychain
        server = app.needsKeychain ? "Setup required" : ready ? "Server running" :
            app.state == "Stopped" ? "Server stopped" : app.state
        service = app.needsKeychain ? "Setup required" : ready ? app.session.menuLabel : "Not checked"
        clients = ready ? app.connectionLabel : server == "Server stopped" ? "Server stopped" : "Unavailable"
        verified = ready && app.session == .verified
        attention = ready && (app.session.offersSignIn || app.session == .unavailable || app.session == .signOutFailed)
        let change = app.canChangeServer
        let retry = app.session == .unavailable
        if self.quick {
            commands.append(.init(.back, "Quick Actions", "chevron.left"))
            if ready && app.hasSavedSession {
                commands.append(.init(.verify, retry ? "Retry Verification" : "Verify Session", "arrow.clockwise",
                                      enabled: !app.busy, divider: true))
                commands.append(.init(.signOut, "Sign Out…", "rectangle.portrait.and.arrow.right", enabled: !app.busy))
            }
            commands.append(.init(.codex, "Copy Codex Settings", "doc.on.doc", divider: true))
            commands.append(.init(.claude, "Copy Claude Desktop Settings", "doc.on.doc"))
            commands.append(.init(.http, "Streamable HTTP", "network", enabled: change, checked: app.http, divider: true))
            if app.http {
                commands.append(.init(.url, "Copy HTTP URL · \(app.port)", "link"))
                commands.append(.init(.token, "Copy Bearer Token", "key"))
                commands.append(.init(.rotate, "Rotate Bearer Token…", "arrow.triangle.2.circlepath", enabled: change))
                commands.append(.init(.port, "Change Port…", "number", enabled: change))
            }
            commands.append(.init(.dock, "Show in Dock", "dock.rectangle", checked: app.showInDock, divider: true))
            commands.append(app.hasWorker
                ? .init(.stop, "Stop Server…", "stop.circle", enabled: change && ready)
                : .init(.start, "Start Server", "play.circle", enabled: change))
            return
        }
        if ready {
            if app.session.offersSignIn {
                commands.append(.init(.login, "Sign In to D&D Beyond…", "person.crop.circle", urgent: true))
            } else if app.signing {
                commands.append(.init(.finish, "Finish Sign-In", "person.crop.circle", urgent: true))
            } else if retry {
                commands.append(.init(.verify, "Retry Verification", "arrow.clockwise", urgent: true))
            }
        } else if !app.hasWorker && !app.needsKeychain && failed {
            commands.append(.init(.start, "Start Server", "play.circle", urgent: true))
        }
        commands.append(.init(.show, "Show Mysterium", "macwindow", divider: true))
        if !app.needsKeychain {
            commands.append(.init(.settings, "Settings…", "gearshape", shortcut: "⌘,"))
            commands.append(.init(.clients, "AI Clients…", "bubble.left.and.bubble.right"))
            commands.append(.init(.quick, "Quick Actions", "bolt"))
            commands.append(.init(.help, "Help", "questionmark.circle"))
        }
        commands.append(.init(.about, "About Mysterium", "info.circle", divider: true))
        commands.append(.init(.quit, "Quit Mysterium", "power", shortcut: "⌘Q"))
    }
}

private final class MenuPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    weak var controller: StatusMenu?
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        controller?.handle(event) == true || super.performKeyEquivalent(with: event)
    }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, controller?.handle(event) == true { return }
        super.sendEvent(event)
    }
}

@MainActor
final class StatusMenu: NSObject, ObservableObject, NSWindowDelegate {
    typealias ID = StatusCommand.ID
    private unowned let app: Companion
    private weak var button: NSStatusBarButton?
    private var subscription: AnyCancellable?
    private var monitors: [Any] = []
    private(set) var panel: NSPanel?
    private(set) var page: StatusPage
    @Published var selection: ID?
    let icon: NSImage

    init(app: Companion, button: NSStatusBarButton) {
        self.app = app
        self.button = button
        self.page = StatusPage(app, quick: false)
        icon = NSImage(contentsOf: app.root.appendingPathComponent("Resources/Mysterium.icns")) ?? NSApp.applicationIconImage
        super.init()
        button.target = self
        button.action = #selector(toggle)
        button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        button.setAccessibilityLabel("Mysterium")
        button.setAccessibilityHelp("Show server and account status and commands")
    }

    @objc func toggle() {
        if panel != nil { dismiss(); return }
        guard NSApp.modalWindow == nil, let button, button.window != nil else { return }
        page = StatusPage(app, quick: false)
        selection = nil
        let popup = MenuPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
        popup.title = "Mysterium Menu"
        popup.controller = self
        popup.delegate = self
        popup.isReleasedWhenClosed = false
        popup.level = .popUpMenu
        popup.collectionBehavior = [.transient, .moveToActiveSpace, .fullScreenAuxiliary]
        popup.isOpaque = false
        popup.backgroundColor = .clear
        popup.hasShadow = true
        popup.hidesOnDeactivate = false
        panel = popup
        let host = NSHostingController(rootView: StatusMenuView(menu: self, page: page))
        host.sizingOptions = []
        popup.contentViewController = host
        position()
        subscription = app.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.refresh() }
        }
        #if MENU_CHECK
        // Headless checks measure the real panel without displaying it or monitoring clicks.
        guard (MenuCheck.checkAccessibility || MenuCheck.preview), CommandLine.arguments[2] == "first" else { return }
        #endif
        button.highlight(true)
        popup.makeKeyAndOrderFront(nil)
        installDismissalMonitors()
    }

    private func installDismissalMonitors() {
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            if let self, event.window !== self.panel, event.window !== self.button?.window { self.dismiss() }
            return event
        }) { monitors.append(local) }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            self?.dismiss()
        }) { monitors.append(global) }
    }

    private func position() {
        guard let panel, let button, let parent = button.window, let host = panel.contentViewController as? NSHostingController<StatusMenuView> else { return }
        let rect = parent.convertToScreen(button.convert(button.bounds, to: nil))
        let area = (parent.screen ?? NSScreen.main)?.visibleFrame ?? parent.frame
        host.rootView = StatusMenuView(menu: self, page: page)
        let size = host.sizeThatFits(in: NSSize(width: 284, height: area.height))
        let x = min(max(area.minX + 4, rect.midX - size.width / 2), area.maxX - size.width - 4)
        let y = min(rect.minY - 4, area.maxY - 4) - size.height
        panel.setFrame(NSRect(origin: NSPoint(x: x.rounded(), y: max(area.minY, y.rounded())), size: size), display: true)
        panel.invalidateShadow()
    }

    func windowDidResignKey(_ notification: Notification) { dismiss() }

    func dismiss() {
        guard let popup = panel else { return }
        panel = nil
        subscription = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        popup.delegate = nil
        popup.orderOut(nil)
        button?.highlight(false)
        selection = nil
    }

    private func refresh(quick: Bool? = nil) {
        guard panel != nil else { return }
        let next = StatusPage(app, quick: quick ?? page.quick)
        guard next != page else { return }
        page = next
        if let selection, next[selection]?.enabled != true { self.selection = nil }
        position()
    }

    func handle(_ event: NSEvent) -> Bool {
        guard let panel, event.type == .keyDown else { return false }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags == .command {
            switch event.charactersIgnoringModifiers {
            case ",": if !app.needsKeychain { dismiss(); app.showSettings() }
            case "q": dismiss(); app.quit()
            default: return false
            }
            return true
        }
        guard flags.isEmpty || (flags == .shift && event.keyCode == 48) else { return false }
        let items = page.commands.filter(\.enabled).map(\.id)
        let index = selection.flatMap { items.firstIndex(of: $0) }
        switch event.keyCode {
        case 53 where page.quick: refresh(quick: false); selection = .quick
        case 53: dismiss()
        case 123 where page.quick: refresh(quick: false); selection = .quick
        case 124 where selection == .quick: if let quick = page[.quick] { activate(quick) }
        case 125, 126, 48:
            let up = event.keyCode == 126 || flags == .shift
            let next = (index ?? (up ? 0 : -1)) + (up ? -1 : 1)
            selection = items[(next + items.count) % items.count]
            if let selection, let command = page[selection] {
                NSAccessibility.post(element: panel, notification: .announcementRequested,
                    userInfo: [.announcement: command.title, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
            }
        case 36, 49, 76:
            if let selection, let row = page[selection] { activate(row) }
        default: return false
        }
        return true
    }

    private func itemsForQuick() -> ID? { page.commands.first { $0.enabled && $0.id != .back }?.id }

    func activate(_ row: StatusCommand) {
        // A worker event may already have invalidated a visible action.
        guard panel != nil, row.enabled, StatusPage(app, quick: page.quick)[row.id] == row else {
            refresh()
            return
        }
        if row.id == .quick { refresh(quick: true); selection = itemsForQuick(); return }
        if row.id == .back { refresh(quick: false); selection = .quick; return }
        dismiss()
        switch row.id {
        case .show: app.showOverview()
        case .settings: app.showSettings()
        case .clients: app.showClients()
        case .help: app.showHelp()
        case .about: app.showAbout()
        case .quit: app.quit()
        case .login, .finish: app.login()
        case .verify: app.verify()
        case .signOut: app.signOut()
        case .codex: app.codex()
        case .claude: app.claude()
        case .http: app.toggleHTTP()
        case .url: app.copyURL()
        case .token: app.copyToken()
        case .rotate: app.rotate()
        case .port: app.changePort()
        case .dock: app.toggleDock()
        case .start: app.start()
        case .stop: app.requestStop()
        case .quick, .back: break
        }
    }
}

private struct StatusMenuView: View {
    @ObservedObject var menu: StatusMenu
    @Environment(\.colorScheme) private var scheme
    private var dark: Bool { scheme == .dark }
    let page: StatusPage
    private var accent: Color {
        dark ? Color(red: 0.8, green: 0.69, blue: 1) : Color(red: 0.37, green: 0.18, blue: 0.62)
    }
    private var secondary: Color { Color(white: dark ? 0.8 : 0.35) }
    private var warning: Color { dark ? .orange : Color(red: 0.66, green: 0.33, blue: 0) }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 13, weight: .medium)).frame(width: 19).accessibilityHidden(true)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(nsImage: menu.icon).resizable().frame(width: 46, height: 46).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Mysterium").font(.system(size: 20, weight: .bold, design: .serif)).foregroundStyle(accent)
                HStack(spacing: 4) {
                    Image(systemName: page.ready ? "checkmark.circle.fill" : page.failed ? "exclamationmark.circle.fill" : "circle")
                        .foregroundStyle(page.ready ? (dark ? Color.mint : Color(red: 0.03, green: 0.43, blue: 0.29)) :
                                            page.failed ? warning : secondary)
                        .accessibilityHidden(true)
                    Text(page.server)
                }.font(.system(size: 12, weight: .medium))
            }
            Spacer()
        }.padding(.horizontal, 7).padding(.vertical, 9)
            .background(accent.opacity(dark ? 0.12 : 0.075), in: RoundedRectangle(cornerRadius: 11))
            .padding(.bottom, 6)
            .accessibilityElement(children: .combine)
    }

    private func status(_ name: String, _ label: String, _ value: String, warn: Bool = false) -> some View {
        HStack(spacing: 9) {
            symbol(name).foregroundStyle(warn ? warning : accent)
            Text(label).fontWeight(.medium)
            Spacer(minLength: 1)
            Text(value).foregroundStyle(warn ? Color.primary : secondary)
        }.padding(.horizontal, 10).frame(minHeight: 25)
            .accessibilityElement(children: .ignore).accessibilityLabel(label).accessibilityValue(value)
    }

    private func command(_ row: StatusCommand) -> some View {
        let selected = menu.selection == row.id
        let normal = selected ? accent.opacity(dark ? 0.2 : 0.12) : Color.clear
        let urgent = Color(red: 0.36, green: 0.17, blue: 0.58)
        return Button { menu.activate(row) } label: {
            HStack(spacing: 9) {
                symbol(row.symbol).foregroundStyle(row.urgent ? Color.white : accent)
                Text(row.title).fontWeight(row.urgent || row.id == .back ? .semibold : .regular)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if row.id == .quick {
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                } else if row.checked == true {
                    Image(systemName: "checkmark").foregroundStyle(accent)
                } else if !row.shortcut.isEmpty {
                    Text(row.shortcut).foregroundStyle(secondary)
                }
            }.foregroundStyle(row.urgent ? Color.white : Color.primary)
                .padding(.horizontal, 10).padding(.vertical, 4).frame(minHeight: 29)
                .background(row.urgent ? urgent : normal, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(selected ? accent : .clear, lineWidth: 1.5))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!row.enabled)
            .onHover { inside in
                if inside && row.enabled { menu.selection = row.id }
                else if menu.selection == row.id { menu.selection = nil }
            }
            .accessibilityLabel(row.id == .back ? "Back to Mysterium menu" : row.title)
            .accessibilityValue(row.checked.map { $0 ? "On" : "Off" } ?? "")
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    var body: some View {
        VStack(spacing: 0) {
            if !page.quick {
                header
                status(page.attention ? "exclamationmark.circle" : page.verified ? "checkmark.circle" : "circle",
                       "D&D Beyond", page.service, warn: page.attention)
                status("desktopcomputer", "Client activity", page.clients)
            }
            ForEach(page.commands) { row in
                if row.divider { Divider().padding(.horizontal, 8).padding(.vertical, 5) }
                command(row)
            }
        }.font(.system(size: 13)).padding(8).frame(width: 284).fixedSize()
            .background(Color(white: dark ? 0.15 : 0.994), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.8))
    }
}
