// SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
import AnchorCore
import AppKit
import ServiceManagement
import SwiftUI

struct SavedDrive: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var enabled: Bool
}

enum Prompt {
    case eject(SavedDrive)
    case pause(SavedDrive)
    case disable(SavedDrive)
    case forget(SavedDrive)
    case quit

    func title(_ language: AppLanguage) -> String {
        switch self {
        case .eject(let d): language("安全推出「\(d.name)」？", "Eject “\(d.name)”?")
        case .pause(let d): language("暂停保护「\(d.name)」？", "Pause protection for “\(d.name)”?")
        case .disable(let d): language("持续关闭「\(d.name)」的保护？", "Turn off protection for “\(d.name)”?")
        case .forget(let d): language("从列表移除「\(d.name)」？", "Remove “\(d.name)” from Tenon?")
        case .quit: language("退出 Tenon？", "Quit Tenon?")
        }
    }
    func explanation(_ language: AppLanguage) -> String {
        switch self {
        case .eject: language("将尝试推出整块硬盘及其所有宗卷。请先保存文件。重新连接后会自动恢复保护。", "Save your files first. This ejects the drive and all its volumes. Protection resumes when you reconnect it.")
        case .pause: language("暂停此盘的防误推出和弹窗防护 10 分钟。卸载、断开或重启 Tenon 会提前结束暂停。终端确认不受影响。", "Eject and dialog protection will pause for 10 minutes or until you unmount, disconnect, or restart Tenon. Terminal checks stay on if enabled.")
        case .disable: language("关闭后，重连和重启均不会恢复保护。需要再次手动开启。", "Protection stays off after reconnecting or restarting. Turn it back on manually.")
        case .forget: language("这只会移除保护设置，硬盘上的文件不受影响。", "This removes the protection settings. Files on the drive stay intact.")
        case .quit: language("退出后将停止防误推出和弹窗防护，直到你再次打开 Tenon。已接入的终端仍会按设置检查命令。", "Eject and dialog protection stop until you reopen Tenon. Configured Terminal checks keep working.")
        }
    }
    func action(_ language: AppLanguage) -> String {
        switch self {
        case .eject: language("安全推出", "Eject")
        case .pause: language("暂停 10 分钟", "Pause 10 Minutes")
        case .disable: language("持续关闭", "Turn Off")
        case .forget: language("移除", "Remove")
        case .quit: language("退出", "Quit")
        }
    }
}

/// In-memory notices and recent activity should change language with the UI.
struct LocalText: Equatable {
    let zh: String
    let en: String

    init(_ zh: String, _ en: String) {
        self.zh = zh
        self.en = en
    }

    func display(_ language: AppLanguage) -> String { language(zh, en) }
}

struct Activity: Identifiable {
    let id = UUID()
    let date = Date()
    let text: LocalText
    let warning: Bool
}

@MainActor
final class Model: ObservableObject {
    @Published private(set) var saved: [SavedDrive] = []
    @Published private(set) var available: [DiskRecord] = []
    @Published private(set) var storage: [StorageVolume] = []
    private var storageDisks: [DiskRecord] = []
    private var storageTask: Task<Void, Never>?
    @Published private(set) var releasing: UUID?
    @Published private(set) var running = false
    @Published private(set) var login: SMAppService.Status = .notRegistered
    @Published private(set) var languageChoice: LanguageChoice
    @Published private(set) var language: AppLanguage
    @Published private var lastNotice: LocalText?
    var notice: String? { lastNotice?.display(language) }
    var languageChanged: (() -> Void)?
    let updates: UpdateController
    @Published private(set) var isError = false
    @Published var panelPrompt: Prompt?
    @Published var settingsPrompt: Prompt?
    @Published var settingsPage = SettingsPage.general {
        didSet { refreshPage() }
    }
    @Published private(set) var protection = Protection()
    @Published private(set) var authenticating = false
    @Published private(set) var history: [GuardEvent] = []
    @Published private(set) var profileStatus = TerminalProfile.Status.available
    @Published var confirmIntegration = false
    @Published var confirmClear = false
    @Published var confirmAccessReset = false
    @Published private(set) var resettingAccess = false
    private let journal = EventStore()
    private let preferences: UserDefaults
    private let dialogAccess: DialogAccess
    #if DEBUG
    var testVerifier: ((String, @escaping @MainActor (Bool) -> Void) -> Void)?
    #endif

