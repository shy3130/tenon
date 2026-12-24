// SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
#if DEBUG
import AppKit
import SwiftUI
import AnchorCore

@MainActor
func renderPanelSamples() throws {
    try checkMenuRouting()
    guard let monitor = DiskMonitor(protected: [], send: { _ in }) else { exit(2) }
    let domain = "local.tenon.preview.\(UUID().uuidString)"
    let preferences = UserDefaults(suiteName: domain)!
    defer { preferences.removePersistentDomain(forName: domain) }
    let model = Model(preferences: preferences)
    precondition(model.languageChoice == .system)
    model.setLanguage(.chinese)
    for _ in 0..<30 {
        if monitor.snapshot().mounted.contains(where: { !$0.isImage }) { break }
        Thread.sleep(forTimeInterval: 0.05)
    }

    let snapshot = monitor.snapshot()
    let storage = checkStorage(model, snapshot)
    let internalOnly = storage.filter { !$0.disk.external }
    let volumes = storage.map(\.disk).filter { snapshot.mounted.contains($0) }
    checkVerification(volumes)
    model.preparePreview(volumes, storage: storage)
    let panel = Panel(model: model) { _ in }
    try capture(panel, "panel-day")
    try capture(panel, "panel-night", dark: true)
    if let drive = model.saved.first {
        model.panelPrompt = .eject(drive)
        try capture(panel, "panel-confirm")
        model.panelPrompt = nil
        let prompt = Prompt.pause(drive)
        try capture(Confirmation(model: model, prompt: prompt, selection: .constant(prompt))
            .padding(22).frame(width: 390), "panel-pause")
    }
    let settings = SettingsView(model: model)
    for (page, name) in [(SettingsPage.general, "general"), (.drives, "drives"), (.enhanced, "enhanced"), (.history, "history"), (.about, "about")] {
        model.settingsPage = page
        try capture(settings, "settings-\(name)")
        try capture(settings, "settings-\(name)-night", dark: true)
    }
    model.settingsPage = .general
    model.preparePreview(volumes, storage: storage, authorized: false)
    try capture(panel, "panel-permission")
    try capture(settings, "settings-permission")
    model.settingsPage = .enhanced
    try capture(settings, "settings-enhanced-permission")
    model.preparePreview(volumes, storage: storage, extraDrives: 3)
    model.settingsPage = .drives
    try capture(panel, "panel-multiple")
    try capture(settings, "settings-multiple")
    model.preparePreview(Array(volumes.prefix(1)), storage: storage)
    precondition(model.otherVolumes.count + model.saved.count + internalOnly.count == storage.count)
    try capture(panel, "panel-mixed")
    model.preparePreview([], storage: storage)
    precondition(model.protectedCount == 0 && model.otherVolumes.count + internalOnly.count == storage.count)
    try capture(panel, "panel-unprotected")
    model.preparePreview([], storage: internalOnly)
    precondition(model.saved.isEmpty && model.candidates.isEmpty && model.enabled.isEmpty)
    try capture(panel, "panel-empty")
    try capture(settings, "settings-empty")
    model.preparePreview([])
    try capture(panel, "panel-no-volumes")
    model.setLanguage(.english)
    precondition(Model(preferences: preferences).language == .english)
    model.preparePreview(volumes, storage: storage)
    model.settingsPage = .general
    try capture(panel, "panel-en")
    try capture(panel, "panel-en-night", dark: true)
    for (page, name) in [(SettingsPage.general, "general"), (.drives, "drives"), (.enhanced, "enhanced"),
                         (.history, "history"), (.about, "about")] {
        model.settingsPage = page
        try capture(settings, "settings-\(name)-en")
        try capture(settings, "settings-\(name)-en-night", dark: true)
    }
    model.preparePreview(volumes, storage: storage, authorized: false)
    model.settingsPage = .enhanced
    try capture(settings, "settings-permission-en")
    if let drive = model.saved.first {
        model.panelPrompt = .pause(drive)
        try capture(panel, "panel-pause-en")
        model.panelPrompt = .eject(drive)
        try capture(panel, "panel-confirm-en")
    }
    model.panelPrompt = .quit
    try capture(panel, "panel-quit-en")
    model.setLanguage(.system)
    precondition(Model(preferences: preferences).languageChoice == .system)
    checkUpdateAvailability()
    try renderMarks()
}

