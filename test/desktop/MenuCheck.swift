import AppKit

// Link this test substitute instead of the production Keychain adapter.
enum Keychain {
    static func secret(_ account: String, rotate: Bool = false) throws -> String {
        Data(repeating: 7, count: 32).base64EncodedString()
    }
}

@main
struct MenuCheck {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let contents = URL(fileURLWithPath: CommandLine.arguments[1])
        let home = URL(fileURLWithPath: "/tmp").appendingPathComponent("myst-" + UUID().uuidString)
        let companion = Companion(root: contents, home: home)
        let menu = NSMenu()
        var stage = 0
        UserDefaults.standard.setVolatileDomain(["http": false, "showInDock": false], forName: UserDefaults.argumentDomain)
        app.delegate = companion
        let deadline = Date().addingTimeInterval(15)
        Task { @MainActor in
            while stage < 2 {
                try? await Task.sleep(for: .milliseconds(100))
                guard Date() < deadline else { fatalError("Companion lifecycle timed out at stage \(stage)") }
                companion.menuWillOpen(menu)
                let titles = menu.items.map(\.title)
                if stage == 0 && titles.contains("Sign-in required") {
                    precondition(titles.contains("0 clients · Browser idle"))
                    precondition(titles.contains("Sign In to D&D Beyond…"))
                    precondition(titles.contains("Streamable HTTP"))
                    precondition(menu.item(withTitle: "Show in Dock")?.state == .off)
                    precondition(companion.menuIcon?.isTemplate == true)
                    precondition(companion.menuIcon?.size == NSSize(width: 18, height: 18))
                    stage = 1
                    let stop = menu.item(withTitle: "Stop Server")!
                    app.sendAction(stop.action!, to: stop.target, from: stop)
                } else if stage == 1 && titles.contains("Start Server") {
                    stage = 2
                    app.stop(nil)
                    app.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [],
                        timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: false)
                }
            }
        }
        app.run()
        precondition(stage == 2)
        try? FileManager.default.removeItem(at: home)
    }
}
