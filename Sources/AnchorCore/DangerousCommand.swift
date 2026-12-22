// SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
import Foundation

/// Recognizes a strict subset of macOS utilities. Only retain the destination.
/// No shell parsing, command execution or input paths in the event history.
public struct DangerousCommand: Equatable, Sendable {
    public let operation: OperationKind
    public let target: String

    public init?(_ tool: String, _ args: [String]) {
        let lower = args.map { $0.lowercased() }
        var destination: String?
        let kind: OperationKind
        switch tool {
        case "diskutil":
            let start = lower.prefix { ["quiet", "-quiet", "-plist", "-verbose"].contains($0) }.count
            guard start < lower.count else { return nil }
            let first = lower[start]
            let apfs = first == "apfs" || first == "ap"
            let offset = start + (apfs ? 2 : 1)
            guard lower.count > offset else { return nil }
            let verb = lower[offset - 1].replacingOccurrences(of: "-", with: "")
            let rest = args.dropFirst(offset)
            switch verb {
            case "erasevolume", "erasevol", "erasedisk", "erase", "reformat", "zerodisk",
                 "randomdisk", "secureerase", "eraseoptical":
                kind = .erase
                destination = rest.last
            case "partitiondisk", "partition", "splitpartition", "resizevolume", "resizecontainer",
                 "resize", "createcontainer", "create", "mergepartitions":
                kind = .partition
                destination = rest.first(where: Self.isDevice) ?? rest.first
            case "deletevolume", "deletevolumegroup", "deletecontainer", "delete":
                guard apfs else { return nil }
                kind = .delete
                destination = rest.first(where: Self.isDevice) ?? rest.first
            case "unmount", "umount", "unmountdisk", "umountdisk":
                guard lower.contains("force") || lower.contains("-force") else { return nil }
                kind = .unmount
                destination = rest.last
            default: return nil
            }
        case "dd":
            guard let raw = args.last(where: { $0.hasPrefix("of=") }) else { return nil }
            let path = String(raw.dropFirst(3))
            guard path.hasPrefix("/dev/"), Self.isDevice(path) else { return nil }
            kind = .write
            destination = path
        case "asr":
            guard lower.first == "restore" || lower.first == "restoreexact" else { return nil }
            kind = .restore
            for (i, flag) in lower.enumerated() {
                if ["--target", "-target", "-t"].contains(flag), i + 1 < args.count { destination = args[i+1] }
                if flag.hasPrefix("--target=") { destination = String(args[i].dropFirst(9)) }
            }
        case "newfs_apfs", "newfs_hfs", "newfs_exfat", "newfs_msdos":
            guard !args.isEmpty else { return nil }
            kind = .format
            destination = args.last
        case "gpt":
            guard let verb = lower.first(where: {
                ["create", "destroy", "remove", "add", "resize", "recover", "restore"].contains($0)
            }) else { return nil }
            kind = verb == "restore" ? .restore : .partition
            destination = args.last
        default: return nil
        }
        operation = kind
        target = Self.targetLabel(destination)
    }

    private static func isDevice(_ text: String) -> Bool {
        text.wholeMatch(of: #/(?:\/dev\/)?r?disk[0-9]+(?:s[0-9]+)*/#) != nil
    }

    private static func targetLabel(_ raw: String?) -> String {
        guard let raw else { return "未知目标" }
        if isDevice(raw) || UUID(uuidString: raw) != nil || raw == "/" { return raw }
        if raw.hasPrefix("/Volumes/") {
            let name = raw.dropFirst(9).prefix(while: { $0 != "/" })
            if !name.isEmpty && name != "." && name != ".." { return GuardEvent.safeLabel(String(name)) }
        }
        return "未知目标"
    }
}
