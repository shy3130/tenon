// SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
import Foundation

public enum LanguageChoice: String, CaseIterable, Sendable {
    case system
    case chinese = "zh-Hans"
    case english = "en"

    public static let key = "interfaceLanguage"
    public init(defaults: UserDefaults?) {
        self = defaults?.string(forKey: Self.key).flatMap(Self.init(rawValue:)) ?? .system
    }

    public func resolve(_ preferred: [String] = Locale.preferredLanguages) -> AppLanguage {
        switch self {
        case .chinese: return .chinese
        case .english: return .english
        case .system:
            for identifier in preferred {
                switch Locale.Language(identifier: identifier).languageCode?.identifier {
                case "zh": return .chinese
                case "en": return .english
                default: continue
                }
            }
            return .english
        }
    }

    public func label(_ language: AppLanguage) -> String {
        switch self {
        case .system: language("跟随系统", "System Default")
        case .chinese: "简体中文"
        case .english: "English"
        }
    }
}

public enum AppLanguage: Sendable, CaseIterable {
    case chinese, english

    public var locale: Locale { Locale(identifier: self == .chinese ? "zh-Hans" : "en") }
    public func callAsFunction(_ chinese: String, _ english: String) -> String {
        self == .chinese ? chinese : english
    }

    public func time(_ date: Date, withDate: Bool = false) -> String {
        date.formatted(Date.FormatStyle(date: withDate ? .numeric : .omitted,
                                        time: withDate ? .standard : .shortened, locale: locale))
    }

    public func target(_ value: String) -> String {
        value == "未知目标" ? self("未知目标", "Unknown target") : value
    }
}

// Keep the original raw values for disk history written by Tenon 1.5.
// Only translate known fields. A disk name must never be interpreted as UI text.
public extension OperationKind {
    func label(_ language: AppLanguage) -> String {
        guard language == .english else { return rawValue }
        return switch self {
        case .erase: "Erase"
        case .partition: "Repartition"
        case .delete: "Delete volume"
        case .restore: "Restore"
        case .write: "Write to device"
        case .format: "Format"
        case .unmount: "Unmount"
        case .eject: "Eject"
        case .pause: "Pause protection"
        case .disable: "Turn off protection"
        case .forget: "Remove drive"
        case .quit: "Quit Tenon"
        case .settings: "Change settings"
        case .disconnect: "Unexpected disconnect"
        }
    }
}

public extension Feature {
    func label(_ language: AppLanguage) -> String {
        guard language == .english else { return title }
        return switch self {
        case .enhanced: "Enhanced Protection"
        case .diskUtility: "Disk Utility protection"
        case .terminal: "Terminal safeguards"
        case .authentication: "Touch ID verification"
        case .history: "Safety log"
        }
    }
}

public extension GuardEvent.Source {
    func label(_ language: AppLanguage) -> String {
        guard language == .english else { return rawValue }
        return switch self {
        case .finder: "Finder"
        case .utility: "Disk Utility"
        case .terminal: "Terminal"
        case .arbitration: "Disk Arbitration"
        case .app: "Tenon"
        }
    }
}

public extension GuardEvent.Outcome {
    func label(_ language: AppLanguage) -> String {
        guard language == .english else { return rawValue }
        return switch self {
        case .rejected: "Blocked"
        case .verified: "Confirmed"
        case .denied: "Not verified"
        case .allowed: "Allowed"
        case .cancelRequested: "Cancel requested"
        case .failed: "Cancel failed"
        case .cancelled: "Cancelled"
        case .detected: "Detected"
        }
    }
}

public extension GuardEvent {
    func targetLabel(_ language: AppLanguage) -> String {
        Self.localizedTarget(target, for: operation, source: source, language: language)
    }

    static func localizedTarget(_ target: String, for operation: OperationKind, source: Source, language: AppLanguage) -> String {
        if source == .terminal { return language.target(target) }
        guard operation == .settings, language == .english else { return target }
        if target == "清除危险操作记录" { return "Clear safety log" }
        if target == "关闭登录时自动启动" { return "Turn off launch at login" }
        if target == "关闭访达抹盘防护" { return "Turn off Finder erase protection" }
        if let key = Feature.allCases.first(where: { target == "关闭" + $0.title }) {
            return "Turn off " + key.label(language)
        }
        return target
    }
}
