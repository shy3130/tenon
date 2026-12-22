// SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
import Foundation

/// Only supports the default per-user .zshrc. Never source it or change a symlink.
public struct TerminalProfile: Sendable {
    public enum Status: Equatable, Sendable {
        case linked, available, manual
    }
    private let home: URL
    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) { self.home = home }
    private var profile: URL { home.appending(path: ".zshrc") }
    private let marker = "# >>> Tenon >>>"
    private let block = """

    # >>> Tenon >>>
    if [[ -o interactive && -r "$HOME/Applications/Tenon.app/Contents/Resources/tenon.zsh" ]]; then
        source "$HOME/Applications/Tenon.app/Contents/Resources/tenon.zsh"
    fi
    # <<< Tenon <<<

    """

    private func current() throws -> Data {
        var attrs = stat()
        if lstat(profile.path, &attrs) != 0 {
            if errno == ENOENT { return Data() }
            throw CocoaError(.fileReadNoPermission)
        }
        guard (attrs.st_mode & S_IFMT) == S_IFREG, attrs.st_nlink == 1, attrs.st_uid == getuid(),
              attrs.st_size < 2_000_000 else { throw CocoaError(.fileReadNoPermission) }
        return try Data(contentsOf: profile)
    }

    public func status() -> Status {
        guard let bytes = try? current(), let text = String(data: bytes, encoding: .utf8) else { return .manual }
        if text.contains(block) { return .linked }
        if text.contains(marker) || text.contains("tenon.zsh") { return .manual }
        return .available
    }

    @discardableResult public func install() throws -> URL? {
        let resource = home.appending(path: "Applications/Tenon.app/Contents/Resources/tenon.zsh")
        guard FileManager.default.isReadableFile(atPath: resource.path) else { throw CocoaError(.fileNoSuchFile) }
        let old = try current()
        let state = status()
        if state == .linked { return nil }
        guard state == .available else { throw CocoaError(.fileWriteNoPermission) }
        let backup = home.appending(path: ".zshrc.tenon-backup-\(Int(Date().timeIntervalSince1970))")
        let backupFD = open(backup.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard backupFD >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        let copy = FileHandle(fileDescriptor: backupFD, closeOnDealloc: true)
        try copy.write(contentsOf: old)
        try copy.synchronize()
        try copy.close()
        guard try Data(contentsOf: backup) == old else { throw CocoaError(.fileWriteUnknown) }

        let fd = open(profile.path, O_WRONLY | O_APPEND | O_NOFOLLOW | O_CREAT | O_NONBLOCK, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var attrs = stat()
        guard flock(fd, LOCK_EX | LOCK_NB) == 0, fstat(fd, &attrs) == 0,
              (attrs.st_mode & S_IFMT) == S_IFREG, attrs.st_nlink == 1, attrs.st_uid == getuid(),
              try current() == old else { throw CocoaError(.fileWriteNoPermission) }
        try handle.write(contentsOf: Data(block.utf8))
        try handle.synchronize()
        try handle.close()
        guard try current() == old + Data(block.utf8) else { throw CocoaError(.fileWriteUnknown) }
        return backup
    }
}
