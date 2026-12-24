// SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
import AnchorCore
import AppKit
import ApplicationServices

/// Finder and Disk Utility use the same macOS permission for this running process.
@MainActor
struct DialogAccess {
    let isTrusted: @MainActor () -> Bool
    let request: @MainActor () -> Void
    let reset: @MainActor () async -> Bool

    static let system = DialogAccess(isTrusted: { AXIsProcessTrusted() }, request: {
        // The system prompt is asynchronous. Only a subsequent trust check can grant access.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }, reset: {
        // Only an explicit confirmation in Settings can reach this recovery path.
        guard Bundle.main.bundleIdentifier == Protection.domain, !AXIsProcessTrusted() else { return false }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        task.arguments = ["reset", "Accessibility", Protection.domain]
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        return await withCheckedContinuation { reply in
            task.terminationHandler = { process in
                reply.resume(returning: process.terminationReason == .exit && process.terminationStatus == 0)
            }
            do { try task.run() }
            catch { reply.resume(returning: false) }
        }
    })
}

/// Each instance watches only one system application. The Disk Arbitration queue never waits for AX.
@MainActor
final class DialogGuard {
    enum Source {
        case finder, utility
        var identifier: String { self == .finder ? "com.apple.finder" : "com.apple.DiskUtility" }
        var path: String {
            self == .finder ? "/System/Library/CoreServices/Finder.app"
                : "/System/Applications/Utilities/Disk Utility.app"
        }
    }
    let source: Source
    init(_ source: Source) { self.source = source }

    private var monitor: DiskMonitor?
    private var timer: Task<Void, Never>?
    private var scan: Task<Inspection, Never>?
    private var testProgress = ""
    private var observer: AXObserver?
    private var pid: pid_t?
    private var lastAction = Date.distantPast
    var checkAccess: (() -> Bool)?
    var action: ((UUID, Bool, OperationKind, String) -> Void)?
    var testImage: UUID?

    func configure(enabled: Bool, monitor: DiskMonitor?) {
        timer?.cancel()
        scan?.cancel()
        scan = nil
        detach()
        self.monitor = enabled ? monitor : nil
        guard enabled, monitor != nil else { return }
        timer = Task { [weak self] in
            while let self, !Task.isCancelled {
                self.refresh()
                // Some versions miss the sheet notification. While inactive, check less often.
                let active = self.pid != nil && self.pid == NSWorkspace.shared.frontmostApplication?.processIdentifier
                try? await Task.sleep(for: active ? .milliseconds(250) : .seconds(1))
            }
        }
    }

    private func refresh() {
        guard let monitor else { return }
        guard checkAccess?() == true, let app = NSRunningApplication.runningApplications(withBundleIdentifier: source.identifier)
                .first(where: { $0.bundleURL?.path == source.path }),
              app.processIdentifier > 0,
              !(source == .finder ? monitor.finderTargets(includingTestImage: testImage)
                                  : monitor.utilityTargets(includingTestImage: testImage)).isEmpty else {
            detach()
            return
        }
        if pid != app.processIdentifier {
            detach()
            attach(app.processIdentifier)
        }
        inspect()
    }

    private func attach(_ appPID: pid_t) {
        pid = appPID
        var result: AXObserver?
        let err = AXObserverCreate(appPID, { _, _, _, context in
            guard let context else { return }
            // This observer's source is scheduled only on the main run loop.
            MainActor.assumeIsolated {
                Unmanaged<DialogGuard>.fromOpaque(context).takeUnretainedValue().inspect()
            }
        }, &result)
        guard err == .success, let result else { return }
        let app = AXUIElementCreateApplication(appPID)
        let context = Unmanaged.passUnretained(self).toOpaque()
        for name in [kAXSheetCreatedNotification, kAXWindowCreatedNotification,
                     kAXFocusedWindowChangedNotification, kAXApplicationActivatedNotification] {
            AXObserverAddNotification(result, app, name as CFString, context)
        }
        observer = result
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(result), .commonModes)
    }

    private func detach() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
        pid = nil
        scan?.cancel()
    }

    private func inspect() {
        guard let pid, let monitor, scan == nil,
              let owner = NSRunningApplication(processIdentifier: pid),
              owner.bundleIdentifier == source.identifier, owner.bundleURL?.path == source.path,
              Date().timeIntervalSince(lastAction) > 0.65 else { return }
        let work = Task.detached(priority: .userInitiated) { [testImage, source] in
            if source == .utility {
                return UtilityDialog.inspect(pid: pid, monitor: monitor, testImage: testImage)
            }
            return FormatDialog.inspect(pid: pid, monitor: monitor, testImage: testImage)
        }
        scan = work
        Task { [weak self] in
            let result = await work.value
            guard let self, self.scan == work else { return }
            self.scan = nil
            guard !work.isCancelled, self.pid == pid else { return }
            switch result {
            case .skipped(let stage):
                // Only image test mode emits diagnostics. Never log UI contents.
                if self.testImage != nil, self.testProgress != stage {
                    self.testProgress = stage
                    FileHandle.standardOutput.write(Data("\(self.source)Test=\(stage)\n".utf8))
                }
            case .cancel(let id, let requested, let operation, let target):
                self.lastAction = Date()
                self.action?(id, requested, operation, target)
            }
        }
    }
}