@MainActor
private func checkStorage(_ model: Model, _ snapshot: GuardSnapshot) -> [StorageVolume] {
    precondition(NSImage(systemSymbolName: "internaldrive", accessibilityDescription: nil) != nil)
    precondition(snapshot.mounted.allSatisfy(\.external))
    model.updateStorageDisks(snapshot.storageVolumes)
    model.startStorageUpdates()
    for _ in 0..<50 {
        if !model.storage.isEmpty { break }
        RunLoop.current.run(until: Date().addingTimeInterval(0.04))
    }
    let result = model.storage
    model.updateStorageDisks([])
    model.stopStorageUpdates()
    precondition(model.storage.isEmpty)
    if snapshot.storageVolumes.contains(where: { $0.mount?.path == "/" }) {
        precondition(result.contains { $0.disk.mount?.path == "/" && $0.usage != nil })
    }
    print("PASS: storage refresh and detach, \(result.count) visible local volumes")
    return result
}

@MainActor
private func checkUpdateAvailability() {
    var info = Bundle.main.infoDictionary ?? [:]
    info.removeValue(forKey: "TenonUpdateFeedURL")
    let disabled = UpdateController(info: info)
    disabled.check()
    precondition(!disabled.canCheck && disabled.state == .idle && disabled.checkedAt == nil)
    info["TenonUpdateFeedURL"] = "file:///tmp/tenon.json"
    precondition(!UpdateController(info: info).canCheck)
    info["TenonUpdateFeedURL"] = "https://updates.example.org/tenon.json"
    let configured = UpdateController(info: info)
    precondition(configured.canCheck && configured.state == .idle)
    print("PASS: only a bundled HTTPS endpoint enables update checks")
}

@MainActor
private func checkVerification(_ volumes: [DiskRecord]) {
    let domain = "local.tenon.preview.\(UUID().uuidString)"
    let prefs = UserDefaults(suiteName: domain)!
    defer { prefs.removePersistentDomain(forName: domain) }
    let model = Model(preferences: prefs)
    model.setLanguage(.chinese)
    model.preparePreview(volumes, authorized: false, extraDrives: 3)
    let drive = model.saved.first!
    let initial = model.saved
    precondition(model.utilityStatus == "权限未生效" && model.finderStatus == "权限未生效")
    var request: (@MainActor (Bool) -> Void)?
    model.testVerifier = { _, finish in
        precondition(request == nil)
        request = finish
    }
    func finish(_ allowed: Bool) {
        precondition(model.authenticating)
        request!(allowed)
        request = nil
        precondition(!model.authenticating)
    }
    for action in [Prompt.pause(drive), .disable(drive), .forget(drive)] {
        model.confirm(action)
        model.confirm(.disable(drive))
        finish(false)
        precondition(model.saved == initial && model.pauses.isEmpty)
    }
    for key in Feature.allCases {
        model.setFeature(key, to: false)
        finish(false)
        precondition(model.protection.enabled(key))
    }
    model.setLogin(false)
    finish(false)
    model.setFinderGuard(false)
    finish(false)
    precondition(model.login == .enabled && model.finderEnabled)
    var quit: Bool?
    let decision = model.requestTermination { quit = $0 }
    precondition(decision == .terminateLater)
    RunLoop.current.run(until: Date().addingTimeInterval(0.04))
    precondition(model.requestTermination { _ in preconditionFailure() } == .terminateCancel)
    finish(false)
    precondition(quit == false)
    model.confirm(.disable(drive))
    finish(true)
    precondition(model.saved.first?.enabled == false)
    model.setFeature(.authentication, to: false)
    finish(true)
    precondition(model.requestTermination { _ in preconditionFailure() } == .terminateNow)
    print("PASS: simulated verify success, cancel, duplicate, ordinary quit and missing permission")
}

