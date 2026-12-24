// SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
import Foundation

extension Policy {
    var storageVolumes: [DiskRecord] {
        disks.values.filter {
            $0.mount != nil && !$0.isImage && ($0.isInternal || $0.external)
        }.sorted { $0.bsd < $1.bsd }
    }
}

public struct VolumeUsage: Equatable, Sendable {
    public let total: Int64
    public let available: Int64
    public var used: Int64 { total - available }
    public var fraction: Double { Double(used) / Double(total) }

    public func percentage(_ language: AppLanguage) -> String {
        let style = FloatingPointFormatStyle<Double>.Percent(locale: language.locale)
            .precision(.fractionLength(0))
        if used > 0 && fraction < 0.01 { return "<" + 0.01.formatted(style) }
        if available > 0 && fraction > 0.99 { return ">" + 0.99.formatted(style) }
        return fraction.formatted(style)
    }

    init?(total: Int?, available: Int?) {
        guard let total, total > 0, let available, (0...total).contains(available) else { return nil }
        self.total = Int64(total)
        self.available = Int64(available)
    }
}

public struct StorageVolume: Identifiable, Equatable, Sendable {
    public let disk: DiskRecord
    public let usage: VolumeUsage?
    public let sharesSpace: Bool
    public var id: String { disk.bsd }

    // Never do filesystem I/O on the Disk Arbitration callback queue or the UI thread.
    public static func read(_ disks: [DiskRecord]) async -> [Self] {
        let visible = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil,
                                                           options: .skipHiddenVolumes) ?? []
        return collect(disks, visible: visible) { url in
            guard !Task.isCancelled else { return nil }
            let values = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey])
            return VolumeUsage(total: values?.volumeTotalCapacity, available: values?.volumeAvailableCapacity)
        }
    }

    static func collect(_ disks: [DiskRecord], visible: [URL], usage: (URL) -> VolumeUsage?) -> [Self] {
        let mounted = disks.compactMap { disk -> (disk: DiskRecord, url: URL)? in
            // Use a fresh URL on each read. Resource values on a retained URL can be cached.
            guard let mount = disk.mount, let url = visible.first(where: { $0.path == mount.path }) else {
                return nil
            }
            return (disk, url)
        }
        // APFS reports the same synthesized whole disk for volumes in one container.
        let containers = Dictionary(grouping: mounted.filter { $0.disk.format == "APFS" }, by: { $0.disk.whole })
        return mounted.map { disk, url in
            let shared = disk.format == "APFS" && (containers[disk.whole]?.count ?? 0) > 1
            return Self(disk: disk, usage: usage(url), sharesSpace: shared)
        }
    }
}
