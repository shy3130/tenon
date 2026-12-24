// SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
import AppKit
import SwiftUI
import ServiceManagement
import AnchorCore

enum SettingsPage: CaseIterable, Identifiable {
    case general, drives, enhanced, history, about
    var id: Self { self }

    func label(_ language: AppLanguage) -> String {
        switch self {
        case .general: language("通用", "General")
        case .drives: language("磁盘", "Drives")
        case .enhanced: language("增强保护", "Protection")
        case .history: language("最近记录", "History")
        case .about: language("关于", "About")
        }
    }
}

/// An accessory app has no standard Window menu to handle Command-W.
final class SettingsWindow: NSWindow {
    init(model: Model) {
        let controller = NSHostingController(rootView: SettingsView(model: model))
        super.init(contentRect: NSRect(origin: .zero, size: SettingsView.size),
                   styleMask: [.titled, .closable, .miniaturizable],
                   backing: .buffered, defer: false)
        title = model.windowTitle
        model.languageChanged = { [weak self, weak model] in
            guard let model else { return }
            self?.title = model.windowTitle
        }
        isReleasedWhenClosed = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        contentViewController = controller
        center()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "w", attachedSheet == nil {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

struct SettingsView: View {
    static let size = NSSize(width: 548, height: 482)
    @ObservedObject var model: Model

    var body: some View {
        VStack(spacing: 0) {
            Picker(model.language("设置分类", "Settings sections"), selection: $model.settingsPage) {
                ForEach(SettingsPage.allCases) { page in
                    Text(page.label(model.language)).tag(page)
                }
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 458)
            .padding(.top, 15).padding(.bottom, 10)
            Form {
                if !model.running {
                    Section {
                        HStack {
                            Label(model.language("保护服务未启动", "Protection service unavailable"), systemImage: "exclamationmark.triangle")
                            Spacer()
                            Button(model.language("重新连接", "Reconnect")) { model.startMonitoring() }
                        }
                    }
                }
                switch model.settingsPage {
                case .general: general
                case .drives: drives
                case .enhanced: enhanced
                case .history: history
                case .about: AboutView(model: model, updates: model.updates)
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .id(model.settingsPage)
            if model.notice != nil {
                Divider()
                Notice(model: model).padding(.horizontal, 20).padding(.vertical, 10)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .environment(\.locale, model.language.locale)
        .disabled(model.authenticating)
        .alert(model.language("接入新开的 zsh 终端？", "Enable checks in new zsh sessions?"), isPresented: $model.confirmIntegration) {
            Button(model.language("取消", "Cancel"), role: .cancel) {}
            Button(model.language("备份并接入", "Back Up and Enable")) { model.integrateTerminal() }
        } message: {
            Text(model.language("先备份 ~/.zshrc，再在末尾添加 Tenon 配置。只检查新开交互式终端里的常用磁盘命令。可删除 Tenon 标记之间的配置来移除。", "Tenon will back up ~/.zshrc and append a block for new interactive shells. Remove the marked block to undo this change."))
        }
        .alert(model.language("清除危险操作记录？", "Clear the safety log?"), isPresented: $model.confirmClear) {
            Button(model.language("取消", "Cancel"), role: .cancel) {}
            Button(model.language("清除", "Clear"), role: .destructive) { model.clearHistory() }
        } message: {
            Text(model.language("将移除本机已保存的危险操作记录，此操作无法撤销。", "This permanently deletes the safety log on this Mac."))
        }
        .alert(model.language("重置 Tenon 的辅助功能授权？", "Reset accessibility access for Tenon?"),
               isPresented: $model.confirmAccessReset) {
            Button(model.language("取消", "Cancel"), role: .cancel) {}
            Button(model.language("重置并重新请求", "Reset and Request Access"), role: .destructive) {
                Task { await model.resetDialogAccess() }
            }
        } message: {
            Text(model.language("仅清除当前用户对 Tenon 的这项授权记录。请在系统设置中重新允许 Tenon，访达和磁盘工具的弹窗防护才会恢复。基础防误推出不受影响。", "This clears only Tenon’s accessibility decision for your account. Allow Tenon again in System Settings to restore Finder and Disk Utility dialog protection. Eject protection stays on."))
        }
        .sheet(isPresented: Binding(get: { model.settingsPrompt != nil },
                                    set: { if !$0 { model.settingsPrompt = nil } })) {
            if let prompt = model.settingsPrompt {
                Confirmation(model: model, prompt: prompt, selection: $model.settingsPrompt)
                    .padding(22).frame(width: 390)
            }
        }
    }

    @ViewBuilder private var general: some View {
        Section {
            Picker(model.language("语言", "Language"),
                   selection: Binding(get: { model.languageChoice }, set: model.setLanguage)) {
                ForEach(LanguageChoice.allCases, id: \.self) { choice in
                    Text(choice.label(model.language)).tag(choice)
                }
            }
            HStack {
                Label(model.language("登录时自动启动", "Launch at login"), systemImage: "power")
                Spacer()
                if model.login == .requiresApproval {
                    Button(model.language("前往登录项…", "Login Items…")) { model.openLoginSettings() }
                }
                Toggle(model.language("登录时自动启动", "Launch at login"), isOn: Binding(get: { model.login == .enabled },
                                                 set: model.setLogin))
                    .toggleStyle(.switch).labelsHidden()
                    .disabled(model.login == .requiresApproval)
            }
            HStack {
                Label(model.language("访达抹盘防护", "Finder erase protection"), systemImage: "finder")
                Spacer()
                Text(model.finderStatus).font(.callout).foregroundStyle(.secondary)
                Toggle(model.language("访达抹盘防护", "Finder erase protection"), isOn: Binding(get: { model.finderEnabled },
                                               set: model.setFinderGuard))
                    .toggleStyle(.switch).labelsHidden()
            }
            if model.finderEnabled && model.needsDialogAccess {
                dialogAccessRow
            } else if model.finderNeedsAttention {
                Text(model.language("有同名磁盘或重复的宗卷标识。无法确认目标时，Tenon 会跳过该窗口。", "Drives share a name or volume ID. Tenon skips dialogs with an ambiguous target."))
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(model.language("Tenon 会拒绝普通卸载和推出请求。访达和磁盘工具防护需要系统授权，识别到受保护磁盘时会尝试点「取消」。", "Tenon blocks ordinary unmount and eject requests. With permission, it also tries to cancel risky dialogs in Finder and Disk Utility for protected drives."))
                Text(model.language("若窗口仍在，请立即取消。强制操作仍可能成功，请保留独立备份。", "If a dialog stays open, cancel it immediately. Forced operations may still succeed. Keep a separate backup."))
                    .foregroundStyle(.secondary)
            }.fixedSize(horizontal: false, vertical: true).padding(.vertical, 2)
        } header: {
            Text(model.language("保护范围", "How protection works"))
        }
    }

    private var permissionPane: String {
        if #available(macOS 27, *) {
            return model.language("设备控制和数据访问", "Device Control & Data Access")
        }
        return model.language("辅助功能", "Accessibility")
    }

    private var dialogAccessRow: some View {
        HStack(spacing: 12) {
            Text(model.language("在「\(permissionPane)」中允许 Tenon 控制其他应用。若已允许仍未生效，可重置旧授权。",
                                "Allow Tenon to control other apps in \(permissionPane). If access is already on, try resetting it."))
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Menu(model.resettingAccess ? model.language("正在重置…", "Resetting…") : model.language("权限选项", "Access Options")) {
                Button(model.language("请求系统授权…", "Request Access…")) { model.requestDialogAccess() }
                Button(model.language("重置旧授权…", "Reset Access…")) {
                    if !model.refreshDialogAccess() { model.confirmAccessReset = true }
                }
            }
            .fixedSize().disabled(model.resettingAccess)
        }
    }

    @ViewBuilder private var drives: some View {
        Section {
            if model.saved.isEmpty {
                Text(model.language("还没有添加磁盘。", "No drives added yet.")).foregroundStyle(.secondary)
            }
            ForEach(model.saved) { drive in
                let conflict = model.ambiguous.contains(drive.id)
                let offline = model.volume(drive.id) == nil
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        DriveSummary(model: model, drive: drive)
                        if !drive.enabled || offline {
                            Button(model.language("移除…", "Remove…")) { model.settingsPrompt = .forget(drive) }
                                .disabled(conflict || model.releasing != nil)
                        }
                        Toggle(model.language("保护 \(drive.name)", "Protect \(drive.name)"), isOn: Binding(
                            get: { model.enabled.contains(drive.id) },
                            set: { on in
                                if on { model.enable(drive) }
                                else { model.settingsPrompt = offline ? .disable(drive) : .pause(drive) }
                            }))
                            .toggleStyle(.switch).labelsHidden()
                            .disabled(!model.running || model.releasing != nil || conflict)
                    }
                    if conflict {
                        Text(model.language("宗卷标识重复，请先断开其他副本。", "Duplicate volume ID. Disconnect other copies first.")).font(.callout)
                    } else if drive.enabled && model.hasNamesake(drive) {
                        Text(model.language("另一个宗卷与此盘同名。无法确认目标时会跳过弹窗。", "Another volume has the same name. Tenon skips ambiguous dialogs.")).font(.callout)
                    }
                }.padding(.vertical, 3)
            }
        } header: {
            Text(model.language("我的磁盘", "My drives"))
        } footer: {
            if !model.saved.isEmpty {
                Text(model.language("关闭已连接磁盘的开关，可选暂停 10 分钟或持续关闭。", "Use the switch to pause for 10 minutes or turn off protection."))
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        Section {
            if model.candidates.isEmpty {
                Text(model.language("接入其他外置磁盘后，可在这里添加保护。", "Connect another external drive to protect it here."))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(model.candidates, id: \.bsd) { disk in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(disk.name).lineLimit(1).truncationMode(.middle)
                                .help(disk.mount?.path ?? disk.name)
                            Text([disk.detailText(model.language), disk.bsd].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(model.language("添加保护", "Protect")) { model.add(disk) }
                            .disabled(!model.running || model.releasing != nil)
                    }
                }
            }
        } header: {
            Text(model.language("其他磁盘", "Other drives"))
        }
    }

    private func feature(_ key: Feature, symbol: String, hint: String, status: String? = nil) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).frame(width: 18).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(key.label(model.language))
                Text(hint).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if let status { Text(status).font(.callout).foregroundStyle(.secondary) }
            Toggle(key.label(model.language), isOn: Binding(get: { model.protection.enabled(key) },
                                            set: { model.setFeature(key, to: $0) }))
                .toggleStyle(.switch).labelsHidden()
        }.padding(.vertical, 2)
    }

    @ViewBuilder private var enhanced: some View {
        Section {
            feature(.enhanced, symbol: "checkmark.shield", hint: model.language("关闭后保留防误推出和独立的访达设置。", "Eject protection and Finder settings stay independent."))
        }
        Section {
            feature(.diskUtility, symbol: "externaldrive", hint: model.language("尝试取消抹掉、分区、删除宗卷和恢复。", "Tries to cancel erase, partition, delete and restore dialogs."),
                    status: model.utilityStatus)
            if model.protection.enabled(.diskUtility) && model.needsDialogAccess {
                dialogAccessRow
            }
            feature(.terminal, symbol: "terminal", hint: model.language("检查交互式 zsh 中所有磁盘的常用危险命令。", "Confirms risky commands for all drives in interactive zsh."),
                    status: model.profileStatus == .linked ? model.language("已配置", "Configured") : model.language("未接入", "Not set up"))
            if model.protection.enabled(.terminal), model.profileStatus != .linked {
                HStack {
                    Text(model.profileStatus == .manual ? model.language("请检查 ~/.zshrc 中的 Tenon 配置。", "Check the Tenon block in ~/.zshrc.") : model.language("需要在 ~/.zshrc 末尾添加配置。", "Setup adds a block to ~/.zshrc."))
                        .font(.callout)
                    Spacer()
                    if model.profileStatus == .available {
                        Button(model.language("接入…", "Set Up…")) { model.confirmIntegration = true }
                    }
                }
            }
            feature(.authentication, symbol: "touchid", hint: model.language("暂停、关闭或退出时验证，可用系统允许的其他方式。", "Verify before pausing, turning off protection or quitting."))
            feature(.history, symbol: "clock.arrow.circlepath", hint: model.language("在本机保留最近 100 条，不保存完整命令。", "Keeps 100 local events. Full commands are never saved."))
        } footer: {
            Text(model.language("终端配置在新窗口生效。sudo、绝对路径和脚本可绕过确认。", "Open a new terminal after setup. Scripts, sudo and absolute paths can bypass checks."))
                .font(.callout).foregroundStyle(.secondary)
        }
        .disabled(!model.protection.enabled(.enhanced))
    }

    @ViewBuilder private var history: some View {
        Section {
            if model.history.isEmpty {
                Text(model.protection.enabled(.history) ? model.language("暂无危险操作记录。", "No safety events yet.") : model.language("危险操作记录已关闭。", "The safety log is off."))
                    .foregroundStyle(.secondary)
            }
            ForEach(model.history) { event in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(event.operation.label(model.language)) · \(event.targetLabel(model.language))").lineLimit(1)
                            .truncationMode(.middle).help(event.targetLabel(model.language))
                        Text("\(event.source.label(model.language))  ·  \(model.language.time(event.date, withDate: true))")
                            .monospacedDigit().foregroundStyle(.secondary).font(.callout)
                    }
                    Spacer()
                    Text(event.outcome.label(model.language)).font(.callout)
                        .foregroundStyle([.failed, .denied, .detected].contains(event.outcome) ? Color.orange : Color.secondary)
                }.padding(.vertical, 2)
            }
        } header: {
            HStack {
                Text(model.language("危险操作", "Safety log"))
                Spacer()
                if !model.history.isEmpty {
                    Button(model.language("清除…", "Clear…")) { model.confirmClear = true }.buttonStyle(.borderless)
                }
            }
        } footer: {
            Text(model.language("本机最多保存 100 条。「已请求取消」请以窗口实际关闭为准。", "Stores up to 100 events on this Mac. When Tenon requests cancellation, check that the dialog closes."))
                .font(.callout).foregroundStyle(.secondary)
        }
        .task {
            while !Task.isCancelled {
                if NSApp.isActive { model.refreshPage() }
                try? await Task.sleep(for: .seconds(2))
            }
        }
        Section {
            if model.activity.isEmpty {
                Text(model.language("本次运行暂无记录。", "No activity this session.")).foregroundStyle(.secondary)
            }
            ForEach(model.activity) { item in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(model.language.time(item.date)).monospacedDigit()
                        .foregroundStyle(.secondary).fixedSize()
                    if item.warning {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(.orange).accessibilityLabel(model.language("注意", "Warning"))
                    }
                    Text(item.text.display(model.language)).fixedSize(horizontal: false, vertical: true)
                }
            }
        } header: {
            Text(model.language("本次运行", "This session"))
        } footer: {
            Text(model.language("保留最近 12 条运行消息，退出后清空。", "The last 12 messages are cleared when Tenon quits."))
                .font(.callout).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
