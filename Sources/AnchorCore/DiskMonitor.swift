// SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
import DiskArbitration
import Foundation

private extension DiskRecord {
    init?(_ disk: DADisk) {
        guard let info = DADiskCopyDescription(disk) as? [String: Any],
              let identifier = info[kDADiskDescriptionMediaBSDNameKey as String] as? String
        else { return nil }
        var parent = identifier
        if let wholeDisk = DADiskCopyWholeDisk(disk),
           let cName = DADiskGetBSDName(wholeDisk) {
            parent = String(cString: cName)
        }
        var id: UUID?
        if let raw = info[kDADiskDescriptionVolumeUUIDKey as String],
           CFGetTypeID(raw as CFTypeRef) == CFUUIDGetTypeID() {
            id = UUID(uuidString: CFUUIDCreateString(nil, (raw as! CFUUID)) as String)
        }
        let devicePath = info[kDADiskDescriptionDevicePathKey as String] as? String
        let image = info[kDADiskDescriptionDeviceModelKey as String] as? String == "Disk Image"
            || devicePath?.contains("/IOHDIXController/") == true
        let internalDevice = info[kDADiskDescriptionDeviceInternalKey as String] as? Bool
        let network = info[kDADiskDescriptionVolumeNetworkKey as String] as? Bool
        self.init(
            bsd: identifier, whole: parent, devicePath: devicePath, uuid: id,
            external: (internalDevice == false || image) && network != true, isImage: image,
            name: info[kDADiskDescriptionVolumeNameKey as String] as? String ?? identifier,
            mount: info[kDADiskDescriptionVolumePathKey as String] as? URL,
            format: (info[kDADiskDescriptionVolumeKindKey as String] as? String)?.uppercased() ?? "",
            size: (info[kDADiskDescriptionMediaSizeKey as String] as? NSNumber)?.int64Value ?? 0,
            mediaName: info[kDADiskDescriptionMediaNameKey as String] as? String,
            isInternal: internalDevice == true && network != true && !image
        )
    }
}

/// All access to policy, the DA event stream and safe-eject completion is serialized.
/// In particular, an open menu or confirmation dialog never delays an approval callback.
private final class MonitorState: @unchecked Sendable {
    let queue = DispatchQueue(label: "local.shy.DiskAnchor.approval", qos: .userInitiated)
    let send: @Sendable (Event) -> Void
    var policy: Policy
    var language: AppLanguage
    var pending: Process?
    var pendingID: UUID?

    init(protected: Set<UUID>, language: AppLanguage, send: @escaping @Sendable (Event) -> Void) {
        self.language = language
        self.policy = Policy(protected: protected)
        self.send = send
    }

    var snapshot: GuardSnapshot {
        let volumes = policy.disks.values.filter {
            $0.external && $0.uuid != nil && $0.mount != nil
        }.sorted { $0.bsd < $1.bsd }
        let unmounted = policy.disks.values.filter { $0.external && $0.mount == nil }.compactMap(\.uuid)
        let ambiguous = volumes.compactMap(\.uuid).filter { policy.uniqueVolume($0) == nil }
        return GuardSnapshot(mounted: volumes, storageVolumes: policy.storageVolumes,
                             protected: policy.protected, releasing: pendingID,
                             pausedUntil: policy.pausedUntil.filter { policy.isPaused($0.key) },
                             finderTargets: policy.finderTargets, unmounted: Set(unmounted),
                             ambiguousIDs: Set(ambiguous))
    }

    func refresh(_ disk: DADisk) {
        guard let item = DiskRecord(disk) else { return }
        let old = policy.disks[item.bsd]
        guard old != item else { return }
        policy.update(item)
        if item.external || old?.external == true || item.mount != nil || old?.mount != nil {
            send(.devices(snapshot))
        }
    }

    func remove(_ disk: DADisk) {
        guard let pointer = DADiskGetBSDName(disk) else { return }
        policy.remove(String(cString: pointer))
        send(.devices(snapshot))
    }

    func approval(_ disk: DADisk, _ kind: RequestKind) -> Unmanaged<DADissenter>? {
        guard !policy.protected.isEmpty, let target = DiskRecord(disk),
              let id = policy.decision(for: target, kind: kind) else { return nil }
        send(.blocked(id, kind))
        let reason = kind == .eject
            ? language("Tenon 已拒绝推出请求。如需拔盘，请在菜单栏选择「安全推出一次」。",
                       "Tenon blocked the eject request. To disconnect this drive, choose Eject Once from the menu bar.")
            : language("Tenon 已拒绝卸载请求。如正在抹掉磁盘，请立即取消操作。",
                       "Tenon blocked the unmount request. If an erase is in progress, cancel it immediately.")
        return .passRetained(DADissenterCreate(nil, DAReturn(kDAReturnNotPermitted), reason as CFString))
    }

