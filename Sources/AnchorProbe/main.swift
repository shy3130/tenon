// SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
import AnchorCore
import Foundation

// Diagnostics for development. Not packaged in the app.
guard CommandLine.arguments.count >= 2, let id = UUID(uuidString: CommandLine.arguments[1])
else { fatalError("Expected a volume UUID") }
@Sendable func emit(_ line: String) {
    FileHandle.standardOutput.write(Data((line + "\n").utf8))
}
guard let monitor = DiskMonitor(protected: [id], send: { event in
    switch event {
    case .blocked(let id, let kind): emit("BLOCK \(id) \(kind.rawValue)")
    case .ejected(let id, let ok): emit("EJECT \(id) \(ok)")
    case .devices: break
    }
}) else { fatalError("No Disk Arbitration session") }

for _ in 0..<100 {
    if monitor.snapshot().volume(id) != nil { break }
    Thread.sleep(forTimeInterval: 0.05)
}
let initial = monitor.snapshot()
guard let disk = initial.volume(id) else { emit("Not mounted"); exit(1) }
emit("READY \(id) \(disk.name) \(disk.bsd) \(disk.whole) \(disk.isImage ? "image" : "physical")")
for bsd in [disk.bsd, disk.whole] + CommandLine.arguments.dropFirst(2) {
    emit("\(bsd) unmount=\(monitor.wouldBlock(bsd: bsd, kind: .unmount) == id) eject=\(monitor.wouldBlock(bsd: bsd, kind: .eject) == id)")
}
// Only accept interactive test commands for a temporary disk image.
guard disk.isImage && disk.name.hasPrefix("AnchorLab-") else { exit(0) }
while let line = readLine() {
    switch line {
    case "quit": exit(0)
    case "pause": monitor.update(protected: []); emit("PAUSED")
    case "temporary":
        emit(monitor.pauseTemporarily(id) ? "TEMPORARY" : "UNAVAILABLE")
    case "inspect":
        let s = monitor.snapshot()
        emit("INSPECT mounted=\(s.volume(id) != nil) paused=\(s.pausedUntil[id] != nil) eligible=\(s.finderTargets.values.contains(id))")
    case "resume": monitor.update(protected: [id]); emit("RESUMED")
    case "eject":
        if let current = monitor.snapshot().volume(id), current.isImage, current.name.hasPrefix("AnchorLab-") {
            monitor.ejectOnce(id)
        } else { emit("NOT-AN-IMAGE") }
    case "status":
        let s = monitor.snapshot()
        emit("STATUS mounted=\(s.volume(id) != nil) protected=\(s.protected.contains(id)) bypass=\(s.releasing != nil)")
    default: break
    }
}
