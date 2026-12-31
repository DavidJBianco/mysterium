import AppKit

// Share the lock across installed and development copies. Only the owner
// creates an AppKit UI or starts a worker. The notification carries no data.
@MainActor
final class Instance: NSObject {
    private let file: FileHandle
    private let reopen: () -> Void

    init?(home: URL, reopen: @escaping () -> Void) throws {
        let directory = home.appendingPathComponent(".config/mysterium/desktop")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let fd = open(directory.appendingPathComponent("app.lock").path,
                      O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        self.reopen = reopen
        super.init()

        var info = stat()
        guard fstat(fd, &info) == 0 else { throw CocoaError(.fileReadUnknown) }
        let name = Notification.Name("io.github.davidjbianco.Mysterium.reopen.\(info.st_dev).\(info.st_ino)")
        let center = DistributedNotificationCenter.default()
        // Subscribe before locking so a near-simultaneous second launch can
        // request the window while the owner is still starting up.
        center.addObserver(self, selector: #selector(requestWindow), name: name, object: nil,
                           suspensionBehavior: .deliverImmediately)
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            let occupied = errno == EWOULDBLOCK
            center.removeObserver(self)
            guard occupied else { throw CocoaError(.fileLocking) }
            center.postNotificationName(name, object: nil, userInfo: nil, deliverImmediately: true)
            return nil
        }
    }

    @objc private func requestWindow(_ notification: Notification) { reopen() }
    deinit { DistributedNotificationCenter.default().removeObserver(self) }
}
