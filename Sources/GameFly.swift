import Foundation
import WebKit

/// One way GameFly offers a game: renting it on the plan, or buying a new or used copy.
struct GameFlyRow: Encodable, Hashable {
    let platform: String
    let label: String
    let price: String?
    let url: String
}

/// GameFly's public store search (the same one gamefly.com uses; no sign-in), as the native app uses it, plus the
/// rental offer. The two sites share no game ids, so a game is matched by exact title and platform: no match shows
/// nothing.
enum GameFly {
    private static let searchURL = URL(string: "https://api.gamefly.com/api/ProductQuery/Search")!

    /// GameFly's platform ids, from the site's own queries.
    static func platformID(for name: String) -> Int? {
        let n = name.lowercased()
        if n.contains("switch 2") { return 1275 }
        if n.contains("switch") { return 1245 }
        if n.contains("ps5") { return 1260 }
        if n.contains("ps4") { return 1225 }
        if n.contains("xbox one") { return 1215 }
        if n.contains("xbox") { return 1265 }
        return nil
    }

    static func platformName(for id: Int) -> String {
        switch id {
        case 1275: return "Switch 2"
        case 1245: return "Switch"
        case 1260: return "PS5"
        case 1225: return "PS4"
        case 1215: return "Xbox One"
        case 1265: return "Xbox Series X"
        default: return "Other"
        }
    }

