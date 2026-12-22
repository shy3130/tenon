// SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
import Foundation
import Testing
@testable import AnchorCore

@Test func utilityMatchesDestinationAndExactButtons() {
    let id = UUID()
    func action(_ title: String, _ buttons: [String]) -> OperationKind? {
        UtilitySheet(questions: [title], buttons: buttons).match(targets: ["Studio":id])?.operation
    }
    #expect(action("要抹掉“Studio”吗？ “Studio”中的数据将被删除", ["抹掉","取消"]) == .erase)
    #expect(action("删除APFS宗卷“Studio”？", ["取消","删除"]) == .delete)
    #expect(action("恢复到“Studio”？", ["恢复","取消","映像…"]) == .restore)
    #expect(action("分区设备“Studio”？", ["添加","移除","应用","取消"]) == .partition)
    #expect(action("Partition device “Studio”?", ["Apply","Cancel"]) == .partition)
    #expect(action("Erase “Studio”?", ["Erase","Cancel"]) == .erase)
    #expect(action("Delete APFS volume “Studio”?", ["Delete","Cancel"]) == .delete)
    #expect(action("Restore to “Studio”?", ["Restore","Cancel"]) == .restore)
    #expect(action("恢复到“Other”？来源为“Studio”", ["取消","恢复"]) == nil)
    #expect(action("恢复到“Studio Copy”？", ["取消","恢复"]) == nil)
    #expect(action("分区设备“Studio”？", ["取消","抹掉"]) == nil)
    #expect(action("删除快照“Studio”？", ["取消","删除"]) == nil)
    #expect(action("要抹掉“Studio”吗？", ["抹掉","取消","取消"]) == nil)
    #expect(action("要抹掉“Studio”吗？", ["抹掉"]) == nil)
    #expect(action("重新分区？", ["分区","取消"]) == nil)
    let mixed = UtilitySheet(questions: ["恢复到“Studio”？","恢复到“Other”？"], buttons: ["恢复","取消"])
    #expect(mixed.match(targets: ["Studio": id]) == nil)
}

@Test func utilitySeparatesPhysicalAndSynthesizedDevices() {
    let id = UUID()
    var p = Policy(protected: [id])
    func whole(_ bsd: String, _ path: String, _ media: String) -> DiskRecord {
        DiskRecord(bsd: bsd, whole: bsd, devicePath: path, uuid: nil, external: true, isImage: false,
                   name: bsd, mount: nil, format: "", size: 100, mediaName: media)
    }
    func volume(_ bsd: String, _ name: String, _ uid: UUID) -> DiskRecord {
        DiskRecord(bsd: bsd, whole: "disk9", devicePath: "port", uuid: uid, external: true, isImage: false,
                   name: name, mount: URL(fileURLWithPath: "/Volumes/" + name), format: "APFS", size: 100)
    }
    p.update(whole("disk8", "port", "Storage Media"))
    p.update(whole("disk9", "port", "AppleAPFSMedia"))
    p.update(whole("disk10", "port", "AppleAPFSMedia"))
    p.update(volume("disk9s1", "Studio", id))
    p.update(volume("disk9s2", "Sibling", UUID()))
    #expect(p.utilityTargets == ["Storage Media":id, "容器 disk9":id, "Container disk9":id, "Studio":id])
    #expect(p.pause(id, until: .distantFuture) == true)
    #expect(p.utilityTargets.isEmpty)
    p.resume(id)
    p.update(whole("disk11", "different", "storage Media"))
    #expect(p.utilityTargets["Storage Media"] == nil)
    p.update(volume("disk9s3", "Studio", UUID()))
    #expect(p.utilityTargets["Studio"] == nil)
    p.update(volume("disk9s4", "Duplicate", id))
    #expect(p.utilityTargets.isEmpty)
}

