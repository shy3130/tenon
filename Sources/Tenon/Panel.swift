// SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
import SwiftUI
import AnchorCore

struct Panel: View {
    @ObservedObject var model: Model
    let openSettings: (SettingsPage) -> Void
    private static let maxCardListHeight: CGFloat = 360

    // Load this build's artwork directly, even if macOS still caches an older install.
    static let icon: NSImage = {
        if let filename = Bundle.main.object(forInfoDictionaryKey: "CFBundleIconFile") as? String,
           let url = Bundle.main.url(forResource: filename, withExtension: nil),
           let image = NSImage(contentsOf: url) { return image }
        return NSApp.applicationIconImage
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Image(nsImage: Self.icon).resizable().interpolation(.high)
                    .frame(width: 30, height: 30).accessibilityHidden(true)
                Text("Tenon").font(.system(size: 16, weight: .semibold))
                Spacer()
                if model.panelPrompt == nil {
                    if model.saved.count > 1 {
                        Text(model.summary).font(.callout).foregroundStyle(.secondary)
                    }
                    Button { openSettings(.general) } label: {
                        Image(systemName: "gearshape").font(.system(size: 15))
                            .frame(width: 26, height: 26).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .keyboardShortcut(",", modifiers: .command)
                    .accessibilityLabel(model.language("设置", "Settings"))
                    .help(model.language("Tenon 设置（⌘,）", "Tenon Settings (⌘,)"))
                }
            }
            if let prompt = model.panelPrompt {
                Confirmation(model: model, prompt: prompt, selection: $model.panelPrompt)
            } else {
                contents
            }
        }
        .padding(.horizontal, 15).padding(.top, 11).padding(.bottom, 14)
        .frame(width: model.language == .english ? 350 : 320)
        .environment(\.locale, model.language.locale)
        .disabled(model.authenticating)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var contents: some View {
        if !model.running {
            Button(model.language("重新连接磁盘服务", "Reconnect to disk service")) { model.startMonitoring() }
        }
        if !model.saved.isEmpty || !model.storage.isEmpty {
            ViewThatFits(in: .vertical) {
                cards.fixedSize(horizontal: false, vertical: true)
                ScrollView { cards.padding(.trailing, 4) }.frame(height: Self.maxCardListHeight)
            }
            .frame(maxHeight: Self.maxCardListHeight)
        }
        if model.saved.isEmpty {
            HStack {
                Text(model.language("尚未保护外接盘", "No drives protected")).foregroundStyle(.secondary)
                Spacer()
                Button(model.language("添加磁盘…", "Add Drive…")) { openSettings(.drives) }
            }
            .frame(minHeight: 36)
        } else {
            Button { openSettings(.general) } label: {
                HStack(spacing: 6) {
                    Label(model.language("访达抹盘防护", "Finder erase protection"), systemImage: "finder")
                    Spacer()
                    Text(model.finderStatus)
                        .foregroundStyle(model.finderNeedsAttention ? Color.orange : Color.secondary)
                    Image(systemName: "chevron.right").font(.caption)
                }.contentShape(Rectangle())
            }
            .font(.callout).foregroundStyle(.secondary).buttonStyle(.plain)
            .help(model.language("打开通用设置", "Open General settings"))
            Button { openSettings(.enhanced) } label: {
                HStack(spacing: 6) {
                    Label(model.language("增强保护", "Enhanced protection"), systemImage: "checkmark.shield")
                    Spacer()
                    if model.protection.enabled(.diskUtility) && model.needsDialogAccess {
                        Text(model.language("磁盘工具权限未生效", "Access unavailable")).foregroundStyle(.orange)
                    } else {
                        Text(model.protection.enabled(.enhanced) ? model.language("已开启", "On") : model.language("未开启", "Off"))
                    }
                    Image(systemName: "chevron.right").font(.caption)
                }.contentShape(Rectangle())
            }
            .font(.callout).foregroundStyle(.secondary).buttonStyle(.plain)
            .help(model.language("打开增强保护设置", "Open Protection settings"))
        }
        if model.notice != nil { Notice(model: model) }
    }

