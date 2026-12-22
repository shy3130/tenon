// SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
import Foundation
import Testing
@testable import AnchorCore

private func volume(_ id: UUID, _ bsd: String = "disk8s1", name: String = "Studio",
                    mounted: Bool = true, external: Bool = true) -> DiskRecord {
    let whole = String(bsd.dropLast(2))
    return DiskRecord(bsd: bsd, whole: whole, devicePath: "port-\(whole)", uuid: id,
                      external: external, isImage: false, name: name,
                      mount: mounted ? URL(fileURLWithPath: "/Volumes/" + name) : nil,
                      format: "APFS", size: 1024)
}

@Test func temporaryPauseEndsOnExpiryUnmountOrDetach() {
    let id = UUID(), drive = volume(id)
    var p = Policy(protected: [id])
    p.update(drive)
    let expiry = Date().addingTimeInterval(600)
    #expect(p.pause(id, until: expiry) == true)
    #expect(p.finderTargets.isEmpty)
    #expect(p.decision(for: drive, kind: .eject) == nil)
    #expect(!p.isPaused(id, now: expiry))
    #expect(p.pause(id, until: .distantPast) == true)
    #expect(p.decision(for: drive, kind: .unmount) == id)
    #expect(p.pause(id, until: expiry) == true)
    p.update(volume(id, mounted: false))
    #expect(!p.isPaused(id))
    p.update(drive)
    #expect(p.pause(id, until: expiry) == true)
    p.remove(drive.bsd)
    p.update(volume(id, "disk9s1"))
    #expect(p.decision(for: volume(id, "disk9s1"), kind: .unmount) == id)
    #expect(p.finderTargets == ["Studio": id])
}

@Test func unmountedVolumeStillGuardsPhysicalEject() {
    let id = UUID()
    var p = Policy(protected: [id])
    p.update(volume(id, mounted: false))
    let device = DiskRecord(bsd: "disk8", whole: "disk8", devicePath: "port-disk8",
                            uuid: nil, external: true, isImage: false, name: "Physical",
                            mount: nil, format: "", size: 1024)
    #expect(p.decision(for: device, kind: .eject) == id)
    #expect(p.finderTargets.isEmpty)
    #expect(p.beginRelease(id) == false)
    p.remove("disk8s1")
    #expect(p.decision(for: device, kind: .eject) == nil)
}

@Test func releaseIsBoundToOneConnection() {
    let id = UUID(), drive = volume(id)
    var p = Policy(protected: [id])
    p.update(drive)
    #expect(p.beginRelease(id) == true)
    #expect(p.finderTargets == ["Studio": id])
    #expect(p.decision(for: drive, kind: .unmount) == nil)
    #expect(p.decision(for: volume(id, "disk9s1"), kind: .unmount) == id)
    p.update(volume(id, mounted: false))
    p.update(drive)
    #expect(p.decision(for: drive, kind: .unmount) == id)
    #expect(p.beginRelease(id) == true)
    p.remove(drive.bsd)
    p.update(drive)
    #expect(p.decision(for: drive, kind: .unmount) == id)
    p.update(volume(id, "disk9s1", name: "Clone"))
    #expect(p.beginRelease(id) == false)
    #expect(p.pause(id, until: .distantFuture) == false)
    #expect(p.finderTargets.isEmpty)
}

@Test func namesakeDisablesOnlyTheFinderAction() {
    let id = UUID(), other = UUID(), drive = volume(id)
    var p = Policy(protected: [id])
    p.update(drive)
    p.update(volume(other, "disk9s1", name: "studio", external: false))
    #expect(p.finderTargets.isEmpty)
    #expect(p.decision(for: drive, kind: .unmount) == id)
    p.remove("disk9s1")
    p.update(volume(id, name: "My Studio"))
    #expect(p.finderTargets == ["My Studio": id])
    p.configure([])
    #expect(p.finderTargets.isEmpty)
}

@Test func eraseSheetRequiresOriginalNameFormatAndCancel() {
    // Reproduce the observed macOS 27 Finder sheet from an empty disk image.
    let name = "Tenon-UI-511bc6", id = UUID()
    let targets = [name: id]
    func match(_ title: String = "", fields: [String] = ["Tenon-UI-511bc6"],
               buttons: [String] = ["取消", "抹掉"], pickers: Int = 1) -> FinderEraseSheet.Match? {
        FinderEraseSheet(title: title, placeholders: fields, formatPickerCount: pickers,
                         buttons: buttons).match(targets: targets)
    }
    #expect(match("抹掉磁盘“\(name)”")?.id == id)
    #expect(match()?.cancel == "取消")
    #expect(match("Erase Disk “\(name)”", buttons: ["Erase", "Cancel"])?.cancel == "Cancel")
    #expect(match("抹掉磁盘“\(name)-backup”") == nil)
    #expect(match("删除“\(name)”") == nil)
    #expect(match(fields: [name + " 1"]) == nil)
    #expect(match(fields: [name, "Other"]) == nil)
    #expect(match(fields: []) == nil)
    #expect(match(buttons: ["停止", "抹掉"]) == nil)
    #expect(match(buttons: ["取消", "删除"]) == nil)
    #expect(match(buttons: ["取消", "取消", "抹掉"]) == nil)
    #expect(match(pickers: 0) == nil)
    #expect(match(pickers: 2) == nil)
    #expect(match(buttons: ["取消", "抹掉", "抹掉"]) == nil)
    #expect(match("Erase “\(name)”", buttons: ["取消", "抹掉"]) == nil)
    #expect(match(fields: [""]) == nil)
}

@Test func pausedVolumeDoesNotReleaseAnotherProtectedVolume() {
    let one = UUID(), two = UUID()
    let first = volume(one), second = volume(two, "disk9s1", name: "Second")
    var p = Policy(protected: [one, two])
    p.update(first)
    p.update(second)
    #expect(p.pause(one, until: .distantFuture) == true)
    #expect(p.finderTargets == ["Second": two])
    #expect(p.decision(for: second, kind: .unmount) == two)
    p.resume(one)
    #expect(p.finderTargets == ["Studio": one, "Second": two])
    #expect(p.decision(for: first, kind: .unmount) == one)
    #expect(p.pause(one, until: .distantFuture) == true)
    p.configure([two])
    p.configure([one, two])
    #expect(!p.isPaused(one))
    #expect(p.decision(for: first, kind: .eject) == one)
}

@Test func cloneAndNamesakeDoNotInheritPermissionToEject() {
    let id = UUID()
    var p = Policy(protected: [id])
    let disk = volume(id)
    let duplicate = volume(id, "disk9s1", name: "Clone")
    let namesake = volume(UUID(), "disk7s1", name: "STUDIO")
    p.update(disk)
    p.update(duplicate)
    #expect(p.uniqueVolume(id) == nil)
    #expect(p.finderTargets.isEmpty)
    #expect(p.decision(for: disk, kind: .unmount) == id)
    #expect(p.decision(for: duplicate, kind: .eject) == id)
    p.remove(duplicate.bsd)
    p.update(namesake)
    #expect(p.finderTargets.isEmpty)
    #expect(p.decision(for: namesake, kind: .eject) == nil)
    p.remove(namesake.bsd)
    #expect(p.finderTargets == ["Studio": id])
}