    init(preferences: UserDefaults = .standard, dialogAccess: DialogAccess = .system) {
        self.preferences = preferences
        self.dialogAccess = dialogAccess
        let choice = LanguageChoice(defaults: preferences)
        languageChoice = choice
        language = choice.resolve()
        updates = UpdateController()
    }

    func setLanguage(_ choice: LanguageChoice) {
        languageChoice = choice
        preferences.set(choice.rawValue, forKey: LanguageChoice.key)
        refreshLanguage()
    }

    var windowTitle: String { language("Tenon 设置", "Tenon Settings") }

    func refreshLanguage() {
        let next = languageChoice.resolve()
        guard language != next else { return }
        language = next
        monitor?.setLanguage(next)
        languageChanged?()
        updateIcon?()
    }

    private var live = false
    private var lastProfileCheck = Date.distantPast
    @Published private(set) var finderEnabled = false
    @Published private(set) var dialogAuthorized = false
    @Published private(set) var pauses: [UUID: Date] = [:]
    @Published private(set) var unmounted: Set<UUID> = []
    @Published private(set) var ambiguous: Set<UUID> = []
    @Published private(set) var finderTargets = [String: UUID]()
    @Published private(set) var activity = [Activity]()
    var updateIcon: (() -> Void)?
    private var monitor: DiskMonitor?
    private let finder = DialogGuard(.finder)
    private let utility = DialogGuard(.utility)
    private var testedOperations: Set<OperationKind> = []
    private let key = "trackedVolumes"
    private var previousReport = ""
    private var flash: Task<Void, Never>?
    private(set) var alertActive = false
    private var pendingEject: UUID?

    private var configured: Set<UUID> { Set(saved.filter(\.enabled).map(\.id)) }
    var enabled: Set<UUID> { configured.subtracting(pauses.keys) }
    var protectedCount: Int {
        running ? saved.filter {
            enabled.contains($0.id) && volume($0.id) != nil && releasing != $0.id && !ambiguous.contains($0.id)
        }.count : 0
    }
    var candidates: [DiskRecord] {
        available.filter { disk in
            !saved.contains { $0.id == disk.uuid } && disk.uuid.map { !ambiguous.contains($0) } == true
        }
    }
    var summary: String {
        if !running { return language("保护服务未启动", "Service unavailable") }
        if releasing != nil { return language("正在安全推出", "Ejecting safely") }
        if !ambiguous.isDisjoint(with: configured) { return language("宗卷标识冲突", "Volume ID conflict") }
        if protectedCount > 0 {
            return language("正在保护 \(protectedCount) 个宗卷",
                            protectedCount == 1 ? "1 volume protected" : "\(protectedCount) volumes protected")
        }
        if !unmounted.isDisjoint(with: enabled) { return language("磁盘已卸载", "Drive unmounted") }
        if !enabled.isEmpty { return language("等待磁盘连接", "Waiting for a drive") }
        return saved.isEmpty ? language("尚未添加磁盘", "No drives added") : language("保护已暂停", "Protection paused")
    }

    func volume(_ id: UUID) -> DiskRecord? { available.first { $0.uuid == id } }

    var internalVolumes: [StorageVolume] { storage.filter { !$0.disk.external } }

    var otherVolumes: [StorageVolume] {
        storage.filter { volume in
            volume.disk.external && !saved.contains { $0.id == volume.disk.uuid }
        }
    }

    func updateStorageDisks(_ disks: [DiskRecord]) {
        guard storageDisks != disks else { return }
        storageDisks = disks
        storage.removeAll { !disks.contains($0.disk) }
        if storageTask != nil { startStorageUpdates() }
    }

