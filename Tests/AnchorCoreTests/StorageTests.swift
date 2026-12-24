// SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
import Foundation
import Testing
@testable import AnchorCore

@Test func usageRequiresValidFilesystemCapacities() throws {
    let usage = try #require(VolumeUsage(total: 1_000_000_000_000, available: 250_000_000_000))
    #expect(usage.used == 750_000_000_000)
    #expect(usage.fraction == 0.75)
    #expect(VolumeUsage(total: nil, available: 1) == nil)
    #expect(VolumeUsage(total: 100, available: nil) == nil)
    #expect(VolumeUsage(total: 0, available: 0) == nil)
    #expect(VolumeUsage(total: 100, available: -1) == nil)
    #expect(VolumeUsage(total: 100, available: 101) == nil)
}

@Test func percentageDistinguishesNearlyEmptyAndNearlyFull() {
    for (available, expected) in [(1000, "0%"), (999, "<1%"), (990, "1%"), (373, "63%"),
                                  (10, "99%"), (1, ">99%"), (0, "100%")] {
        let usage = VolumeUsage(total: 1000, available: available)
        for language in AppLanguage.allCases {
            #expect(usage?.percentage(language) == expected)
        }
    }
}

@Test func storageIncludesOnlyVisibleLocalVolumesWithoutChangingProtection() throws {
    func disk(_ bsd: String, _ mount: String?, whole: String? = nil, internalDevice: Bool = false,
              external: Bool = false, image: Bool = false, id: UUID? = UUID()) -> DiskRecord {
        DiskRecord(bsd: bsd, whole: whole ?? bsd, devicePath: nil, uuid: id, external: external,
                   isImage: image, name: "Same name", mount: mount.map { URL(fileURLWithPath: $0) },
                   format: "APFS", size: 800, isInternal: internalDevice)
    }
    let system = disk("disk1s1", "/", whole: "disk1", internalDevice: true)
    let hidden = disk("disk1s2", "/System/Volumes/Data", whole: "disk1", internalDevice: true)
    let external = disk("disk3s1", "/Volumes/Backup", whole: "disk3", external: true)
    let unidentified = disk("disk3s2", "/Volumes/Media", whole: "disk3", external: true, id: nil)
    let image = disk("disk5", "/Volumes/Installer", external: true, image: true)
    let network = disk("disk6", "/Volumes/Share")
    let offline = disk("disk7", nil, external: true)
    let disks = [system, hidden, external, unidentified, image, network, offline]
    let systemID = try #require(system.uuid)
    var policy = Policy(protected: [systemID])
    for entry in disks { policy.update(entry) }
    let visible = disks.filter { $0 != hidden }.compactMap(\.mount)
    var reads: [URL] = []
    let result = StorageVolume.collect(policy.storageVolumes, visible: visible) { url in
        reads.append(url)
        return url == unidentified.mount ? nil : VolumeUsage(total: 500, available: 300)
    }
    #expect(result.map(\.disk) == [system, external, unidentified])
    #expect(result.map(\.sharesSpace) == [false, true, true])
    #expect(reads == [system, external, unidentified].compactMap(\.mount))
    #expect(result.first?.usage?.used == 200)
    #expect(result.last?.usage == nil)
    #expect(policy.decision(for: system, kind: .unmount) == nil)
    #expect(policy.decision(for: system, kind: .eject) == nil)
    #expect(policy.beginRelease(systemID) == false)
    #expect(policy.finderTargets.isEmpty && policy.utilityTargets.isEmpty)
}
