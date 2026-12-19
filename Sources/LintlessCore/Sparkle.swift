import Foundation

public struct AppcastRelease: Sendable, Equatable {
    public let version: String
    public let shortVersion: String?
    public var displayVersion: String { shortVersion ?? version }
}

public enum Sparkle {
    public static func latestRelease(feed: URL, session: URLSession = .shared) async -> AppcastRelease? {
        var request = URLRequest(url: feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("Lintless", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return parse(data)
    }

    public static func parse(_ data: Data) -> AppcastRelease? {
        let delegate = AppcastParser()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.delegate = delegate
        parser.parse()
        return delegate.releases.max { Version.compare($0.version, $1.version) == .orderedAscending }
    }

    public static func update(for app: InstalledApp, session: URLSession = .shared) async -> AppcastRelease? {
        guard let feed = app.feedURL, let release = await latestRelease(feed: feed, session: session) else { return nil }
        if !app.build.isEmpty, Version.isNewer(release.version, than: app.build) {
            if let short = release.shortVersion, !app.version.isEmpty, !Version.isNewer(short, than: app.version) { return nil }
            return release
        }
        return nil
    }
}

private final class AppcastParser: NSObject, XMLParserDelegate {
    var releases: [AppcastRelease] = []
    private var inItem = false
    private var version: String?
    private var shortVersion: String?
    private var channel: String?
    private var text = ""

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        text = ""
        if name == "item" {
            inItem = true
            version = nil
            shortVersion = nil
            channel = nil
        } else if inItem, name == "enclosure" {
            version = version ?? attributes["sparkle:version"]
            shortVersion = shortVersion ?? attributes["sparkle:shortVersionString"]
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard inItem else { return }
        switch name {
        case "sparkle:version": if !value.isEmpty { version = value }
        case "sparkle:shortVersionString": if !value.isEmpty { shortVersion = value }
        case "sparkle:channel": channel = value
        case "item":
            inItem = false
            if let version, channel == nil || channel?.isEmpty == true {
                releases.append(AppcastRelease(version: version, shortVersion: shortVersion))
            }
        default: break
        }
    }
}