enum Inspection: Sendable {
    case skipped(String)
    case cancel(UUID, Bool, OperationKind, String)
}

extension AXUIElement {
    func attribute(_ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, key as CFString, &value) == .success else { return nil }
        return value
    }

    func element(_ key: String) -> AXUIElement? {
        guard let value = attribute(key), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    func string(_ key: String) -> String { attribute(key) as? String ?? "" }
    func belongs(to owner: pid_t) -> Bool {
        var process: pid_t = 0
        return AXUIElementGetPid(self, &process) == .success && owner == process
    }
    var axRole: String { string(kAXRoleAttribute) }
    var label: String {
        let title = string(kAXTitleAttribute)
        return title.isEmpty ? string(kAXDescriptionAttribute) : title
    }
}

enum FormatDialog {
    // Finder can have a focused sheet without being the system's active app.
    // Accept only a Finder sheet, never a generic window or a global keyboard action.
    static func focusedSheet(_ app: AXUIElement) -> AXUIElement? {
        if let window = app.element(kAXFocusedWindowAttribute) {
            if window.axRole == kAXSheetRole { return window }
            // Inspect direct children only, never walk through the Finder file browser.
            let children = window.attribute(kAXChildrenAttribute) as? [AXUIElement] ?? []
            let sheets = children.prefix(20).filter { $0.axRole == kAXSheetRole }
            if sheets.count > 1 { return nil }
            if let sheet = sheets.first { return sheet }
        }
        // SwiftUI can expose the sheet as an ancestor of its focused name field.
        var focus = app.element(kAXFocusedUIElementAttribute)
        for _ in 0..<7 {
            guard let node = focus else { break }
            let role = node.axRole
            if role == kAXSheetRole { return node }
            guard [kAXTextFieldRole, kAXGroupRole, kAXButtonRole, kAXRadioButtonRole,
                   kAXRadioGroupRole].contains(role) else { break }
            focus = node.element(kAXParentAttribute)
        }
        // A standalone SwiftUI sheet can be listed separately when focus has moved.
        // Read only window roles. Do not enumerate the contents of ordinary windows.
        guard let windows = app.attribute(kAXWindowsAttribute) as? [AXUIElement],
              windows.count <= 20 else { return nil }
        let sheets = windows.filter { $0.axRole == kAXSheetRole }
        return sheets.count == 1 ? sheets.first : nil
    }

    static func inspect(pid: pid_t, monitor: DiskMonitor, testImage: UUID?) -> Inspection {
        guard !Task.isCancelled else { return .skipped("stopped") }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        guard let sheet = focusedSheet(app), sheet.belongs(to: pid) else { return .skipped("waitingForSheet") }
        var nodes = [(sheet, 0)], fields = [AXUIElement](), buttons = [(String, AXUIElement)]()
        var count = 0, formats = 0
        while let (element, depth) = nodes.popLast() {
            count += 1
            guard depth <= 6, count <= 64, !Task.isCancelled else { return .skipped("depthLimit") }
            if element.string(kAXIdentifierAttribute) == "DiskFormatPicker:" {
                formats += 1
                continue
            }
            switch element.axRole {
            case kAXButtonRole: buttons.append((element.label, element))
            case kAXTextFieldRole: fields.append(element)
            case kAXStaticTextRole, kAXCheckBoxRole, kAXRadioButtonRole: break
            default:
                let children = element.attribute(kAXChildrenAttribute) as? [AXUIElement] ?? []
                guard children.count <= 48 else { return .skipped("childLimit") }
                nodes.append(contentsOf: children.map { ($0, depth + 1) })
            }
        }
        guard formats == 1, fields.count == 1, let field = fields.first else { return .skipped("notFormatSheet") }
        let originalName = field.string(kAXPlaceholderValueAttribute)
        let dialog = FinderEraseSheet(title: sheet.string(kAXTitleAttribute), placeholders: [originalName],
                                      formatPickerCount: formats, buttons: buttons.map(\.0))
        let targets = monitor.finderTargets(includingTestImage: testImage)
        guard targets[originalName] != nil else { return .skipped("differentTarget") }
        guard let match = dialog.match(targets: targets) else { return .skipped("titleOrButtons") }
        guard let cancel = buttons.first(where: { $0.0 == match.cancel })?.1,
              let current = focusedSheet(app), CFEqual(sheet, current),
              sheet.string(kAXTitleAttribute) == dialog.title,
              field.string(kAXPlaceholderValueAttribute) == originalName, cancel.belongs(to: pid),
              cancel.axRole == kAXButtonRole, cancel.label == match.cancel,
              cancel.attribute(kAXEnabledAttribute) as? Bool == true else { return .skipped("sheetChanged") }
        if let declared = sheet.element(kAXCancelButtonAttribute), !CFEqual(declared, cancel) {
            return .skipped("cancelMismatch")
        }
        guard dialog.match(targets: monitor.finderTargets(includingTestImage: testImage)) == match,
              !Task.isCancelled else { return .skipped("targetChanged") }
        let result = AXUIElementPerformAction(cancel, kAXPressAction as CFString)
        return .cancel(match.id, result == .success, .erase, originalName)
    }
}
