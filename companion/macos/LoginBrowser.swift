import Foundation
import Security

enum LoginBrowser: String {
    case system = "login-chrome"
    case user = "login-user-chrome"

    // Never pass the user's usual profile or attach to a running browser.
    // Only offer an external binary if it is Google's signed stable Chrome.
    static func installedChrome(home: URL, trusted: (URL) -> Bool = isGoogleChrome) -> LoginBrowser? {
        for (browser, directory) in [(LoginBrowser.system, URL(fileURLWithPath: "/Applications")),
                                     (.user, home.appendingPathComponent("Applications"))] {
            let app = directory.appendingPathComponent("Google Chrome.app")
            if trusted(app) { return browser }
        }
        return nil
    }

    private static func isGoogleChrome(_ url: URL) -> Bool {
        let executable = url.appendingPathComponent("Contents/MacOS/Google Chrome")
        guard FileManager.default.isExecutableFile(atPath: executable.path) else { return false }
        let flags = SecCSFlags()
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let rule = #"anchor apple generic and identifier "com.google.Chrome" and certificate leaf[subject.OU] = "EQHXZ8M8AV""#
        guard SecStaticCodeCreateWithPath(executable as CFURL, flags, &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(rule as CFString, flags, &requirement) == errSecSuccess,
              let requirement else { return false }
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }
}
