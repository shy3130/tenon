// SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
import Foundation

/// Only fixed, read-only questions and buttons from a single Disk Utility sheet.
/// Never search its description, editable fields, source picker or a partial name.
public struct UtilitySheet: Sendable {
    public struct Match: Equatable, Sendable {
        public let id: UUID
        public let target: String
        public let operation: OperationKind
        public let cancel: String
    }
    let questions: [String]
    let buttons: [String]

    public init(questions: [String], buttons: [String]) {
        self.questions = questions.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        self.buttons = buttons
    }

    private struct Rule {
        let prefix: String
        let suffix: String
        let operation: OperationKind
        let buttons: Set<String>
        let cancel: String

        init(_ phrase: String, _ operation: OperationKind, _ actions: Set<String>) {
            let parts = phrase.components(separatedBy: "%@")
            prefix = parts[0]
            suffix = parts[1]
            self.operation = operation
            buttons = actions
            cancel = phrase.hasSuffix("？") ? "取消" : "Cancel"
        }
    }
    private static let rules: [Rule] = [
        Rule("要抹掉“%@”吗？", .erase, ["抹掉"]),
        Rule("抹掉“%@”？", .erase, ["抹掉"]),
        Rule("抹掉APFS宗卷组“%@”？", .erase, ["抹掉", "抹掉宗卷组"]),
        Rule("恢复到“%@”？", .restore, ["恢复"]),
        Rule("分区设备“%@”？", .partition, ["应用", "分区"]),
        Rule("删除APFS宗卷“%@”？", .delete, ["删除"]),
        Rule("删除APFS宗卷组“%@”？", .delete, ["删除", "删除宗卷组"]),
        Rule("删除宗卷“%@”？", .delete, ["删除"]),
        Rule("Erase “%@”?", .erase, ["Erase"]),
        Rule("Erase APFS volume group “%@”?", .erase, ["Erase", "Erase Volume Group"]),
        Rule("Restore to “%@”?", .restore, ["Restore"]),
        Rule("Partition device “%@”?", .partition, ["Apply", "Partition"]),
        Rule("Delete APFS volume “%@”?", .delete, ["Delete"]),
        Rule("Delete APFS volume group “%@”?", .delete, ["Delete", "Delete Volume Group"]),
        Rule("Delete volume “%@”?", .delete, ["Delete"])
    ]

    public func match(targets: [String: UUID]) -> Match? {
        let cancels = buttons.filter { $0 == "取消" || $0 == "Cancel" }
        guard cancels.count == 1, let cancel = cancels.first else { return nil }
        var match: Match?
        for title in Set(questions) {
            guard let rule = Self.rules.first(where: { title.hasPrefix($0.prefix) }) else { continue }
            let rest = title.dropFirst(rule.prefix.count)
            guard let end = rest.firstIndex(of: "”"), rest[end...].hasPrefix(rule.suffix),
                  rule.cancel == cancel, !rule.buttons.isDisjoint(with: buttons) else { return nil }
            let name = String(rest[..<end])
            guard !name.isEmpty, !name.contains("“"), let id = targets[name] else { return nil }
            let result = Match(id: id, target: name, operation: rule.operation, cancel: cancel)
            if let match, match != result { return nil }
            match = result
        }
        return match
    }
}