    func startStorageUpdates() {
        storageTask?.cancel()
        let disks = storageDisks
        storageTask = Task { [weak self] in
            while !Task.isCancelled {
                let current = await StorageVolume.read(disks)
                guard !Task.isCancelled, self != nil else { return }
                if self?.storage != current { self?.storage = current }
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    func stopStorageUpdates() {
        storageTask?.cancel()
        storageTask = nil
    }

    var finderNeedsAttention: Bool {
        finderEnabled && running && (!dialogAuthorized || !ambiguous.isDisjoint(with: enabled)
            || finderTargets.values.filter(enabled.contains).count < protectedCount)
    }

    var finderStatus: String {
        if !finderEnabled { return language("未开启", "Off") }
        if !running { return language("服务未启动", "Unavailable") }
        if !dialogAuthorized { return language("权限未生效", "Access unavailable") }
        if finderNeedsAttention { return language("盘名冲突", "Duplicate name") }
        if protectedCount == 0 { return language("待命", "Standby") }
        return language("已开启", "On")
    }

    func hasNamesake(_ drive: SavedDrive) -> Bool {
        available.contains { $0.uuid != drive.id && $0.name.caseInsensitiveCompare(drive.name) == .orderedSame }
    }

    func setFinderGuard(_ value: Bool) {
        guard value != finderEnabled else { return }
        changeSetting("访达抹盘防护", to: value) { self.applyFinderGuard(value) }
    }

    private func applyFinderGuard(_ value: Bool) {
        finderEnabled = value
        preferences.set(value, forKey: "finderEraseGuard")
        finder.configure(enabled: live && value, monitor: monitor)
        refreshDialogAccess()
        report()
    }

    private static let accessLost = LocalText("弹窗防护权限已失效，请检查系统设置。", "Dialog protection lost access. Check System Settings.")
    private static let resetFailed = LocalText("未能重置权限。请在系统设置中移除 Tenon 后重新添加。", "Could not reset access. Remove Tenon in System Settings and add it again.")

    private var usesDialogAccess: Bool {
        running && (finderEnabled || protection.enabled(.diskUtility))
    }

    var needsDialogAccess: Bool { usesDialogAccess && !dialogAuthorized }

    private func clearAccessNotice() {
        guard lastNotice == Self.accessLost || lastNotice == Self.resetFailed else { return }
        lastNotice = nil
        isError = false
        flash?.cancel()
        alertActive = false
        updateIcon?()
    }

    /// Never infer a grant from a button click, a previous build, or a successful reset.
    @discardableResult
    func refreshDialogAccess() -> Bool {
        guard usesDialogAccess else {
            if dialogAuthorized { dialogAuthorized = false }
            clearAccessNotice()
            return false
        }
        let trusted = dialogAccess.isTrusted()
        guard dialogAuthorized != trusted else { return trusted }
        dialogAuthorized = trusted
        if trusted {
            confirmAccessReset = false
            clearAccessNotice()
            record(LocalText("弹窗防护已获授权", "Dialog protection has access."))
        } else {
            record(LocalText("弹窗防护授权已失效", "Dialog protection lost access."), warning: true)
            warn(Self.accessLost)
        }
        report()
        return trusted
    }

    func requestDialogAccess() {
        guard usesDialogAccess, !resettingAccess, !refreshDialogAccess() else { return }
        dialogAccess.request()
        refreshDialogAccess()
    }

    func resetDialogAccess() async {
        guard usesDialogAccess, !resettingAccess, !refreshDialogAccess() else { return }
        resettingAccess = true
        let success = await dialogAccess.reset()
        resettingAccess = false
        guard usesDialogAccess, !refreshDialogAccess() else { return }
        guard success else { message(Self.resetFailed, error: true); return }
        clearAccessNotice()
        requestDialogAccess()
    }

    #if DEBUG
    // A non-interactive layout test using read-only volume metadata and in-memory settings.
    func preparePreview(_ volumes: [DiskRecord], storage: [StorageVolume] = [],
                        authorized: Bool = true, extraDrives: Int = 0) {
        panelPrompt = nil
        activity = []
        self.storage = storage
        available = volumes.filter { $0.external && !$0.isImage }
        running = true
        login = .enabled
        finderEnabled = true
        dialogAuthorized = authorized
        profileStatus = .linked
        history = [GuardEvent(.utility, .partition, language("示例备份盘", "Backup drive"), .cancelRequested),
                   GuardEvent(.terminal, .erase, "disk9", .cancelled),
                   GuardEvent(.arbitration, .unmount, language("示例备份盘", "Backup drive"), .rejected)]
        saved = available.compactMap { disk in
            disk.uuid.map { SavedDrive(id: $0, name: disk.name, enabled: true) }
        }
        for index in 0..<extraDrives {
            saved.append(SavedDrive(id: UUID(), name: language("示例备份盘 \(index + 1)", "Backup drive \(index + 1)"), enabled: index != 1))
        }
        finderTargets = [:]
        for disk in available {
            guard let id = disk.uuid,
                  volumes.filter({ $0.name.caseInsensitiveCompare(disk.name) == .orderedSame }).count == 1
            else { continue }
            finderTargets[disk.name] = id
        }
        if let first = saved.first { record(LocalText("\(first.name) 已接入，防误推出已生效", "Eject protection is on for “\(first.name)”.")) }
        if authorized { record(LocalText("访达弹窗防护已获授权", "Finder protection has access.")) }
    }
    #endif

    func start() {
        live = Bundle.main.bundleIdentifier == Protection.domain
        if live {
            // Discard only the retired 1.6.0 update preferences, including local paths.
            for key in ["updateFolder", "updateFeed", "useOnlineFeed"] where preferences.object(forKey: key) != nil {
                preferences.removeObject(forKey: key)
            }
        }
        protection = Protection(defaults: preferences)
        if let data = preferences.data(forKey: key) {
            do { saved = try JSONDecoder().decode([SavedDrive].self, from: data) }
            catch { message(LocalText("保护设置读取失败，请重新添加硬盘。", "Could not load your protection settings. Add your drives again."), error: true) }
        }
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--test-finder-image"), i + 1 < args.count {
            finder.testImage = UUID(uuidString: args[i + 1])
        }
        if let i = args.firstIndex(of: "--test-utility-image"), i + 1 < args.count {
            utility.testImage = UUID(uuidString: args[i + 1])
        }
        finderEnabled = preferences.bool(forKey: "finderEraseGuard")
        if args.contains("--enable-finder-guard"),
           preferences.object(forKey: "finderEraseGuard") == nil {
            finderEnabled = true
            preferences.set(true, forKey: "finderEraseGuard")
        }
        finder.checkAccess = { [weak self] in self?.refreshDialogAccess() ?? false }
        utility.checkAccess = finder.checkAccess
        utility.action = { [weak self] id, requested, operation, target in
            guard let self else { return }
            if id == self.utility.testImage, self.monitor?.snapshot().volume(id)?.isImage == true {
                FileHandle.standardOutput.write(Data("testUtility=\(operation.rawValue) requested=\(requested)\n".utf8))
                if requested { self.testedOperations.insert(operation) }
                if self.testedOperations == [.erase, .delete, .partition, .restore] {
                    self.utility.testImage = nil
                    FileHandle.standardOutput.write(Data("utilityTest=finished\n".utf8))
                }
                return
            }
            self.audit(.utility, operation, target, requested ? .cancelRequested : .failed)
            let detail = "磁盘工具对「\(target)」的\(operation.rawValue)操作"
            let action = operation.label(.english)
            let text = requested
                ? LocalText("已请求取消\(detail)", "Asked Disk Utility to cancel \(action) on “\(target)”.")
                : LocalText("未能取消\(detail)，请立即手动取消", "Cancel \(action) on “\(target)” in Disk Utility immediately.")
            self.warn(text, error: !requested)
            self.report()
        }
        finder.action = { [weak self] id, requested, operation, target in
            guard let self else { return }
            if id == self.finder.testImage, self.monitor?.snapshot().volume(id)?.isImage == true {
                self.finder.testImage = nil
                self.record(requested ? LocalText("访达测试盘已请求取消", "Asked Finder to cancel the test dialog.") : LocalText("访达测试盘取消失败", "Could not cancel the Finder test dialog."), warning: !requested)
                FileHandle.standardOutput.write(Data("testImageCancelRequested=\(requested)\n".utf8))
                return
            }
            self.audit(.finder, operation, target, requested ? .cancelRequested : .failed)
            let name = target
            let text = requested ? LocalText("已请求取消「\(name)」的访达抹盘窗口", "Asked Finder to cancel erasing “\(name)”.") : LocalText("无法取消「\(name)」的抹盘窗口，请立即手动取消", "Could not close the erase dialog for “\(name)”. Cancel it immediately.")
            self.warn(text)
            self.report()
        }
        if let i = args.firstIndex(of: "--protect"), i + 1 < args.count,
           let id = UUID(uuidString: args[i+1]), !saved.contains(where: { $0.id == id }) {
            // Initial setup is explicit. Never start protecting a disk based on a label.
            saved.append(SavedDrive(id: id, name: language("外置磁盘", "External drive"), enabled: true))
            persist()
        }
        startMonitoring()
        refreshLogin()
        // Only an explicit upgrade may refresh the system's cached pre-rename label.
        if args.contains("--refresh-login") && login == .enabled {
            Task { @MainActor in
                do {
                    try await SMAppService.mainApp.unregister()
                    setLogin(true)
                } catch {
                    refreshLogin()
                    if login != .enabled && login != .requiresApproval { setLogin(true) }
                }
            }
        } else if args.contains("--enable-login") && login != .enabled && login != .requiresApproval {
            setLogin(true)
        }
    }

    func startMonitoring() {
        guard monitor == nil else { return }
        monitor = DiskMonitor(protected: configured, language: language) { [weak self] event in
            DispatchQueue.main.async { self?.receive(event) }
        }
        running = monitor != nil
        if live { refreshDialogAccess() }
        finder.configure(enabled: live && finderEnabled, monitor: monitor)
        utility.configure(enabled: live && protection.enabled(.diskUtility), monitor: monitor)
        if !running {
            message(LocalText("无法连接系统的磁盘服务。", "Could not connect to the disk service."), error: true)
        } else if isError { lastNotice = nil }
        report()
    }

    private func receive(_ event: Event) {
        switch event {
        case .devices(let state):
            updateStorageDisks(state.storageVolumes)
            let newVolumes = state.mounted.filter { !$0.isImage }
            let previous = available
            let ended = Set(pauses.keys).subtracting(state.pausedUntil.keys)
            pauses = state.pausedUntil
            unmounted = state.unmounted
            ambiguous = state.ambiguousIDs
            finderTargets = state.finderTargets
            if available != newVolumes { available = newVolumes }
            releasing = state.releasing
            var updated = saved
            for i in updated.indices {
                let drive = updated[i], id = drive.id
                if ended.contains(id), drive.enabled { record(LocalText("\(drive.name) 已结束临时暂停", "Protection resumed for “\(drive.name)”.")) }
                let wasHere = previous.contains { $0.uuid == id }
                if let disk = volume(id), !ambiguous.contains(id) {
                    if drive.enabled && !wasHere { record(LocalText("\(disk.name) 已接入，防误推出已生效", "Eject protection is on for “\(disk.name)”.")) }
                    if disk.name != drive.name, drive.enabled {
                        record(LocalText("已按宗卷标识识别改名后的 \(disk.name)", "Recognized the renamed drive “\(disk.name)” by its volume ID."))
                    }
                    updated[i].name = disk.name
                } else if wasHere && volume(id) == nil && enabled.contains(id)
                            && !ended.contains(id) && pendingEject != id && releasing != id {
                    let text = LocalText("\(drive.name) 未经 Tenon 安全推出就已卸载或断开，请检查连接和数据。", "“\(drive.name)” disconnected or unmounted unexpectedly. Check the connection and your files.")
                    audit(.arbitration, .disconnect, drive.name, .detected)
                    record(text, warning: true)
                    warn(text)
                }
            }
            if updated != saved { saved = updated; persist() }
        case .blocked(let id, let kind):
            let name = saved.first(where: { $0.id == id })?.name ?? language("磁盘", "Drive")
            let now = Date()
            let text = LocalText("\(AppLanguage.chinese.time(now))  已拒绝 \(name) 的\(kind == .unmount ? "卸载" : "推出")请求",
                                 "\(AppLanguage.english.time(now))  Blocked \(kind.rawValue) request for “\(name)”.")
            audit(.arbitration, kind == .unmount ? .unmount : .eject, name, .rejected)
            warn(text, error: false)
        case .ejected(let id, let ok):
            pendingEject = nil
            let name = saved.first(where: { $0.id == id })?.name ?? language("磁盘", "Drive")
            let text = ok ? LocalText("\(name) 已安全推出，再次接入后自动保护。", "“\(name)” was ejected safely. Protection resumes on reconnect.") : LocalText("未能推出 \(name)。请检查文件占用和同盘其他受保护宗卷。", "Could not eject “\(name)”. Check for open files or other protected volumes on this drive.")
            audit(.app, .eject, name, ok ? .allowed : .cancelled)
            record(text, warning: !ok)
            message(text, error: !ok)
        }
        report()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(saved) { preferences.set(data, forKey: key) }
    }

    private func saveAndApply() {
        monitor?.update(protected: configured)
        persist()
        lastNotice = nil
        report()
    }

    func add(_ disk: DiskRecord) {
        guard !authenticating, let id = disk.uuid, candidates.contains(disk) else { return }
        saved.append(SavedDrive(id: id, name: disk.name, enabled: true))
        saveAndApply()
    }

    func enable(_ drive: SavedDrive) {
        guard !authenticating, running, releasing == nil, pendingEject == nil, !ambiguous.contains(drive.id),
              let i = saved.firstIndex(where: { $0.id == drive.id }) else { return }
        if pauses[drive.id] != nil {
            monitor?.resume(drive.id)
            lastNotice = nil
        } else if !saved[i].enabled {
            saved[i].enabled = true
            saveAndApply()
        }
    }

    func confirm(_ current: Prompt) {
        guard !authenticating, releasing == nil, pendingEject == nil else { return }
        let operation: OperationKind
        let drive: SavedDrive
        switch current {
        case .eject: apply(current); return
        case .quit: NSApp.terminate(nil); return // The app delegate gates all ordinary quit paths.
        case .pause(let d): operation = .pause; drive = d
        case .disable(let d): operation = .disable; drive = d
        case .forget(let d): operation = .forget; drive = d
        }
        let original = volume(drive.id)
        authorize(operation, drive.name) { allowed in
            guard allowed else { return }
            guard original == self.volume(drive.id), self.saved.contains(drive),
                  self.releasing == nil, self.pendingEject == nil else {
                self.message(LocalText("磁盘状态已变化，请重新确认。", "Drive status changed. Review it and try again."), error: true)
                return
            }
            self.apply(current)
        }
    }

    private func apply(_ current: Prompt) {
        switch current {
        case .pause(let drive):
            if saved.contains(drive), volume(drive.id)?.name == drive.name,
               monitor?.pauseTemporarily(drive.id) == true {
                audit(.app, .pause, drive.name, .verified)
                lastNotice = nil
            } else { message(LocalText("磁盘状态已变化，未暂停。", "Drive status changed. Protection is still on."), error: true) }
        case .disable(let drive):
            guard let i = saved.firstIndex(of: drive), !ambiguous.contains(drive.id) else {
                message(LocalText("磁盘状态已变化，请重新确认。", "Drive status changed. Review it and try again."), error: true)
                return
            }
            saved[i].enabled = false
            audit(.app, .disable, drive.name, .verified)
            saveAndApply()
        case .forget(let drive):
            guard saved.contains(drive), !ambiguous.contains(drive.id),
                  !drive.enabled || volume(drive.id) == nil else {
                message(LocalText("磁盘状态已变化，未移除保护。", "Drive status changed. The drive is still in your list."), error: true)
                return
            }
            saved.removeAll { $0.id == drive.id }
            audit(.app, .forget, drive.name, .verified)
            saveAndApply()
        case .eject(let drive):
            guard monitor != nil, enabled.contains(drive.id), volume(drive.id)?.name == drive.name,
                  !ambiguous.contains(drive.id) else {
                message(LocalText("磁盘状态已变化，请重新确认。", "Drive status changed. Review it and try again."), error: true)
                return
            }
            lastNotice = nil
            pendingEject = drive.id
            monitor?.ejectOnce(drive.id)
        case .quit: return
        }
    }

    func reveal(_ id: UUID) {
        guard let url = volume(id)?.mount, NSWorkspace.shared.open(url) else {
            message(LocalText("无法打开此磁盘，请检查连接。", "Could not open this drive. Check its connection."), error: true)
            return
        }
    }

    func refreshLogin() {
        login = SMAppService.mainApp.status
        report()
    }

    func setLogin(_ value: Bool) {
        changeSetting("登录时自动启动", to: value) { self.applyLogin(value) }
    }

    private func applyLogin(_ value: Bool) {
        let service = SMAppService.mainApp
        do {
            if value { try service.register() } else { try service.unregister() }
            lastNotice = nil
        } catch {
            message(LocalText("无法更改登录项：\(error.localizedDescription)", "Could not change the login item. \(error.localizedDescription)"), error: true)
        }
        refreshLogin()
    }

    func openLoginSettings() { SMAppService.openSystemSettingsLoginItems() }

    private func message(_ text: LocalText, error: Bool = false) {
        lastNotice = text
        isError = error
    }

    private func record(_ text: LocalText, warning: Bool = false) {
        activity.insert(Activity(text: text, warning: warning), at: 0)
        if activity.count > 12 { activity.removeLast() }
    }

    private func warn(_ text: LocalText, error: Bool = true) {
        message(text, error: error)
        flash?.cancel()
        alertActive = true
        flash = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.alertActive = false
            self?.updateIcon?()
        }
    }

    func dismissNotice() { lastNotice = nil }

    // A compact local diagnostic on stdout. Do not log disk names, file paths or identifiers.
    private func report() {
        updateIcon?()
        let verified = available.filter { disk in
            guard let id = disk.uuid, enabled.contains(id), let monitor else { return false }
            return monitor.wouldBlock(bsd: disk.bsd, kind: .unmount) == id
                && monitor.wouldBlock(bsd: disk.whole, kind: .eject) != nil
        }.count
        let text = "monitor=\(running) configured=\(enabled.count) active=\(protectedCount) verified=\(verified) loginEnabled=\(login == .enabled) loginStatus=\(login.rawValue)"
        let diagnostic = text + " finderGuard=\(finderEnabled) accessibility=\(dialogAuthorized) eligible=\(finderTargets.count)"
            + " utility=\(protection.enabled(.diskUtility)) terminal=\(protection.enabled(.terminal))"
            + " authentication=\(protection.enabled(.authentication)) history=\(protection.enabled(.history))"
        if previousReport != diagnostic {
            previousReport = diagnostic
            FileHandle.standardOutput.write(Data((diagnostic + "\n").utf8))
        }
    }
}

@MainActor
extension Model {
    var utilityStatus: String {
        guard protection.enabled(.diskUtility) else { return language("未开启", "Off") }
        if !running { return language("服务未启动", "Unavailable") }
        if !dialogAuthorized { return language("权限未生效", "Access unavailable") }
        if !ambiguous.isDisjoint(with: enabled) { return language("标识冲突", "ID conflict") }
        if saved.contains(where: { enabled.contains($0.id) && hasNamesake($0) }) { return language("盘名冲突", "Duplicate name") }
        return protectedCount > 0 ? language("已开启", "On") : language("待命", "Standby")
    }

