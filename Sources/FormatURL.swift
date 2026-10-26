import Foundation

/// All / Digital / Physical.
enum Format: String, CaseIterable, Identifiable {
    case all, digital, physical

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    /// The site's parameter value; nil for All (no filter).
    var queryValue: String? { self == .all ? nil : rawValue }
}

/// Reads and sets the site's own format parameter. Lists use `filter[format]`; a game's page uses plain
/// `format` (it filters the prices, all-time lows and chart). The site's lists leave out games on platforms and in
/// formats the account hasn't chosen (`include[all_platforms]`, `include[all_formats]`); the app's own format choice
/// decides instead, so the main lists always carry both.
enum FormatURL {
    static let listParameter = "filter[format]"
    static let itemParameter = "format"
    /// Pages whose lists take `filter[format]` (checked on the site). Search is left out on purpose: like the official
    /// app, it shows every format (the site's Physical filter would hide everything but Switch games).
    private static let listPaths: Set<String> = ["/games", "/wishlist", "/hottest", "/recent-drops"]

    /// Lists that also show other platforms' games (the wishlist is the user's own list and needs no switch).
    private static let allPlatformsPaths: Set<String> = ["/games", "/hottest", "/recent-drops"]
    private static let includes = ["include[all_platforms]", "include[all_formats]"]

    static func isList(_ url: URL) -> Bool { listPaths.contains(url.path) }

    /// The same list with every platform's and format's games included.
    private static func includingAllPlatforms(_ url: URL) -> URL {
        let missing = includes.filter { value(of: $0, in: url) == nil }
        guard allPlatformsPaths.contains(url.path), !missing.isEmpty,
              var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        let added = missing.map { $0.replacingOccurrences(of: "[", with: "%5B").replacingOccurrences(of: "]", with: "%5D") + "=true" }
        comps.percentEncodedQuery = (rawItems(of: url) + added).joined(separator: "&")
        return comps.url ?? url
    }

    /// A game's own page, `/items/<slug>`.
    static func isItem(_ url: URL) -> Bool {
        let parts = url.path.split(separator: "/")
        return parts.count == 2 && parts[0] == "items"
    }

    static func usesFormat(_ url: URL) -> Bool { isList(url) || isItem(url) }

    private static func parameter(for url: URL) -> String { isItem(url) ? itemParameter : listParameter }

    /// The format the URL asks for: nil on pages without one, `.all` when the parameter is absent.
    static func format(of url: URL) -> Format? {
        guard usesFormat(url) else { return nil }
        guard let value = value(of: parameter(for: url), in: url) else { return .all }
        return Format(rawValue: value) ?? .all
    }

    /// The same URL with the format set (removed for All). Drops `page`, whose numbers belong to the old list.
    static func setting(_ format: Format, on url: URL) -> URL {
        guard usesFormat(url) else { return url }
        let key = parameter(for: url)
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        var items = rawItems(of: url).filter { name(of: $0) != key && name(of: $0) != "page" }
        if let value = format.queryValue {
            let encoded = key.replacingOccurrences(of: "[", with: "%5B").replacingOccurrences(of: "]", with: "%5D")
            items.append(encoded + "=" + value)
        }
        comps.percentEncodedQuery = items.isEmpty ? nil : items.joined(separator: "&")
        return includingAllPlatforms(comps.url ?? url)
    }

    /// For a page that takes a format but has none in its URL while one is chosen: the URL to load instead.
    static func redirect(_ url: URL, chosen: Format) -> URL? {
        guard usesFormat(url) else { return nil }
        var out = url
        if chosen != .all, value(of: parameter(for: url), in: url) == nil { out = setting(chosen, on: out) }
        out = includingAllPlatforms(out)
        return out == url ? nil : out
    }

    // MARK: Query helpers

    private static func rawItems(of url: URL) -> [String] {
        guard let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery, !query.isEmpty
        else { return [] }
        return query.split(separator: "&").map(String.init)
    }

    private static func name(of item: String) -> String {
        let raw = item.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? item
        return raw.removingPercentEncoding ?? raw
    }

    private static func value(of key: String, in url: URL) -> String? {
        for item in rawItems(of: url) where name(of: item) == key {
            let parts = item.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { return "" }
            return String(parts[1]).removingPercentEncoding ?? String(parts[1])
        }
        return nil
    }
}
