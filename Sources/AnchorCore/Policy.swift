// SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
import Foundation

/// BSD identifiers are valid only for the current connection. Only volume UUIDs are persisted.
public struct DiskRecord: Sendable, Equatable {
    public let bsd: String
    public let whole: String
    public let devicePath: String?
    public let uuid: UUID?
    public let external: Bool
    public let isImage: Bool
    public let name: String
    public let mount: URL?
    public let format: String
    public let size: Int64
    var mediaName: String? = nil
    var isInternal = false

    public var isWhole: Bool { bsd == whole }

    public func sharesDevice(with other: DiskRecord) -> Bool {
        guard external == other.external, isImage == other.isImage else { return false }
        if whole == other.whole { return true }
        // APFS generally reports different BSD names for its physical and synthesized disks.
        guard let path = devicePath, !path.isEmpty else { return false }
        return path == other.devicePath
    }
}

public enum RequestKind: String, Sendable { case unmount, eject }

struct Policy {
    var protected: Set<UUID> = []
    var disks: [String: DiskRecord] = [:]
    private(set) var pausedUntil: [UUID: Date] = [:]
    private(set) var release: DiskRecord?

    mutating func update(_ disk: DiskRecord) {
        if let old = disks[disk.bsd], let id = old.uuid,
           old.uuid != disk.uuid || old.devicePath != disk.devicePath || old.whole != disk.whole
            || (old.mount != nil && disk.mount == nil) {
            pausedUntil[id] = nil
        }
        if let pass = release, disk.mount != nil, disk.uuid == pass.uuid,
           disks[disk.bsd]?.mount == nil || !sameConnection(disk, pass) {
            release = nil
        }
        disks[disk.bsd] = disk
    }

    mutating func remove(_ bsd: String) {
        if let id = disks.removeValue(forKey: bsd)?.uuid { pausedUntil[id] = nil }
        if release?.bsd == bsd { release = nil }
    }

    mutating func configure(_ ids: Set<UUID>) {
        protected = ids
        pausedUntil = pausedUntil.filter { ids.contains($0.key) }
    }

    mutating func pause(_ id: UUID, until date: Date) -> Bool {
        guard release == nil, protected.contains(id), uniqueVolume(id) != nil else { return false }
        pausedUntil[id] = date
        return true
    }

    mutating func resume(_ id: UUID) { pausedUntil[id] = nil }

    func isPaused(_ id: UUID, now: Date = Date()) -> Bool {
        guard let expiry = pausedUntil[id] else { return false }
        return now < expiry
    }

    func uniqueVolume(_ id: UUID) -> DiskRecord? {
        let matches = disks.values.filter { $0.uuid == id }
        guard matches.count == 1, let disk = matches.first, disk.external, disk.mount != nil else { return nil }
        return disk
    }

    private func sameConnection(_ a: DiskRecord, _ b: DiskRecord) -> Bool {
        a.uuid == b.uuid && a.bsd == b.bsd && a.whole == b.whole
            && a.devicePath == b.devicePath && a.isImage == b.isImage
    }

    mutating func beginRelease(_ id: UUID) -> Bool {
        guard release == nil, let target = uniqueVolume(id), isGuarded(target) != nil,
              !disks.values.contains(where: { other in
                  other.uuid != id && other.sharesDevice(with: target) && isGuarded(other) != nil
              }) else { return false }
        release = target
        return true
    }

    mutating func endRelease() { release = nil }

    private func isGuarded(_ disk: DiskRecord) -> UUID? {
        guard disk.external, let id = disk.uuid, protected.contains(id) else { return nil }
        if isPaused(id), let paused = uniqueVolume(id), sameConnection(paused, disk) { return nil }
        if let release, sameConnection(disk, release) { return nil }
        return id
    }

    // Finder's format sheet identifies the drive by name only. Reject ambiguous matches
    // even when the namesake is internal, a network volume or an unprotected image.
    var finderTargets: [String: UUID] {
        let mounted = disks.values.filter { $0.mount != nil }
        let byName = Dictionary(grouping: mounted) { $0.name.lowercased() }
        var targets = [String: UUID]()
        for d in mounted where !d.name.isEmpty {
            // Even during intentional eject, do not grant permission to format.
            guard let id = d.uuid, protected.contains(id), !isPaused(id), uniqueVolume(id) != nil,
                  byName[d.name.lowercased()]?.count == 1 else { continue }
            targets[d.name] = id
        }
        return targets
    }

    // Disk Utility targets a volume, its APFS container, or the entire device.
    // Count all *potential* owners before considering which ones are protected.
    var utilityTargets: [String: UUID] {
        var owners = [String: [(String, DiskRecord)]]()
        for disk in disks.values {
            var names: [String] = []
            if disk.uuid != nil || disk.mount != nil { names.append(disk.name) }
            if disk.isWhole, let media = disk.mediaName, !media.isEmpty {
                if media == "AppleAPFSMedia" {
                    names += ["容器 \(disk.bsd)", "Container \(disk.bsd)"]
                } else { names.append(media) }
            }
            for name in Set(names) where !name.isEmpty {
                owners[name.lowercased(), default: []].append((name, disk))
            }
        }
        let volumes = protected.compactMap { id -> DiskRecord? in
            // A forced unmount can leave the device available for erase.
            let matches = disks.values.filter { $0.uuid == id }
            guard !isPaused(id), matches.count == 1, let disk = matches.first, disk.external else { return nil }
            return disk
        }
        var targets = [String: UUID]()
        for candidates in owners.values where candidates.count == 1 {
            let (name, disk) = candidates[0]
            let matches = volumes.filter { volume in
                if volume.bsd == disk.bsd { return true }
                guard disk.isWhole, disk.mount == nil, disk.uuid == nil else { return false }
                if disk.mediaName == "AppleAPFSMedia" { return disk.bsd == volume.whole }
                return disk.sharesDevice(with: volume)
            }
            // On a shared whole device the log identifies the parent by its real name.
            if let match = matches.min(by: { $0.bsd < $1.bsd }) { targets[name] = match.uuid }
        }
        return targets
    }

    func decision(for target: DiskRecord, kind: RequestKind) -> UUID? {
        guard target.external else { return nil }
        // A volume can request unmount before the initial list of disks has arrived.
        if let id = isGuarded(target) { return id }
        // Never prevent the unmount of an unprotected sibling volume.
        guard kind == .eject || target.isWhole else { return nil }
        // Keep guarding the physical device while a protected volume is still
        // present but unmounted, including after a forced unmount.
        for disk in disks.values where disk.external {
            if let id = isGuarded(disk), disk.sharesDevice(with: target) { return id }
        }
        return nil
    }
}

public struct GuardSnapshot: Sendable {
    public let mounted: [DiskRecord]
    /// For space reporting only. Internal disks never enter the protection list above.
    public let storageVolumes: [DiskRecord]
    public let protected: Set<UUID>
    public let releasing: UUID?
    public let pausedUntil: [UUID: Date]
    public let finderTargets: [String: UUID]
    public let unmounted: Set<UUID>
    public let ambiguousIDs: Set<UUID>

    public func volume(_ id: UUID) -> DiskRecord? {
        mounted.first { $0.uuid == id }
    }
}

public enum Event: Sendable {
    case devices(GuardSnapshot)
    case blocked(UUID, RequestKind)
    case ejected(UUID, Bool)
}
