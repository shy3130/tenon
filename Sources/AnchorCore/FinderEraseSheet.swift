// SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
import Foundation

/// Metadata from one Finder sheet. The editable new name is deliberately never read.
public struct FinderEraseSheet: Sendable {
    public let title: String
    public let placeholders: [String]
    public let formatPickerCount: Int
    public let buttons: [String]

    public init(title: String, placeholders: [String], formatPickerCount: Int, buttons: [String]) {
        self.title = title
        self.placeholders = placeholders
        self.formatPickerCount = formatPickerCount
        self.buttons = buttons
    }

    public struct Match: Equatable, Sendable {
        public let id: UUID
        public let cancel: String
    }

    public func match(targets: [String: UUID]) -> Match? {
        guard formatPickerCount == 1, placeholders.count == 1,
              let name = placeholders.first, !name.isEmpty, let id = targets[name] else { return nil }
        let patterns: [(String, String, [String])] = [
            ("取消", "抹掉", ["抹掉磁盘“\(name)”", "抹掉“\(name)”", "抹掉磁盘「\(name)」"]),
            ("Cancel", "Erase", ["Erase Disk “\(name)”", "Erase “\(name)”",
                                 "Erase Disk \"\(name)\"", "Erase \"\(name)\""])
        ]
        for (cancel, erase, titles) in patterns {
            // Some Finder builds expose the window title only in the window list.
            guard title.isEmpty || titles.contains(title) else { continue }
            if buttons.filter({ $0 == cancel }).count == 1,
               buttons.filter({ $0 == erase }).count == 1 {
                return Match(id: id, cancel: cancel)
            }
        }
        return nil
    }
}
