// SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
import Foundation

public enum Feature: String, CaseIterable, Sendable {
    case enhanced, diskUtility, terminal, authentication, history

    public var title: String {
        switch self {
        case .enhanced: "增强保护模式"
        case .diskUtility: "磁盘工具防护"
        case .terminal: "终端防误操作"
        case .authentication: "Touch ID 验证"
        case .history: "危险操作记录"
        }
    }
}

public struct Protection: Equatable, Sendable {
    public static let domain = "local.shy.DiskAnchor"
    private var disabled: Set<Feature> = []

    public init(defaults: UserDefaults? = nil) {
        for feature in Feature.allCases {
            if defaults?.object(forKey: "protection." + feature.rawValue) as? Bool == false {
                disabled.insert(feature)
            }
        }
    }
    public func enabled(_ feature: Feature) -> Bool {
        !disabled.contains(.enhanced) && !disabled.contains(feature)
    }
    public mutating func set(_ feature: Feature, to value: Bool, defaults: UserDefaults) {
        if value { disabled.remove(feature) } else { disabled.insert(feature) }
        defaults.set(value, forKey: "protection." + feature.rawValue)
    }
}

public enum OperationKind: String, Codable, Sendable {
    case erase = "抹掉"
    case partition = "重新分区"
    case delete = "删除宗卷"
    case restore = "恢复"
    case write = "写入设备"
    case format = "格式化"
    case unmount = "卸载"
    case eject = "推出"
    case pause = "暂停保护"
    case disable = "关闭保护"
    case forget = "移除磁盘"
    case quit = "退出应用"
    case settings = "更改设置"
    case disconnect = "意外断开"
}

public struct GuardEvent: Identifiable, Codable, Equatable, Sendable {
    public enum Source: String, Codable, Sendable {
        case finder = "访达", utility = "磁盘工具", terminal = "终端", arbitration = "磁盘仲裁", app = "Tenon"
    }
    public enum Outcome: String, Codable, Sendable {
        case rejected = "已拦截", verified = "已确认", denied = "验证未通过", allowed = "已放行"
        case cancelRequested = "已请求取消", failed = "取消失败", cancelled = "已取消", detected = "已检测"
    }
    public let id: UUID
    public let date: Date
    public let source: Source
    public let operation: OperationKind
    public let target: String
    public let outcome: Outcome

    public init(_ source: Source, _ operation: OperationKind, _ target: String, _ outcome: Outcome) {
        id = UUID()
        date = Date()
        self.source = source
        self.operation = operation
        self.target = Self.safeLabel(target)
        self.outcome = outcome
    }

    public static func safeLabel(_ text: String) -> String {
        let filtered = text.unicodeScalars.lazy.filter {
            !CharacterSet.controlCharacters.contains($0) && !CharacterSet.newlines.contains($0)
                && $0.properties.generalCategory != .format
        }
        let result = String(String.UnicodeScalarView(filtered.prefix(128)))
        return result.isEmpty ? "未知目标" : result
    }
}

/// The app and shell helper can append simultaneously. Lock the directory, not the
/// replaced file. The log is private local history, not a tamper-proof audit trail.
public struct EventStore: Sendable {
    public static let capacity = 100
    let folder: URL
    public init(folder: URL = URL.applicationSupportDirectory.appending(path: "Tenon", directoryHint: .isDirectory)) {
        self.folder = folder
    }
    private var file: URL { folder.appending(path: "events.json") }

    private func locked<T>(_ body: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let descriptor = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        defer { close(descriptor) }
        var attrs = stat()
        guard fstat(descriptor, &attrs) == 0, attrs.st_uid == getuid(),
              attrs.st_mode & 0o077 == 0 else { throw CocoaError(.fileWriteNoPermission) }
        for _ in 0..<40 {
            if flock(descriptor, LOCK_EX | LOCK_NB) == 0 { return try body() }
            guard errno == EWOULDBLOCK else { break }
            usleep(2_000)
        }
        throw CocoaError(.fileLocking)
    }

    private func read() throws -> [GuardEvent] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        let attrs = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard attrs.isRegularFile == true, attrs.isSymbolicLink == false,
              let size = attrs.fileSize, size < 1_000_000 else { throw CocoaError(.fileReadCorruptFile) }
        return try JSONDecoder().decode([GuardEvent].self, from: Data(contentsOf: file))
    }

    public func events() throws -> [GuardEvent] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return try locked { try read() }
    }

    @discardableResult public func append(_ item: GuardEvent) throws -> [GuardEvent] {
        try locked {
            let entries = [item] + (try read()).prefix(Self.capacity - 1)
            let temp = folder.appending(path: ".\(UUID().uuidString)")
            let bytes = try JSONEncoder().encode(entries)
            try bytes.write(to: temp, options: .withoutOverwriting)
            defer { try? FileManager.default.removeItem(at: temp) }
            guard chmod(temp.path, 0o600) == 0, rename(temp.path, file.path) == 0 else {
                throw CocoaError(.fileWriteUnknown)
            }
            return Array(entries)
        }
    }

    public func clear() throws {
        try locked {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        }
    }
}