@MainActor
private func checkMenuRouting() throws {
    precondition(!AppDelegate.usesContextMenu(.leftMouseUp, []))
    precondition(!AppDelegate.usesContextMenu(nil, []))
    precondition(AppDelegate.usesContextMenu(.rightMouseUp, []))
    precondition(AppDelegate.usesContextMenu(.leftMouseUp, .control))
    let owner = AppDelegate()
    let menu = owner.makeContextMenu(language: .chinese)
    let english = owner.makeContextMenu(language: .english).items.filter { !$0.isSeparatorItem }
    let items = menu.items.filter { !$0.isSeparatorItem }
    let canCheck = UpdateController().canCheck
    precondition(!menu.autoenablesItems)
    precondition(items.map(\.title) == ["设置…", "管理磁盘…", "最近记录…", "关于 Tenon", "检查更新…", "退出 Tenon…"])
    precondition(english.map(\.title) == ["Settings…", "Manage Drives…", "History…", "About Tenon", "Check for Updates…", "Quit Tenon…"])
    let actions = ["generalSettings", "manageDrives", "recentActivity", "about", "checkForUpdates", "requestQuit"]
    for group in [items, english] {
        precondition(group.compactMap(\.action).map(NSStringFromSelector) == actions)
        precondition(group[4].isEnabled == canCheck)
    }
    print("PASS: Check for Updates visible in both languages, enabled=\(canCheck)")
    precondition(items.first?.keyEquivalent == "," && items.last?.keyEquivalent == "q")
    precondition(items.allSatisfy { $0.target === owner && owner.responds(to: $0.action) })
    let domain = "local.tenon.preview.\(UUID().uuidString)"
    let prefs = UserDefaults(suiteName: domain)!
    defer { prefs.removePersistentDomain(forName: domain) }
    let model = Model(preferences: prefs)
    model.setLanguage(.english)
    let settings = SettingsWindow(model: model)
    precondition(settings.title == "Tenon Settings")
    model.setLanguage(.chinese)
    precondition(settings.title == "Tenon 设置" && !settings.isReleasedWhenClosed)
    precondition(settings.styleMask.contains(.closable))
    for page in SettingsPage.allCases {
        model.settingsPage = page
        precondition(settings.contentViewController != nil && !settings.isVisible)
    }
    print("PASS: menu events, item actions, shortcuts and settings window")
}

@MainActor
private func capture<V: View>(_ view: V, _ name: String, dark: Bool = false) throws {
    let content = NSHostingView(rootView: view
        .environment(\.controlActiveState, .key)
        .environment(\.colorScheme, dark ? .dark : .light)
        .background(Color(nsColor: .windowBackgroundColor)))
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: SettingsView.size),
                          styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = content
    window.setContentSize(content.fittingSize)
    RunLoop.current.run(until: Date().addingTimeInterval(0.13))
    let size = content.fittingSize
    precondition(size.width >= 300 && size.height > 95 && size.height < 620, "Invalid layout for \(name)")
    window.setContentSize(size)
    content.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    let image = content.bitmapImageRepForCachingDisplay(in: content.bounds)!
    content.cacheDisplay(in: content.bounds, to: image)
    let url = URL(fileURLWithPath: ".build/\(name).png")
    try image.representation(using: .png, properties: [:])!.write(to: url)
    print(name, size)
}

/// Check the menu template drawing code at the 1x and 2x backing scales.
@MainActor
private func renderMarks() throws {
    for scale in [1, 2] {
        let width = StatusMark.allCases.count * 40
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width * scale,
            pixelsHigh: 68 * scale, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        let context = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        for row in 0...1 {
            let rect = NSRect(x: 0, y: row*34, width: width, height: 34)
            NSColor(white: row == 0 ? 0.16 : 0.96, alpha: 1).setFill()
            rect.fill()
            for (idx, mark) in StatusMark.allCases.enumerated() {
                let image = mark.image
                precondition(image.isTemplate)
                let center = NSPoint(x: 20 + idx*40, y: row*34 + 17)
                let frame = NSRect(origin: .init(x: center.x - floor(image.size.width / 2),
                                                 y: center.y - floor(image.size.height / 2)),
                                   size: image.size)
                image.draw(in: frame, from: .zero, operation: row == 0 ? .destinationOut : .sourceOver,
                           fraction: 1)
            }
            if row == 0 {
                NSColor.white.setFill()
                rect.fill(using: .destinationOver)
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        let data = bitmap.representation(using: .png, properties: [:])!
        try data.write(to: URL(fileURLWithPath: ".build/status-\(scale)x.png"))
    }
}
#endif