    private func authorize(_ operation: OperationKind, _ target: String,
                           then: @escaping @MainActor (Bool) -> Void) {
        guard !authenticating else { then(false); return }
        guard protection.enabled(.authentication) else { then(true); return }
        authenticating = true
        let targetLabel = GuardEvent.localizedTarget(GuardEvent.safeLabel(target), for: operation, source: .app, language: language)
        let reason = language("Tenon 请求\(operation.rawValue) · \(targetLabel)",
                              "\(operation.label(.english)) · \(targetLabel)")
        let reply: @MainActor (Bool) -> Void = { [weak self] allowed in
            guard let self else { return }
            self.authenticating = false
            if !allowed {
                self.audit(.app, operation, target, .denied)
                self.message(LocalText("验证未通过，原有保护保持不变。", "Verification failed or was cancelled. Protection is unchanged."), error: true)
            }
            then(allowed)
        }
        #if DEBUG
        if let testVerifier { testVerifier(reason, reply); return }
        #endif
        OwnerVerification.verify(reason, language: language, completion: reply)
    }

    func requestTermination(reply: @escaping @MainActor (Bool) -> Void) -> NSApplication.TerminateReply {
        guard !authenticating, releasing == nil, pendingEject == nil else { return .terminateCancel }
        let targets = saved.filter { enabled.contains($0.id) }.map(\.name).joined(separator: "、")
        let target = targets.isEmpty ? "Tenon" : targets
        guard protection.enabled(.authentication) else {
            audit(.app, .quit, target, .verified)
            return .terminateNow
        }
        // Return .terminateLater before even an immediate policy failure can reply.
        Task { @MainActor in
            self.authorize(.quit, target) { allowed in
                let confirmed = allowed && self.releasing == nil && self.pendingEject == nil
                if confirmed { self.audit(.app, .quit, target, .verified) }
                reply(confirmed)
            }
        }
        return .terminateLater
    }