    private var cards: some View {
        VStack(spacing: 9) {
            ForEach(model.internalVolumes) { volume in
                StorageCard(volume: volume, language: model.language)
            }
            ForEach(model.saved) { drive in
                DriveCard(model: model, drive: drive) { openSettings(.drives) }
            }
            ForEach(model.otherVolumes) { volume in
                StorageCard(volume: volume, language: model.language)
            }
        }
    }
}

/// Both surfaces use the same state description for a given volume.
struct DriveSummary: View {
    @ObservedObject var model: Model
    let drive: SavedDrive
    var storage: StorageVolume?
    @Environment(\.colorScheme) private var colorScheme

    private var disk: DiskRecord? { model.volume(drive.id) }
    private var busy: Bool { model.releasing == drive.id }
    private var conflict: Bool { model.ambiguous.contains(drive.id) }
    private var protected: Bool {
        disk != nil && model.enabled.contains(drive.id) && model.running && !busy && !conflict
    }
    private var status: String {
        if !model.running { return model.language("未运行", "Inactive") }
        if busy { return model.language("正在推出…", "Ejecting…") }
        if conflict { return model.language("标识冲突", "ID conflict") }
        if model.pauses[drive.id] != nil { return model.language("临时暂停", "Paused") }
        if !drive.enabled { return model.language("已关闭", "Off") }
        if disk == nil && model.unmounted.contains(drive.id) { return model.language("已卸载", "Unmounted") }
        return disk == nil ? model.language("未连接", "Offline") : model.language("防误推出", "Eject protection on")
    }
    private var detail: String {
        if conflict { return model.language("已禁用安全推出", "Eject unavailable") }
        if let until = model.pauses[drive.id] {
            let time = model.language.time(until)
            return model.language("\(time) 自动恢复", "Resumes at \(time)")
        }
        guard let disk else { return drive.enabled ? model.language("接入后自动保护", "Protects on reconnect") : "" }
        return storage?.detailText(model.language) ?? disk.detailText(model.language)
    }
    private var accent: Color {
        colorScheme == .dark
            ? Color(red: 0.35, green: 0.95, blue: 0.74)
            : Color(red: 0.00, green: 0.43, blue: 0.30)
    }

    var body: some View {
        DiskHeader(symbol: protected ? "externaldrive.badge.checkmark" : "externaldrive",
                   name: drive.name, mount: disk?.mount, status: status, detail: detail,
                   statusColor: protected ? accent : .secondary)
    }
}

private struct DiskHeader: View {
    let symbol: String
    let name: String
    let mount: URL?
    let status: String
    let detail: String
    var statusColor: Color = .secondary

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: symbol)
                .font(.system(size: 23, weight: .light)).frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.system(size: 14, weight: .semibold))
                    .lineLimit(1).truncationMode(.middle)
                    .help(mount?.path ?? name)
                HStack(spacing: 7) {
                    Text(status).foregroundStyle(statusColor)
                        .fixedSize(horizontal: true, vertical: false)
                    if !detail.isEmpty { Text(detail).foregroundStyle(.secondary) }
                }.font(.callout).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }
}

extension DiskRecord {
    func detailText(_ language: AppLanguage) -> String {
        let sizeText = size > 0 ? size.formatted(.byteCount(style: .file).locale(language.locale)) : ""
        return [sizeText, format].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

private extension StorageVolume {
    func detailText(_ language: AppLanguage) -> String {
        guard usage != nil else { return disk.detailText(language) }
        return sharesSpace ? language("APFS · 共享空间", "APFS · Shared") : disk.format
    }
}

private extension View {
    func diskCard() -> some View {
        padding(13)
            .background(.background.opacity(0.64), in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(.primary.opacity(0.075)))
    }
}

private struct StorageCard: View {
    let volume: StorageVolume
    let language: AppLanguage

    var body: some View {
        let disk = volume.disk
        VStack(spacing: 8) {
            DiskHeader(symbol: disk.external ? "externaldrive" : "internaldrive",
                       name: disk.name, mount: disk.mount,
                       status: disk.external ? language("未添加保护", "Not protected") : language("内置磁盘", "Internal"),
                       detail: volume.detailText(language))
            SpaceUsage(usage: volume.usage, language: language)
        }
        .diskCard()
    }
}

private struct SpaceUsage: View {
    let usage: VolumeUsage?
    let language: AppLanguage

    private func size(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file, spellsOutZero: false).locale(language.locale))
    }

