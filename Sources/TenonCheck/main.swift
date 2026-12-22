// SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
import AnchorCore
import Foundation
import Darwin

private let preferences = UserDefaults(suiteName: Protection.domain)
private let language = LanguageChoice(defaults: preferences).resolve()

// This process only returns a decision. The caller retains its original argument vector and stdin.
private func confirm(_ request: DangerousCommand) -> Bool {
    guard let terminal = fopen("/dev/tty", "r+") else { return false }
    defer { fclose(terminal) }
    let fd = fileno(terminal)
    guard isatty(fd) == 1, tcgetpgrp(fd) == getpgrp() else { return false }
    let challenge = String(Int.random(in: 1000...9999))
    let prompt = language("可能导致数据丢失。输入 \(challenge) 继续，直接回车取消：",
                          "Risk of data loss. Type \(challenge) to continue or press Return to cancel. ")
    let message = "\nTenon  ·  \(request.operation.label(language))  ·  \(language.target(request.target))\n\(prompt)"
    guard fputs(message, terminal) >= 0, fflush(terminal) == 0 else { return false }
    var line = [CChar](repeating: 0, count: 32)
    guard fgets(&line, Int32(line.count), terminal) != nil, tcgetpgrp(fd) == getpgrp() else { return false }
    return line.withUnsafeBufferPointer { String(cString: $0.baseAddress!) } == challenge + "\n"
}

@MainActor private func check() -> Int32 {
    guard CommandLine.arguments.count == 2 else { return 2 }
    let data = FileHandle.standardInput.readDataToEndOfFile()
    let config = Protection(defaults: preferences)
    guard config.enabled(.terminal) else { return 0 }
    guard data.count <= 1_048_576, data.last == 0 else { return 2 }
    let arguments = data.dropLast().split(separator: 0, omittingEmptySubsequences: false)
        .map { String(decoding: $0, as: UTF8.self) }
    guard let danger = DangerousCommand(CommandLine.arguments[1], arguments) else { return 0 }
    let allowed = confirm(danger)
    if config.enabled(.history) {
        do {
            try EventStore().append(GuardEvent(.terminal, danger.operation, danger.target,
                                               allowed ? .allowed : .cancelled))
        } catch { fputs(language("Tenon 未能写入本机记录。\n", "Tenon could not save the safety log.\n"), stderr) }
    }
    if !allowed { fputs(language("Tenon 已取消命令。\n", "Tenon cancelled the command.\n"), stderr) }
    return allowed ? 0 : 1
}

// Read-only diagnostic for checking app/helper language agreement without a disk command.
if CommandLine.arguments.dropFirst() == ["--print-language"] {
    print(language("zh-Hans", "en"))
    exit(0)
}
if CommandLine.arguments.dropFirst() == ["--install-zsh"] {
    do {
        if let file = try TerminalProfile().install() {
            print(language("已备份到 \(file.path)，请新开终端。", "Backed up to \(file.path). Open a new terminal."))
        } else { print(language("已配置，无需重复接入。", "Already configured.")) }
        exit(0)
    } catch {
        fputs(language("Tenon 无法安全接入 ~/.zshrc，请检查安装位置和配置文件。\n",
                       "Tenon could not configure ~/.zshrc. Check the app location and your profile.\n"), stderr)
        exit(2)
    }
}
exit(check())
