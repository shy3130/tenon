// SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
import AnchorCore
import AppKit
import SwiftUI

struct AboutView: View {
    @ObservedObject var model: Model
    @ObservedObject var updates: UpdateController
    private var t: AppLanguage { model.language }
    private var hasError: Bool {
        if case .failed = updates.state { return true }
        return false
    }

    var body: some View {
        Section {
            VStack(spacing: 5) {
                Image(nsImage: Panel.icon).resizable().interpolation(.high)
                    .frame(width: 90, height: 90).accessibilityHidden(true)
                Text("Tenon").font(.system(size: 24, weight: .semibold))
                if let v = updates.installed {
                    Text(t("版本 \(v.number)", "Version \(v.number)"))
                        .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }
                Text(t("保护外接磁盘，减少误推出和误抹掉。", "Helps prevent accidental ejection and erasure of external drives."))
                    .font(.callout).multilineTextAlignment(.center).padding(.top, 4)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 5)
            .listRowBackground(Color.clear)
            updateRow
        } footer: {
            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    Button(t("GPL v3 或商业许可", "GPL v3 or commercial license")) {
                        let urls = ["LICENSE", "COMMERCIAL.md"].compactMap { Bundle.main.url(forResource: $0, withExtension: nil) }
                        if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
                    }.buttonStyle(.link).help(t("在访达中显示许可文件", "Show license files in Finder"))
                    Text("·")
                    Text(verbatim: "shy3130@qq.com").textSelection(.enabled)
                }
                Text(t("© 2026 shy3130 和 Tenon 贡献者", "© 2026 shy3130 and Tenon contributors"))
                    .foregroundStyle(.secondary)
            }.font(.callout).frame(maxWidth: .infinity).padding(.top, 12)
        }
    }

    private var updateRow: some View {
        HStack(spacing: 10) {
            if updates.checking {
                ProgressView().controlSize(.small).frame(width: 20)
            } else {
                Image(systemName: resultIcon)
                    .foregroundStyle(hasError ? Color.orange : .secondary).frame(width: 20)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(updates.explanation(t)).fixedSize(horizontal: false, vertical: true)
                if let time = updates.checkedAt {
                    Text(t("上次检查 ", "Last checked ") + t.time(time, withDate: true))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if case .available = updates.state {
                Button(t("查看版本", "View Release")) {
                    updates.openRelease()
                }.buttonStyle(.borderedProminent)
            }
            Button(t("检查更新", "Check for Updates")) { updates.check() }
                .disabled(!updates.canCheck)
        }.padding(.vertical, 4)
    }

    private var resultIcon: String {
        switch updates.state {
        case .available: "arrow.down.circle"
        case .current: "checkmark.circle"
        case .failed: "exclamationmark.triangle"
        default: "arrow.triangle.2.circlepath"
        }
    }

}
