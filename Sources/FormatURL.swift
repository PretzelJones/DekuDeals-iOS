import Foundation

/// All / Digital / Physical.
enum Format: String, CaseIterable, Identifiable {
    case all, digital, physical

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    /// The site's parameter value; nil for All (no filter).
    var queryValue: String? { self == .all ? nil : rawValue }
}

extension Optional<Format> {
    /// True for Digital or Physical (a format filter in use).
    var inUse: Bool { self == .digital || self == .physical }
}

/// Reads and sets the site's own format parameter. Lists use `filter[format]`; a game's page uses plain
/// `format` (it filters the prices, all-time lows and chart). The site's lists leave out games in formats the account
/// hasn't chosen; the app's own format choice decides instead, so the main lists carry `include[all_formats]`. They
/// keep to the account's platforms (consoles only): `include[all_platforms]` would bring in PC games and PC prices.
enum FormatURL {
    static let listParameter = "filter[format]"
    static let itemParameter = "format"
    /// Pages whose lists take `filter[format]` (checked on the site), Search included.
    private static let listPaths: Set<String> = allFormatsPaths.union(["/wishlist", "/search"])

    /// Lists that show every format's games (the wishlist is the user's own list and needs no switch): the Browse lists,
    /// which all share the same filters on the site.
    private static let allFormatsPaths: Set<String> = [
        "/games", "/hottest", "/recent-drops", "/bang-for-your-buck", "/ending-soon", "/most-wanted", "/upcoming-releases",
        "/recently-released", "/top-rated", "/highest-rated", "/staff-picks", "/deepest-discounts", "/newest-listings",
        "/switch-2-upgrades", "/dlc",
    ]
    private static let allFormats = "include[all_formats]"
    private static let allPlatforms = "include[all_platforms]"

    /// Other lists found to offer the site's Format filter (Recommended for you, ...), remembered between launches.
    private static let learnedKey = "formatListPaths"
    private static var learned: Set<String> = Set(UserDefaults.standard.stringArray(forKey: learnedKey) ?? [])

    /// Notes that a page takes the format.
    static func learn(_ path: String) {
        guard path != "/", !path.hasPrefix("/search"), !path.hasPrefix("/items/"), !listPaths.contains(path), !learned.contains(path) else { return }
        learned.insert(path)
        UserDefaults.standard.set(Array(learned), forKey: learnedKey)
    }

    static func isList(_ url: URL) -> Bool { listPaths.contains(url.path) || learned.contains(url.path) }

    /// The same list with every format's games included and only the account's platforms.
    private static func includingAllFormats(_ url: URL) -> URL {
        var items = rawItems(of: url)
        let before = items
        items.removeAll { name(of: $0) == allPlatforms }
        if allFormatsPaths.contains(url.path), value(of: allFormats, in: url) == nil {
            items.append(allFormats.replacingOccurrences(of: "[", with: "%5B").replacingOccurrences(of: "]", with: "%5D") + "=true")
        }
        guard items != before, var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        comps.percentEncodedQuery = items.isEmpty ? nil : items.joined(separator: "&")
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
        return includingAllFormats(comps.url ?? url)
    }

    /// For a page that takes a format but has none in its URL while one is chosen: the URL to load instead.
    static func redirect(_ url: URL, chosen: Format) -> URL? {
        guard usesFormat(url) else { return nil }
        var out = url
        if chosen != .all, value(of: parameter(for: url), in: url) == nil { out = setting(chosen, on: out) }
        out = includingAllFormats(out)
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

    static func value(of key: String, in url: URL) -> String? {
        for item in rawItems(of: url) where name(of: item) == key {
            let parts = item.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { return "" }
            return String(parts[1]).removingPercentEncoding ?? String(parts[1])
        }
        return nil
    }
}

enum FilterOrder {
    /// The groups in the order the sheet shows them: Platform, (the sheet's Format), Critic score, Store, Price, Genre, then the
    /// rest as the site has them.
    static func arranged<T>(_ items: [T], title: (T) -> String) -> [T] {
        var rows = items
        var anchor = rows.firstIndex { title($0) == "Platform" } ?? -1
        for name in ["Critic score", "Store", "Price", "Genre"] {
            guard let index = rows.firstIndex(where: { title($0) == name }) else { continue }
            let row = rows.remove(at: index)
            if index < anchor { anchor -= 1 }
            anchor += 1
            rows.insert(row, at: anchor)
        }
        return rows
    }
}
