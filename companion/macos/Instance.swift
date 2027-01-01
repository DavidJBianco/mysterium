import ArtificiumDesktop
import Foundation

// Old and new app copies must agree on the file and notification identity.
@MainActor
func claimMenu(home: URL, reopen: @escaping () -> Void) throws -> ApplicationInstance? {
    let parent = home.appendingPathComponent(".config/mysterium")
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])
    return try ApplicationInstance(file: parent.appendingPathComponent("desktop/app.lock"),
                                   namespace: "io.github.davidjbianco.Mysterium.reopen", reopen: reopen)
}