    /// Lowercase letters and digits only, "&" as "and", no leading "the", so "Marvel's Spider-Man 2™" and
    /// "Marvels Spider Man 2" compare equal.
    static func normalized(_ title: String) -> String {
        var text = title.lowercased().replacingOccurrences(of: "&", with: " and ")
        text = text.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? String($0) : " " }.joined()
        var joined: [String] = []
        for word in text.split(separator: " ").map(String.init) {
            if word == "s", let last = joined.popLast() { joined.append(last + "s") } else { joined.append(word) }
        }
        if joined.first == "the" { joined.removeFirst() }
        return joined.joined(separator: " ")
    }

    /// GameFly's offers for `title` on any of `platforms` (names as Deku Deals shows them): rentals first, then
    /// copies for sale, cheapest first. With `budgetOnly`, only games the Budget plan can rent are shown
    /// (GameFly's own "Budget Playable" filter, asked in a second search).
    static func rows(title: String, platforms: [String], budgetOnly: Bool) async throws -> [GameFlyRow] {
        let ids = Set(platforms.compactMap(platformID))
        guard !ids.isEmpty else { return [] }
        let all = try await search(title, filter: "ProductType eq 'Games'")
        var budget: Set<Int>?
        if budgetOnly {
            let playable = try await search(title, filter: "ProductType eq 'Games' and Explore/any(e:e eq 'Budget Playable')")
            budget = Set(try JSONDecoder().decode(Reply.self, from: playable).itemPage.items.map(\.id))
        }
        return try parse(all, title: title, platformIDs: ids, only: budget)
    }

    private static func search(_ title: String, filter: String) async throws -> Data {
        let body: [String: Any] = [
            "searchTerm": title, "pageIndex": 1, "pageSize": 20, "allWords": true, "fuzzy": true,
            "filterExpression": filter, "facetsToSelect": [String](), "sortExpression": ""
        ]
        var request = URLRequest(url: searchURL, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("GFRES", forHTTPHeaderField: "X-SOURCE")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    /// `only`: the products to show (nil: all of them).
    static func parse(_ data: Data, title: String, platformIDs: Set<Int>, only: Set<Int>? = nil) throws -> [GameFlyRow] {
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        let wanted = normalized(title)
        var rentals: [GameFlyRow] = []
        var sales: [(price: Double, row: GameFlyRow)] = []
        for product in reply.itemPage.items {
            guard let platformId = product.platformId, platformIDs.contains(platformId),
                  normalized(product.title) == wanted, only?.contains(product.id) ?? true else { continue }
            let platform = platformName(for: platformId)
            let url = "https://www.gamefly.com/game/\(product.uriSafeTitle ?? "game")/\(product.id)"
            for offer in product.offerActions ?? [] {
                switch offer.offerActionType {
                case "Rent":
                    if !rentals.contains(where: { $0.platform == platform }) {
                        rentals.append(GameFlyRow(platform: platform, label: "Rent", price: nil, url: url))
                    }
                case "Purchase":
                    guard let price = offer.purchasePrice?.amount ?? offer.listPrice?.amount else { continue }
                    let base = offer.isPreorderOffer == true ? "Pre-order" : (offer.skuIsUsed == true ? "Used" : "New")
                    let label = offer.excludesPackaging == true ? "\(base), disc only" : base
                    sales.append((price, GameFlyRow(platform: platform, label: label, price: String(format: "$%.2f", price), url: url)))
                default:
                    continue
                }
            }
        }
        return rentals + sales.sorted { $0.price < $1.price }.map(\.row)
    }

    private struct Reply: Decodable {
        struct Money: Decodable { let amount: Double? }
        struct Action: Decodable {
            let offerActionType: String?
            let skuIsUsed: Bool?
            let excludesPackaging: Bool?
            let isPreorderOffer: Bool?
            let purchasePrice: Money?
            let listPrice: Money?
        }
        struct Product: Decodable {
            let id: Int
            let title: String
            let uriSafeTitle: String?
            let platformId: Int?
            let offerActions: [Action]?
        }
        struct Page: Decodable { let items: [Product] }
        let itemPage: Page
    }
}

/// The GameFly settings in the account sheet: GameFly shown on game pages at all (default on), and, on the Budget
/// plan (default), only for Budget Playable games.
enum GameFlyPlan {
    static let enabledKey = "gamefly.enabled"
    static let budgetKey = "gamefly.budgetPlan"
    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
    static var budget: Bool { UserDefaults.standard.object(forKey: budgetKey) as? Bool ?? true }
}

/// Results kept for half an hour so reopening a game doesn't search again.
@MainActor
final class GameFlyCache {
    static let shared = GameFlyCache()
    private var saved: [String: (date: Date, rows: [GameFlyRow])] = [:]

    func rows(title: String, platforms: [String]) async -> [GameFlyRow] {
        guard GameFlyPlan.enabled else { return [] }
        let budget = GameFlyPlan.budget
        let key = GameFly.normalized(title) + "|" + platforms.sorted().joined(separator: ",") + (budget ? "|budget" : "")
        if let hit = saved[key], Date().timeIntervalSince(hit.date) < 30 * 60 { return hit.rows }
        guard let fresh = try? await GameFly.rows(title: title, platforms: platforms, budgetOnly: budget) else { return [] }
        saved[key] = (Date(), fresh)
        return fresh
    }
}

extension SiteChrome {
    /// On a game's page (except in Digital), asks the app for GameFly's offers and shows them under the current
    /// prices: rent on the plan, or buy new or used. Each row opens the game in the GameFly app.
    static let gameFlyScript = WKUserScript(source: #"""
        (function () {
          if (!/^\/items\/[^\/]+\/?$/.test(location.pathname)) return;
          var handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.gamefly;
          if (!handler || new URLSearchParams(location.search).get('format') === 'digital') return;
          var meta = document.querySelector('meta[property="og:title"]');
          var title = meta ? meta.getAttribute('content').replace(/\s*\|\s*Deku Deals\s*$/, '') : '';
          var platforms = {};
          document.querySelectorAll('table.item-price-table td.version .text-muted').forEach(function (s) {
            platforms[s.textContent.trim()] = true;
          });
          if (!title || !Object.keys(platforms).length) return;
          window.dekuGameFly = function (rows) {
            var table = document.querySelector('table.item-price-table');
            if (!rows.length || !table || document.getElementById('deku-gamefly')) return;
            var box = document.createElement('div');
            box.id = 'deku-gamefly';
            box.style.cssText = 'margin:4px 0 20px';
            var head = document.createElement('h4');
            head.textContent = 'GameFly';
            box.appendChild(head);
            rows.forEach(function (row) {
              var a = document.createElement('a');
              a.href = row.url;
              a.style.cssText = 'display:flex;align-items:center;justify-content:space-between;gap:12px;padding:10px 4px;'
                + 'border-top:1px solid rgba(128,128,128,.3);color:inherit;text-decoration:none';
              var left = document.createElement('div');
              left.innerHTML = '<div style="opacity:.65;font-size:.9em"></div><div></div>';
              left.firstChild.textContent = row.platform;
              left.lastChild.textContent = row.label === 'Rent' ? 'Available to rent' : row.label;
              var button = document.createElement('div');
              button.style.cssText = 'background:#f26522;color:#fff;border-radius:6px;padding:8px 14px;font-weight:600;white-space:nowrap';
              button.textContent = row.price || 'Rent';
              a.appendChild(left);
              a.appendChild(button);
              box.appendChild(a);
            });
            table.insertAdjacentElement('afterend', box);
          };
          handler.postMessage(JSON.stringify({ title: title, platforms: Object.keys(platforms) }));
        })();
        """#, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
}

/// Passes a game page's title and platforms to GameFly and the offers back, without keeping the page alive.
final class GameFlyRelay: NSObject, WKScriptMessageHandler {
    weak var web: WKWebView?
    init(web: WKWebView) { self.web = web }

    private struct Ask: Decodable {
        let title: String
        let platforms: [String]
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let text = message.body as? String, let data = text.data(using: .utf8),
              let ask = try? JSONDecoder().decode(Ask.self, from: data) else { return }
        MainActor.assumeIsolated {
            Task { [weak web] in
                let rows = await GameFlyCache.shared.rows(title: ask.title, platforms: ask.platforms)
                guard !rows.isEmpty, let json = try? JSONEncoder().encode(rows), let list = String(data: json, encoding: .utf8) else { return }
                _ = try? await web?.evaluateJavaScript("window.dekuGameFly && window.dekuGameFly(\(list))")
            }
        }
    }
}
