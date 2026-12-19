import Foundation

public struct LintlessRelease: Sendable, Equatable {
    public let version: String
    public let url: URL
}

public enum SelfUpdate {
    public static let repository = URL(string: "https://github.com/UnTanukii/Lintless")!
    static let latestAPI = URL(string: "https://api.github.com/repos/UnTanukii/Lintless/releases/latest")!

    public static func latest(session: URLSession = .shared) async -> LintlessRelease? {
        var request = URLRequest(url: latestAPI, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Lintless", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return parse(data)
    }

    public static func parse(_ data: Data) -> LintlessRelease? {
        struct Payload: Decodable { let tag_name: String; let html_url: String; let draft: Bool?; let prerelease: Bool? }
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data),
              payload.draft != true, payload.prerelease != true,
              let url = URL(string: payload.html_url) else { return nil }
        let version = payload.tag_name.hasPrefix("v") ? String(payload.tag_name.dropFirst()) : payload.tag_name
        return LintlessRelease(version: version, url: url)
    }

    public static func newer(than current: String, session: URLSession = .shared) async -> LintlessRelease? {
        guard let release = await latest(session: session), Version.isNewer(release.version, than: current) else { return nil }
        return release
    }
}
