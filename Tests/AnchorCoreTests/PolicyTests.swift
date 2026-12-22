// SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
import Foundation
import Testing
@testable import AnchorCore

private func makeDisk(
    _ bsd: String, whole: String = "disk8", path: String = "device-A",
    id: UUID? = nil, name: String = "Work", external: Bool = true
) -> DiskRecord {
    DiskRecord(bsd: bsd, whole: whole, devicePath: path, uuid: id,
               external: external, isImage: false, name: name,
               mount: id == nil ? nil : URL(fileURLWithPath: "/Volumes/" + name),
               format: "APFS", size: 1024)
}

@Test func directUUIDWorksDuringStartup() {
    let id = UUID()
    let policy = Policy(protected: [id])
    let vol = makeDisk("disk8s1", id: id)
    #expect(policy.decision(for: vol, kind: .unmount) == id)
    #expect(policy.decision(for: vol, kind: .eject) == id)
}

@Test func internalAndUnrelatedVolumesAreUnaffected() {
    let id = UUID()
    var policy = Policy(protected: [id])
    policy.update(makeDisk("disk8s1", id: id))
    let system = makeDisk("disk0", whole: "disk0", path: "device-A", id: id, external: false)
    let namesake = makeDisk("disk9s1", whole: "disk9", path: "device-B", id: UUID())
    for disk in [system, namesake] {
        #expect(policy.decision(for: disk, kind: .eject) == nil)
        #expect(policy.decision(for: disk, kind: .unmount) == nil)
    }
}

@Test func coversAPFSContainerAndPhysicalMedia() {
    let id = UUID()
    var policy = Policy(protected: [id])
    policy.update(makeDisk("disk8s1", id: id))
    for name in ["disk7", "disk8"] {
        let disk = makeDisk(name, whole: name)
        #expect(policy.decision(for: disk, kind: .eject) == id)
        #expect(policy.decision(for: disk, kind: .unmount) == id)
    }
    // Its sibling can still be unmounted independently.
    #expect(policy.decision(for: makeDisk("disk8s2", id: UUID()), kind: .unmount) == nil)
}

@Test func releaseHasOneVolumeScope() {
    let a = UUID(), b = UUID()
    let first = makeDisk("disk8s1", id: a)
    let second = makeDisk("disk8s2", id: b)
    var policy = Policy(protected: [a, b])
    policy.update(first)
    policy.update(second)
    #expect(policy.beginRelease(a) == false)
    policy.protected.remove(b)
    #expect(policy.beginRelease(a) == true)
    policy.protected.insert(b)
    #expect(policy.decision(for: first, kind: .unmount) == nil)
    #expect(policy.decision(for: second, kind: .unmount) == b)
    #expect(policy.decision(for: makeDisk("disk7", whole: "disk7"), kind: .eject) == b)
    policy.endRelease()
    #expect(policy.decision(for: first, kind: .unmount) == a)
    policy.protected.remove(a)
    #expect(policy.decision(for: first, kind: .unmount) == nil)
}

@Test func bsdReuseRenameAndReconnect() {
    let id = UUID()
    var policy = Policy(protected: [id])
    let original = makeDisk("disk8s1", id: id)
    policy.update(original)
    policy.disks.removeValue(forKey: original.bsd)
    let another = makeDisk("disk8s1", id: UUID())
    policy.update(another)
    #expect(policy.decision(for: another, kind: .unmount) == nil)
    #expect(policy.decision(for: makeDisk("disk8"), kind: .eject) == nil)
    let returned = makeDisk("disk11s2", whole: "disk11", path: "new-port", id: id, name: "Renamed")
    policy.update(returned)
    #expect(policy.decision(for: returned, kind: .unmount) == id)
    #expect(policy.uniqueVolume(id)?.name == "Renamed")
}
