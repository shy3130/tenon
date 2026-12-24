// SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
import AppKit
import AnchorCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private let model = Model()
    private let popover = NSPopover()
    private var statusItem: NSStatusItem!
    private var settingsWindow: SettingsWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusClicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        popover.delegate = self
        popover.behavior = .transient
        let hosting = NSHostingController(rootView: Panel(model: model) { [weak self] page in
            self?.showSettings(page)
        })
        hosting.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hosting
        model.updateIcon = { [weak self] in self?.updateIcon() }
        NotificationCenter.default.addObserver(self, selector: #selector(languageDidChange),
            name: NSLocale.currentLocaleDidChangeNotification, object: nil)
        model.start()
        updateIcon()
    }

    @objc private func languageDidChange() { model.refreshLanguage() }

    func applicationDidBecomeActive(_ notification: Notification) {
        model.refreshDialogAccess()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let settingsWindow, settingsWindow.isVisible || settingsWindow.isMiniaturized {
            showSettings(model.settingsPage)
        } else if !popover.isShown { togglePanel() }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if OwnerVerification.endingSession { return .terminateNow }
        return model.requestTermination { sender.reply(toApplicationShouldTerminate: $0) }
    }

    private func updateIcon() {
        let state: StatusMark
        if !model.running || model.alertActive || !model.ambiguous.isDisjoint(with: model.enabled) { state = .attention }
        else if model.releasing != nil { state = .releasing }
        else if model.protectedCount > 0 { state = .protected }
        else if model.enabled.isEmpty { state = .paused }
        else { state = .offline }
        let tip = "Tenon · " + (model.alertActive ? (model.notice ?? model.summary) : model.summary)
        let image = state.image
        image.accessibilityDescription = tip
        statusItem.button?.image = image
        statusItem.button?.toolTip = tip + model.language("。右键打开设置菜单", ". Right-click for settings.")
        statusItem.button?.setAccessibilityLabel(tip)
    }

    static func usesContextMenu(_ type: NSEvent.EventType?, _ flags: NSEvent.ModifierFlags) -> Bool {
        type == .rightMouseUp || (type == .leftMouseUp && flags.contains(.control))
    }

    @objc private func statusClicked() {
        if let sheet = settingsWindow?.attachedSheet {
            NSApp.activate()
            sheet.makeKeyAndOrderFront(nil)
            return
        }
        let event = NSApp.currentEvent
        if Self.usesContextMenu(event?.type, event?.modifierFlags ?? []) {
            showContextMenu()
        } else {
            togglePanel()
        }
    }

    func makeContextMenu(language: AppLanguage? = nil) -> NSMenu {
        let text = language ?? model.language
        let menu = NSMenu()
        menu.autoenablesItems = false
        @discardableResult
        func add(_ title: String, symbol: String, action: Selector, key: String = "") -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            menu.addItem(item)
            return item
        }
        add(text("设置…", "Settings…"), symbol: "gearshape", action: #selector(generalSettings), key: ",")
        add(text("管理磁盘…", "Manage Drives…"), symbol: "externaldrive", action: #selector(manageDrives))
        add(text("最近记录…", "History…"), symbol: "clock.arrow.circlepath", action: #selector(recentActivity))
        menu.addItem(.separator())
        add(text("关于 Tenon", "About Tenon"), symbol: "info.circle", action: #selector(about))
        add(text("检查更新…", "Check for Updates…"), symbol: "arrow.triangle.2.circlepath",
            action: #selector(checkForUpdates)).isEnabled = model.updates.canCheck
        menu.addItem(.separator())
        add(text("退出 Tenon…", "Quit Tenon…"), symbol: "power", action: #selector(requestQuit), key: "q")
            .isEnabled = model.releasing == nil
        return menu
    }

    private func showContextMenu() {
        model.refreshLanguage()
        guard let button = statusItem.button, let window = button.window else { return }
        if popover.isShown { popover.performClose(nil) }
        let menu = makeContextMenu()
        button.highlight(true)
        defer { button.highlight(false) }
        let bounds = window.convertToScreen(button.convert(button.bounds, to: nil))
        menu.popUp(positioning: nil, at: NSPoint(x: bounds.minX, y: bounds.minY - 2), in: nil)
    }

    @objc private func generalSettings() { showSettings(.general) }
    @objc private func about() { showSettings(.about) }
    @objc private func checkForUpdates() {
        guard model.updates.canCheck else { return }
        showSettings(.about)
        model.updates.check()
    }
    @objc private func manageDrives() { showSettings(.drives) }
    @objc private func recentActivity() { showSettings(.history) }
    @objc private func requestQuit() {
        guard model.releasing == nil else { return }
        model.panelPrompt = .quit
        if !popover.isShown { togglePanel() }
    }

    private func showSettings(_ page: SettingsPage) {
        model.refreshLanguage()
        if popover.isShown { popover.performClose(nil) }
        let window = settingsWindow ?? SettingsWindow(model: model)
        window.delegate = self
        settingsWindow = window
        if window.attachedSheet == nil { model.settingsPage = page }
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        model.refreshLogin()
        model.refreshPage()
    }
    func windowWillClose(_ notification: Notification) { model.settingsPrompt = nil }

    private func togglePanel() {
        model.refreshLanguage()
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            model.refreshLogin()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func popoverWillShow(_ notification: Notification) {
        model.refreshDialogAccess()
        model.startStorageUpdates()
    }

    func popoverDidClose(_ notification: Notification) {
        model.stopStorageUpdates()
        model.panelPrompt = nil
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
#if DEBUG
if CommandLine.arguments.dropFirst().first == "--preview" {
    try renderPanelSamples()
    exit(0)
}
#endif
let delegate = AppDelegate()
app.delegate = delegate
app.run()