@Test func terminalDecisionsAndRedaction() {
    let erase = DangerousCommand("diskutil", ["eraseDisk", "APFS", "Secret", "GPT", "/dev/disk12"])
    #expect(erase?.target == "/dev/disk12")
    #expect(erase?.operation == .erase)
    #expect(DangerousCommand("diskutil", ["quiet", "eraseDisk", "APFS", "Temp", "disk8"])?.target == "disk8")
    #expect(DangerousCommand("diskutil", ["apfs","deleteVolume","disk12s1"])?.operation == .delete)
    #expect(DangerousCommand("diskutil", ["APFS","resizeContainer","disk12", "0"])?.target == "disk12")
    #expect(DangerousCommand("diskutil", ["unmountDisk","force","disk8"])?.operation == .unmount)
    #expect(DangerousCommand("diskutil", ["list"]) == nil)
    #expect(DangerousCommand("diskutil", ["info", "disk8"]) == nil)
    #expect(DangerousCommand("diskutil", ["unmount", "disk8s1"]) == nil)
    #expect(DangerousCommand("diskutil", ["apfs","list"]) == nil)
    #expect(DangerousCommand("dd", ["if=/dev/rdisk8", "of=backup.img"]) == nil)
    #expect(DangerousCommand("dd", ["if=secret", "of=/dev/rdisk12s1"])?.target == "/dev/rdisk12s1")
    #expect(DangerousCommand("asr", ["restore", "--source","disk8","--target","/Volumes/Test Drive/a"])?.target == "Test Drive")
    #expect(DangerousCommand("asr", ["restore", "--source","disk8","--target=/tmp/private"])?.target == "未知目标")
    #expect(DangerousCommand("gpt", ["show", "disk8"]) == nil)
    #expect(DangerousCommand("gpt", ["destroy", "disk8"])?.operation == .partition)
    #expect(DangerousCommand("newfs_apfs", ["/dev/disk8s1"])?.operation == .format)
    #expect(DangerousCommand("sudo", ["diskutil","eraseDisk"]) == nil)
    #expect(GuardEvent.safeLabel("T\u{1B}\n\t\u{202e}est") == "Test")
}

@Test func enhancedPreferencesRememberIndividualChoices() throws {
    let key = "local.tenon.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: key))
    defer { defaults.removePersistentDomain(forName: key) }
    var cfg = Protection(defaults: defaults)
    #expect(Feature.allCases.allSatisfy(cfg.enabled))
    cfg.set(.terminal, to: false, defaults: defaults)
    cfg.set(.enhanced, to: false, defaults: defaults)
    #expect(!Feature.allCases.contains(where: cfg.enabled))
    cfg = Protection(defaults: defaults)
    cfg.set(.enhanced, to: true, defaults: defaults)
    #expect(cfg.enabled(.authentication) && cfg.enabled(.history) && cfg.enabled(.diskUtility))
    #expect(!Protection(defaults: defaults).enabled(.terminal))
}

@Test func boundedJournalAndProfileBackup() throws {
    let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    let log = EventStore(folder: home.appending(path: "Tenon"))
    for i in 0..<105 {
        try log.append(GuardEvent(.terminal, .format, "disk\(i)", .cancelled))
    }
    let events = try log.events()
    #expect(events.count == 100 && events.first?.target == "disk104" && events.last?.target == "disk5")
    let attrs = try FileManager.default.attributesOfItem(atPath: home.appending(path: "Tenon/events.json").path)
    #expect(attrs[.posixPermissions] as? Int == 0o600)
    try log.clear()
    #expect(try log.events().isEmpty)
    let resource = home.appending(path: "Applications/Tenon.app/Contents/Resources")
    try FileManager.default.createDirectory(at: resource, withIntermediateDirectories: true)
    try Data().write(to: resource.appending(path: "tenon.zsh"))
    let profile = TerminalProfile(home: home)
    let old = Data("export EXAMPLE=unchanged".utf8)
    let rc = home.appending(path: ".zshrc")
    try old.write(to: rc)
    let backup = try #require(try profile.install())
    #expect(try Data(contentsOf: backup) == old)
    #expect(try Data(contentsOf: rc).starts(with: old))
    #expect(profile.status() == .linked)
    #expect(try profile.install() == nil)
    try FileManager.default.removeItem(at: rc)
    try FileManager.default.createSymbolicLink(at: rc, withDestinationURL: backup)
    #expect(profile.status() == .manual)
    #expect(throws: Error.self) { try profile.install() }
    #expect(try Data(contentsOf: backup) == old)
}
