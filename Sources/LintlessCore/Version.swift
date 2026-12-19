import Foundation

public enum Version {
    enum Token: Equatable {
        case number(Int)
        case text(String)
    }

    static func tokens(_ version: String) -> [Token] {
        var tokens: [Token] = []
        var current = ""
        var currentIsDigit: Bool?
        func flush() {
            guard !current.isEmpty else { return }
            tokens.append(currentIsDigit == true ? .number(Int(current) ?? 0) : .text(current.lowercased()))
            current = ""
        }
        for char in version.trimmingCharacters(in: .whitespaces) {
            if char == "." || char == "-" || char == "_" || char == " " || char == "+" {
                flush()
                currentIsDigit = nil
                continue
            }
            let isDigit = char.isNumber
            if currentIsDigit != nil, currentIsDigit != isDigit { flush() }
            currentIsDigit = isDigit
            current.append(char)
        }
        flush()
        return tokens
    }

    public static func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let a = tokens(lhs)
        let b = tokens(rhs)
        for index in 0..<max(a.count, b.count) {
            switch (index < a.count ? a[index] : nil, index < b.count ? b[index] : nil) {
            case let (.number(x)?, .number(y)?):
                if x != y { return x < y ? .orderedAscending : .orderedDescending }
            case let (.text(x)?, .text(y)?):
                if x != y { return x < y ? .orderedAscending : .orderedDescending }
            case (.number?, .text?): return .orderedDescending
            case (.text?, .number?): return .orderedAscending
            case (.text?, nil): return .orderedAscending
            case (nil, .text?): return .orderedDescending
            case let (.number(x)?, nil): if x != 0 { return .orderedDescending }
            case let (nil, .number(y)?): if y != 0 { return .orderedAscending }
            case (nil, nil): return .orderedSame
            }
        }
        return .orderedSame
    }

    public static func isNewer(_ candidate: String, than installed: String) -> Bool {
        compare(candidate, installed) == .orderedDescending
    }
}
