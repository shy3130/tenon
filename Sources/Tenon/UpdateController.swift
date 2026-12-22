// SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
import AnchorCore
import AppKit
import SwiftUI

@MainActor
final class UpdateController: ObservableObject {
    enum State: Equatable {
        case idle, checking, current, available(Release), failed(UpdateFailure)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var checkedAt: Date?
    let installed: ReleaseVersion?
    private let endpoint: URL?

    init(info: [String: Any] = Bundle.main.infoDictionary ?? [:]) {
        installed = ReleaseVersion(info: info)
        endpoint = UpdateCheck.endpoint(in: info)
    }

    var canCheck: Bool { endpoint != nil && installed != nil && !checking }
    var checking: Bool { state == .checking }

    func check() {
        guard !checking, let endpoint, let installed else { return }
        state = .checking
        checkedAt = nil
        Task {
            do {
                let release = try await UpdateCheck.latest(endpoint)
                self.checkedAt = Date()
                self.state = release.version > installed ? .available(release) : .current
            } catch {
                self.state = .failed((error as? UpdateFailure) ?? .network)
            }
        }
    }

    func openRelease() {
        guard case .available(let release) = state else { return }
        if !NSWorkspace.shared.open(release.location) { state = .failed(.network) }
    }

    func explanation(_ language: AppLanguage) -> String {
        switch state {
        case .idle: return language("软件更新", "Software Update")
        case .checking: return language("正在检查更新…", "Checking for updates…")
        case .current: return language("已是最新版本", "Tenon is up to date")
        case .available(let release):
            let version = release.version.number
            return language("发现新版本 \(version)", "Version \(version) is available")
        case .failed(.invalidURL), .failed(.invalidFeed):
            return language("无法核对版本信息，请稍后重试。", "Couldn’t verify the version. Try again later.")
        case .failed(.network):
            return language("无法连接更新服务，请稍后重试。", "Couldn’t reach the update service. Try again later.")
        }
    }
}