    private func changeSetting(_ title: String, to value: Bool, then: @escaping @MainActor () -> Void) {
        guard !authenticating else { return }
        guard !value else { then(); return }
        authorize(.settings, "关闭" + title) { allowed in
            guard allowed else { return }
            self.audit(.app, .settings, "关闭" + title, .verified)
            self.lastNotice = nil
            then()
        }
    }

    func setFeature(_ feature: Feature, to value: Bool) {
        guard feature == .enhanced || protection.enabled(.enhanced),
              protection.enabled(feature) != value else { return }
        changeSetting(feature.title, to: value) {
            self.protection.set(feature, to: value, defaults: self.preferences)
            if feature == .diskUtility || feature == .enhanced {
                self.utility.configure(enabled: self.live && self.protection.enabled(.diskUtility),
                                       monitor: self.monitor)
                self.refreshDialogAccess()
            }
            self.report()
        }
    }

    func integrateTerminal() {
        guard live, !authenticating else { return }
        do {
            let backup = try TerminalProfile().install()
            if let backup { message(LocalText("已备份到 ~/\(backup.lastPathComponent)。新开终端后生效。", "Backed up to ~/\(backup.lastPathComponent). Open a new terminal to enable checks.")) }
            else { message(LocalText("已配置，请新开终端。", "Configured. Open a new terminal to enable checks.")) }
        } catch { message(LocalText("无法安全接入，请检查安装位置和 ~/.zshrc。", "Setup failed. Check the app location and ~/.zshrc."), error: true) }
        profileStatus = TerminalProfile().status()
    }

    func refreshPage() {
        guard live else { return }
        if settingsPage == .general || settingsPage == .enhanced { refreshDialogAccess() }
        if settingsPage == .history {
            do {
                let items = try journal.events()
                if history != items { history = items }
            } catch { message(LocalText("无法读取本机操作记录。", "Could not read the local safety log."), error: true) }
        }
        if settingsPage == .enhanced && Date().timeIntervalSince(lastProfileCheck) > 1 {
            lastProfileCheck = Date()
            profileStatus = TerminalProfile().status()
        }
    }

    private func audit(_ source: GuardEvent.Source, _ operation: OperationKind, _ target: String,
                       _ outcome: GuardEvent.Outcome) {
        guard live, protection.enabled(.history) else { return }
        do { history = try journal.append(GuardEvent(source, operation, target, outcome)) }
        catch { message(LocalText("写入本机操作记录失败。", "Could not save the safety log."), error: true) }
    }

    func clearHistory() {
        guard live, !authenticating else { return }
        authorize(.settings, "清除危险操作记录") { allowed in
            guard allowed else { return }
            do {
                try self.journal.clear()
                self.history = []
            } catch { self.message(LocalText("未能清除本机记录。", "Could not clear the safety log."), error: true) }
        }
    }
}
