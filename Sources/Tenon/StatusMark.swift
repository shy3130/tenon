// SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
import AppKit

/// The system symbols keep the menu bar fine-lined at its native display scale.
enum StatusMark: CaseIterable, Sendable {
    case protected, paused, offline, releasing, attention

    private var symbol: String {
        switch self {
        case .protected: "externaldrive.badge.checkmark"
        case .paused: "externaldrive"
        case .offline: "externaldrive.badge.questionmark"
        case .releasing: "eject"
        case .attention: "externaldrive.badge.exclamationmark"
        }
    }

    var image: NSImage {
        let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "externaldrive", accessibilityDescription: nil)!
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .thin, scale: .medium)
        let template = icon.withSymbolConfiguration(config) ?? icon
        template.isTemplate = true
        return template
    }
}