    /// Give only the requested volume a temporary pass, for one ordinary, non-forced
    /// diskutil operation. Never reuse a mount path or a transient /dev/disk number.
    func eject(_ id: UUID) {
        guard pending == nil, policy.beginRelease(id) else {
            send(.ejected(id, false))
            return
        }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
        task.arguments = ["eject", id.uuidString]
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        task.terminationHandler = { [weak self] process in
            guard let self else { return }
            self.queue.async { self.finish(process, id, success: process.terminationStatus == 0) }
        }
        pending = task
        pendingID = id
        send(.devices(snapshot))
        do {
            try task.run()
            queue.asyncAfter(deadline: .now() + 20) { [weak self, weak task] in
                guard let self, let task, self.pending === task else { return }
                if task.isRunning { task.terminate() }
                self.finish(task, id, success: false)
            }
        } catch {
            finish(task, id, success: false)
        }
    }

    private func finish(_ task: Process, _ id: UUID, success: Bool) {
        guard pending === task else { return }
        pending = nil
        pendingID = nil
        policy.endRelease()
        send(.devices(snapshot))
        send(.ejected(id, success))
    }
}

private func state(_ ptr: UnsafeMutableRawPointer?) -> MonitorState {
    Unmanaged<MonitorState>.fromOpaque(ptr!).takeUnretainedValue()
}

public final class DiskMonitor: Sendable {
    private let stateBox: MonitorState
    private nonisolated(unsafe) let session: DASession

    public init?(protected: Set<UUID>, language: AppLanguage = LanguageChoice.system.resolve(),
                 send: @escaping @Sendable (Event) -> Void) {
        guard let session = DASessionCreate(nil) else { return nil }
        self.session = session
        let box = MonitorState(protected: protected, language: language, send: send)
        stateBox = box
        let context = Unmanaged.passUnretained(box).toOpaque()
        DARegisterDiskUnmountApprovalCallback(session, nil, { disk, ptr in
            state(ptr).approval(disk, .unmount)
        }, context)
        DARegisterDiskEjectApprovalCallback(session, nil, { disk, ptr in
            state(ptr).approval(disk, .eject)
        }, context)
        DARegisterDiskAppearedCallback(session, nil, { disk, ptr in state(ptr).refresh(disk) }, context)
        DARegisterDiskDescriptionChangedCallback(session, nil, nil, { disk, _, ptr in
            state(ptr).refresh(disk)
        }, context)
        DARegisterDiskDisappearedCallback(session, nil, { disk, ptr in state(ptr).remove(disk) }, context)
        DASessionSetDispatchQueue(session, box.queue)
    }

    deinit {
        DASessionSetDispatchQueue(session, nil)
        // Keep the callback context alive through any queued notifications.
        stateBox.queue.async { [stateBox] in withExtendedLifetime(stateBox) {} }
    }

    public func setLanguage(_ value: AppLanguage) {
        stateBox.queue.sync { stateBox.language = value }
    }

    public func update(protected: Set<UUID>) {
        stateBox.queue.sync {
            stateBox.policy.configure(protected)
            stateBox.send(.devices(stateBox.snapshot))
        }
    }

    /// Session-only maintenance window. Unmount, disconnect, expiry or restart ends it.
    @discardableResult
    public func pauseTemporarily(_ id: UUID) -> Bool {
        stateBox.queue.sync {
            let until = Date().addingTimeInterval(600)
            guard stateBox.pending == nil, stateBox.policy.pause(id, until: until) else { return false }
            stateBox.send(.devices(stateBox.snapshot))
            stateBox.queue.asyncAfter(wallDeadline: .now() + 600) { [weak stateBox] in
                guard let box = stateBox, box.policy.pausedUntil[id] == until else { return }
                box.policy.resume(id)
                box.send(.devices(box.snapshot))
            }
            return true
        }
    }

    public func resume(_ id: UUID) {
        stateBox.queue.sync {
            stateBox.policy.resume(id)
            stateBox.send(.devices(stateBox.snapshot))
        }
    }

    public func snapshot() -> GuardSnapshot {
        stateBox.queue.sync { stateBox.snapshot }
    }

    /// A UI test image may take part in name matching only. Never veto detaching it.
    private func dialogPolicy(_ id: UUID?) -> Policy {
        stateBox.queue.sync {
            var view = stateBox.policy
            if let id, let disk = view.uniqueVolume(id), disk.isImage, disk.name.hasPrefix("Tenon-UI-") {
                view.protected.insert(id)
            }
            return view
        }
    }

    public func finderTargets(includingTestImage id: UUID?) -> [String: UUID] {
        dialogPolicy(id).finderTargets
    }

    public func utilityTargets(includingTestImage id: UUID?) -> [String: UUID] {
        dialogPolicy(id).utilityTargets
    }

    public func ejectOnce(_ id: UUID) {
        stateBox.queue.async { [stateBox] in stateBox.eject(id) }
    }

    /// A dry run used by diagnostics. This never sends a disk operation.
    public func wouldBlock(bsd: String, kind: RequestKind) -> UUID? {
        stateBox.queue.sync {
            guard let disk = stateBox.policy.disks[bsd] else { return nil }
            return stateBox.policy.decision(for: disk, kind: kind)
        }
    }
}
