// SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
import AnchorCore
import ApplicationServices
import Foundation

enum UtilityDialog {
    private struct Candidate {
        let match: UtilitySheet.Match
        let cancel: AXUIElement
    }

    private static func candidate(_ sheet: AXUIElement, pid: pid_t, targets: [String: UUID]) -> Candidate? {
        guard sheet.belongs(to: pid), sheet.axRole == kAXSheetRole else { return nil }
        var nodes = [(sheet, 0)]
        var titles = [sheet.string(kAXTitleAttribute)], buttons = [(String, AXUIElement)]()
        var count = 0
        while let (element, depth) = nodes.popLast() {
            count += 1
            guard !Task.isCancelled, depth <= 6, count <= 96 else { return nil }
            switch element.axRole {
            case kAXButtonRole: buttons.append((element.label, element))
            case kAXStaticTextRole:
                titles.append(element.string(kAXValueAttribute))
                titles.append(element.label)
            case kAXSheetRole, kAXGroupRole, kAXScrollAreaRole, kAXSplitGroupRole:
                let children = element.attribute(kAXChildrenAttribute) as? [AXUIElement] ?? []
                guard children.count <= 64 else { return nil }
                nodes.append(contentsOf: children.map { ($0, depth + 1) })
            default: break // No editable values, source volume or file names.
            }
        }
        let dialog = UtilitySheet(questions: titles, buttons: buttons.map(\.0))
        guard let match = dialog.match(targets: targets),
              let cancel = buttons.first(where: { $0.0 == match.cancel })?.1,
              cancel.belongs(to: pid), cancel.attribute(kAXEnabledAttribute) as? Bool == true else { return nil }
        if let declared = sheet.element(kAXCancelButtonAttribute), !CFEqual(declared, cancel) { return nil }
        return Candidate(match: match, cancel: cancel)
    }

    static func inspect(pid: pid_t, monitor: DiskMonitor, testImage: UUID?) -> Inspection {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        guard !Task.isCancelled, let sheet = FormatDialog.focusedSheet(app) else { return .skipped("waitingForSheet") }
        guard let first = candidate(sheet, pid: pid, targets: monitor.utilityTargets(includingTestImage: testImage))
        else { return .skipped("noMatch") }
        guard let current = FormatDialog.focusedSheet(app), CFEqual(current, sheet),
              let second = candidate(current, pid: pid, targets: monitor.utilityTargets(includingTestImage: testImage)),
              first.match == second.match, CFEqual(first.cancel, second.cancel),
              second.cancel.axRole == kAXButtonRole, second.cancel.label == second.match.cancel,
              monitor.utilityTargets(includingTestImage: testImage)[first.match.target] == first.match.id,
              !Task.isCancelled else { return .skipped("targetChanged") }
        let requested = AXUIElementPerformAction(second.cancel, kAXPressAction as CFString) == .success
        return .cancel(first.match.id, requested, first.match.operation, first.match.target)
    }
}
