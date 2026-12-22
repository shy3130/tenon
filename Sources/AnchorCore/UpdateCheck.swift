// SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
import Foundation

public struct ReleaseVersion: Comparable, Sendable {
    public let number: String
    public let build: Int
    private let parts: [Int]

    public init?(_ number: String, build: Int) {
        let fields = number.split(separator: ".", omittingEmptySubsequences: false)
        guard fields.count == 3, fields.allSatisfy({ item in
            item.count <= 9 && item.allSatisfy { $0.isASCII && $0.isNumber }
                && (item.count == 1 || item.first != "0")
        }), build > 0 else { return nil }
        let values = fields.compactMap { Int($0) }
        guard values.count == 3 else { return nil }
        self.number = number
        self.build = build
        parts = values
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.parts == rhs.parts { return lhs.build < rhs.build }
        return lhs.parts.lexicographicallyPrecedes(rhs.parts)
    }

    public init?(info: [String: Any]) {
        guard info["CFBundleIdentifier"] as? String == Protection.domain,
              let number = info["CFBundleShortVersionString"] as? String,
              let text = info["CFBundleVersion"] as? String, let build = Int(text) else { return nil }
        self.init(number, build: build)
    }
}

public struct Release: Equatable, Sendable {
    public let version: ReleaseVersion
    public let location: URL
}

public enum UpdateFailure: Error, Equatable, Sendable {
    case invalidURL, invalidFeed, network
}

public enum UpdateCheck {
    private static let maxBytes = 65_536

    /// The release publisher sets this in the signed app. Never read a user URL or path.
    public static func endpoint(in info: [String: Any]) -> URL? {
        guard let value = info["TenonUpdateFeedURL"] as? String else { return nil }
        return webURL(value)
    }

    private static func webURL(_ value: String) -> URL? {
        guard value.utf8.count <= 2048, !value.contains("\\"),
              let parts = URLComponents(string: value, encodingInvalidCharacters: false),
              parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.fragment == nil else { return nil }
        return parts.url
    }

    private struct Manifest: Decodable {
        let bundleIdentifier: String
        let version: String
        let build: Int
        let url: String
    }

    public static func parse(_ data: Data, from source: URL) throws -> Release {
        guard data.count <= maxBytes, webURL(source.absoluteString) != nil,
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
              manifest.bundleIdentifier == Protection.domain,
              let version = ReleaseVersion(manifest.version, build: manifest.build),
              let url = webURL(manifest.url),
              url.host?.lowercased() == source.host?.lowercased(), (url.port ?? 443) == (source.port ?? 443)
        else { throw UpdateFailure.invalidFeed }
        return Release(version: version, location: url)
    }

    // Do not contact an alternate host via redirects.
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    public static func latest(_ endpoint: URL) async throws -> Release {
        try await online(endpoint)
    }

    static func online(_ url: URL, configuration: URLSessionConfiguration = .ephemeral) async throws -> Release {
        guard webURL(url.absoluteString) != nil else { throw UpdateFailure.invalidURL }
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 15
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url == url else { throw UpdateFailure.network }
        guard http.expectedContentLength <= maxBytes else { throw UpdateFailure.invalidFeed }
        var data = Data()
        for try await byte in bytes {
            guard data.count < maxBytes else { throw UpdateFailure.invalidFeed }
            data.append(byte)
        }
        return try parse(data, from: url)
    }
}