    var body: some View {
        if let usage {
            let used = size(usage.used), total = size(usage.total), free = size(usage.available)
            let summary = language("已用 \(used) / \(total)", "\(used) used of \(total)")
            let percent = usage.percentage(language)
            VStack(spacing: 6) {
                HStack {
                    Text(summary)
                    Spacer()
                    Text(percent).fontWeight(.medium)
                }
                .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                GeometryReader { bounds in
                    Capsule().fill(.primary.opacity(0.10))
                        .overlay(alignment: .leading) {
                            Capsule().fill(.tint).frame(width: bounds.size.width * usage.fraction)
                        }
                }
                .frame(height: 5)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(summary)
            .accessibilityValue(language("\(percent)，\(free) 可用", "\(percent), \(free) available"))
            .help(language("\(free) 可用", "\(free) available"))
        } else {
            Text(language("暂时无法读取空间用量", "Storage usage unavailable"))
                .font(.callout).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct DriveCard: View {
    @ObservedObject var model: Model
    let drive: SavedDrive
    let manage: () -> Void
    private var disk: DiskRecord? { model.volume(drive.id) }
    private var conflict: Bool { model.ambiguous.contains(drive.id) }

    var body: some View {
        let storage = conflict ? nil : model.storage.first { $0.disk == disk }
        VStack(spacing: 8) {
            DriveSummary(model: model, drive: drive, storage: storage)
            if let storage {
                SpaceUsage(usage: storage.usage, language: model.language)
            } else {
                Divider()
            }
            HStack {
                Button { model.reveal(drive.id) } label: {
                    Label(model.language("在访达中打开", "Open in Finder"), systemImage: "folder")
                }.disabled(disk == nil || model.releasing == drive.id || conflict)
                Spacer()
                if model.pauses[drive.id] != nil && !conflict {
                    Button(model.language("立即恢复", "Resume")) { model.enable(drive) }
                        .disabled(!model.running || model.releasing != nil)
                } else if drive.enabled && disk != nil && !conflict {
                    Button { model.panelPrompt = .eject(drive) } label: {
                        Label(model.language("安全推出一次…", "Eject Once…"), systemImage: "eject")
                    }.disabled(model.releasing != nil || !model.running)
                } else {
                    Button(model.language("管理磁盘…", "Manage Drives…"), action: manage)
                }
            }
            .font(.callout).buttonStyle(.borderless)
        }
        .diskCard()
    }
}

struct Notice: View {
    @ObservedObject var model: Model

    var body: some View {
        if let text = model.notice {
            HStack(alignment: .top) {
                Label(text, systemImage: model.isError ? "exclamationmark.triangle" : "info.circle")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button { model.dismissNotice() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless).accessibilityLabel(model.language("关闭提示", "Dismiss"))
            }.font(.callout)
        }
    }
}

struct Confirmation: View {
    @ObservedObject var model: Model
    let prompt: Prompt
    @Binding var selection: Prompt?

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(prompt.title(model.language)).font(.headline).fixedSize(horizontal: false, vertical: true)
            Text(prompt.explanation(model.language)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                if case .pause(let d) = prompt {
                    Button(model.language("持续关闭…", "Turn Off…")) { selection = .disable(d) }.buttonStyle(.borderless)
                }
                Spacer()
                Button(model.language("取消", "Cancel")) { selection = nil }.keyboardShortcut(.cancelAction)
                Button(prompt.action(model.language)) {
                    selection = nil
                    model.confirm(prompt)
                }.buttonStyle(.borderedProminent)
                 .disabled(model.releasing != nil)
            }.padding(.top, 4)
        }
    }
}
