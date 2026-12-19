import Foundation

public struct LintlessRelease: Sendable, Equatable {
    public let version: String
    public let url: URL
}

public enum SelfUpdate {
    public static let repository = URL(string: "https://github.com/UnTanukii/Lintless")!
    static let infoPlist = URL(string: "https://raw.githubusercontent.com/UnTanukii/Lintless/main/Resources/Info.plist")!

    public static func latest(session: URLSession = .shared) async -> LintlessRelease? {
        let request = URLRequest(url: infoPlist, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return parse(data)
    }

    public static func parse(_ data: Data) -> LintlessRelease? {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let version = plist["CFBundleShortVersionString"] as? String, !version.isEmpty else { return nil }
        return LintlessRelease(version: version, url: repository)
    }

    public static func newer(than current: String, session: URLSession = .shared) async -> LintlessRelease? {
        guard let release = await latest(session: session), Version.isNewer(release.version, than: current) else { return nil }
        return release
    }
}
