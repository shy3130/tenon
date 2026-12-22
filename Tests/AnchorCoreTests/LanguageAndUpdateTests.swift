// SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
import Foundation
import Testing
@testable import AnchorCore

@Test func systemAndManualLanguages() {
    #expect(LanguageChoice(defaults: nil) == .system)
    #expect(LanguageChoice.system.resolve(["zh-Hans-CN","en-US"]) == .chinese)
    #expect(LanguageChoice.system.resolve(["zh-Hant-HK"]) == .chinese)
    #expect(LanguageChoice.system.resolve(["en-GB","zh-CN"]) == .english)
    #expect(LanguageChoice.system.resolve(["de-DE","zh-Hans"]) == .chinese)
    #expect(LanguageChoice.system.resolve(["fr-FR"]) == .english)
    #expect(LanguageChoice.system.resolve([]) == .english)
    #expect(LanguageChoice.chinese.resolve(["en"]) == .chinese)
    #expect(LanguageChoice.english.resolve(["zh"]) == .english)
}

@Test func labelsPreserveStoredValuesAndDriveNames() throws {
    let event = GuardEvent(.utility, .partition, "关闭增强保护模式", .cancelRequested)
    let copy = try JSONDecoder().decode(GuardEvent.self, from: JSONEncoder().encode(event))
    #expect(copy.operation.rawValue == "重新分区")
    #expect(copy.operation.label(.english) == "Repartition")
    #expect(copy.source.label(.english) == "Disk Utility")
    #expect(copy.outcome.label(.english) == "Cancel requested")
    #expect(copy.targetLabel(.english) == "关闭增强保护模式")
    let change = GuardEvent(.app, .settings, "关闭增强保护模式", .verified)
    #expect(change.targetLabel(.english) == "Turn off Enhanced Protection")
    #expect(change.targetLabel(.chinese) == "关闭增强保护模式")
    #expect(Feature.allCases.allSatisfy { $0.label(.chinese) == $0.title && $0.label(.english) != $0.title })
}

@Test func versionsUseNumericComponentsAndBuildNumber() throws {
    let older = try #require(ReleaseVersion("1.9.9", build: 21))
    let newer = try #require(ReleaseVersion("1.10.0", build: 1))
    let rebuilt = try #require(ReleaseVersion("1.10.0", build: 2))
    #expect(older < newer)
    #expect(newer < rebuilt)
    #expect(ReleaseVersion("1.10.0", build: 2) == rebuilt)
    for name in ["", "-1.2.3", "1.4", "1.02.3", "1.2.3-rc1", "1.2.a", "1..2", "1.2.3.4"] {
        #expect(ReleaseVersion(name, build: 1) == nil)
    }
    #expect(ReleaseVersion("1.6.0", build: 0) == nil)
}

@Test func onlyPublisherHTTPSFeedCanEnableUpdates() {
    #expect(UpdateCheck.endpoint(in: [:]) == nil)
    #expect(UpdateCheck.endpoint(in: ["updateFolder": "/tmp", "updateFeed": feed.absoluteString, "useOnlineFeed": true]) == nil)
    for invalid in ["", "file:///tmp/releases.json", "/tmp/releases", "http://example.org", "https://",
                    "https://user:secret@example.org/v", "https://example.org/#fragment"] {
        #expect(UpdateCheck.endpoint(in: ["TenonUpdateFeedURL": invalid]) == nil)
    }
    #expect(UpdateCheck.endpoint(in: ["TenonUpdateFeedURL": feed.absoluteString]) == feed)
}

private let manifest = #"{"bundleIdentifier":"local.shy.DiskAnchor","version":"1.10.0","build":12,"url":"https://updates.example.org/tenon/releases"}"#
private let feed = URL(string: "https://updates.example.org/tenon.json")!

@Test func remoteManifestRequiresHTTPSAndSameOrigin() throws {
    let release = try UpdateCheck.parse(Data(manifest.utf8), from: feed)
    #expect(release.version == ReleaseVersion("1.10.0", build: 12))
    for invalid in ["{}", manifest.replacingOccurrences(of: "https://", with: "file://"),
                    manifest.replacingOccurrences(of: "DiskAnchor", with: "OtherApp"),
                    manifest.replacingOccurrences(of: "updates.example.org", with: "example.com"),
                    manifest.replacingOccurrences(of: "example.org", with: "example.org:1234"),
                    manifest.replacingOccurrences(of: "1.10.0", with: "2.0-beta"),
                    manifest + String(repeating: " ", count: 65_536)] {
        #expect(throws: UpdateFailure.invalidFeed) { try UpdateCheck.parse(Data(invalid.utf8), from: feed) }
    }
}

/// Stub all transport in this test. No DNS or network access.
private final class MockFeed: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let status = request.url == feed ? 200 : 404
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(manifest.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Test func updateTransportWithoutNetwork() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockFeed.self]
    let result = try await UpdateCheck.online(feed, configuration: config)
    #expect(result.version.number == "1.10.0")
    await #expect(throws: UpdateFailure.network) {
        try await UpdateCheck.online(feed.appending(path: "missing"), configuration: config)
    }
}
