import Foundation
import Security
import WebKit

/// Wide game pictures (the ones the native app shows) for grid cards the site gives a box photo (physical lists).
/// Each game is asked for once, as its card comes near the screen, and remembered. The home server answers first;
/// when it can't (away from home, or a game it hasn't read), the page looks the game up on the site itself, slowly,
/// and the answer is remembered the same way. Until then the site's own picture stays.
@MainActor
final class HeroImages {
    static let shared = HeroImages()

    private static let base = URL(string: "http://192.168.2.9:8420/v1/games/")!
    private static let maxRunning = 2

    /// Slug to picture address; an empty address means the game has no wide picture.
    private var known: [String: String] = [:]
    private var waiting: [String: [(String) -> Void]] = [:]
    private var fallbacks: [String: [() -> Void]] = [:]
    private var queue: [String] = []
    private var running = 0
    private var pausedUntil = Date.distantPast
    private var saveTask: Task<Void, Never>?
    private let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("heroes.json")
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 4
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    init() {
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([String: String].self, from: data) {
            known = saved
        }
    }

    /// Calls `deliver` with each game's wide picture, now if it is known, otherwise once the server has answered.
    /// When the server can't answer, `fallback` is called so the page can look on the site instead.
    func want(_ slugs: [String], deliver: @escaping (String, String) -> Void, fallback: @escaping (String) -> Void) {
        for slug in slugs {
            if let address = known[slug] {
                if !address.isEmpty { deliver(slug, address) }
                continue
            }
            if waiting[slug] == nil { queue.append(slug) }
            waiting[slug, default: []].append { deliver(slug, $0) }
            fallbacks[slug, default: []].append { fallback(slug) }
        }
        pump()
    }

    /// A picture the page found on the site.
    func remember(_ slug: String, address: String) {
        guard address.contains("/images/") else { return }
        known[slug] = address
        scheduleSave()
    }

    private func giveUp(_ slug: String) {
        waiting[slug] = nil
        fallbacks.removeValue(forKey: slug)?.forEach { $0() }
    }

    private func pump() {
        while running < Self.maxRunning, !queue.isEmpty {
            guard Date() >= pausedUntil, let token = Self.token else {
                // Not reachable or not set up: the page looks on the site instead.
                let skipped = queue
                queue.removeAll()
                skipped.forEach(giveUp)
                return
            }
            let slug = queue.removeFirst()
            running += 1
            Task {
                let address = await fetch(slug, token: token)
                running -= 1
                if let address {
                    let calls = waiting.removeValue(forKey: slug) ?? []
                    fallbacks[slug] = nil
                    known[slug] = address
                    scheduleSave()
                    if !address.isEmpty { calls.forEach { $0(address) } }
                } else {
                    giveUp(slug)
                }
                pump()
            }
        }
    }

    /// The game's wide picture ("" for none), or nil when it can't be told now (not read yet, server away).
    private func fetch(_ slug: String, token: String) async -> String? {
        guard let encoded = slug.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        var request = URLRequest(url: Self.base.appendingPathComponent(encoded))
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        do {
            let (data, response) = try await session.data(for: request)
            switch (response as? HTTPURLResponse)?.statusCode {
            case 200:
                let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                let hero = object?["hero_image"] as? String ?? ""
                return hero.contains("/images/") ? hero : ""
            case 401:
                pausedUntil = Date().addingTimeInterval(600)
                return nil
            default:
                return nil
            }
        } catch {
            pausedUntil = Date().addingTimeInterval(30)
            return nil
        }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let self, !Task.isCancelled else { return }
            if let data = try? JSONEncoder().encode(self.known) { try? data.write(to: self.file, options: .atomic) }
        }
    }

    /// The server's token, read from the native app's Keychain item (shared through a Keychain access group), so
    /// it is set up in one place only.
    private static var token: String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.pattywagon.dekudeals.backend",
            kSecAttrAccount as String: "api-token",
            kSecAttrAccessGroup as String: "Z4JJZ2GKLM.com.pattywagon.dekudeals",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
              let value = String(data: data, encoding: .utf8), !value.isEmpty else { return nil }
        return value
    }
}

extension SiteChrome {
    /// Grid cards with a box photo (the site's physical lists) report their game as they come near the screen, and
    /// take the wide picture when the app has one, once it has loaded.
    static let heroScript = WKUserScript(source: #"""
        (function () {
          var handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.heroes;
          if (!handler || !window.IntersectionObserver) return;
          var cards = {}, asked = {}, pending = [], timer = null;
          var flush = function () {
            timer = null;
            if (pending.length) { handler.postMessage(JSON.stringify(pending)); pending = []; }
          };
          var observer = new IntersectionObserver(function (entries) {
            entries.forEach(function (entry) {
              if (!entry.isIntersecting) return;
              observer.unobserve(entry.target);
              var slug = entry.target.getAttribute('data-deku-slug');
              if (asked[slug]) return;
              asked[slug] = true;
              pending.push(slug);
              if (!timer) timer = setTimeout(flush, 150);
            });
          }, { rootMargin: '400px 0px' });
          var scan = function () {
            document.querySelectorAll('.browse-cards.view-grid .img-wrapper:not([data-deku-slug])').forEach(function (wrapper) {
              var card = wrapper.closest('.col') || wrapper.parentElement;
              var link = card && card.querySelector("a[href*='/items/']");
              var match = link && /\/items\/([^\/?#]+)/.exec(link.getAttribute('href'));
              if (!match) return;
              wrapper.setAttribute('data-deku-slug', match[1]);
              (cards[match[1]] = cards[match[1]] || []).push(wrapper);
              observer.observe(wrapper);
            });
          };
          window.dekuHero = function (slug, address) {
            var preload = new Image();
            preload.onload = function () {
              (cards[slug] || []).forEach(function (wrapper) {
                var img = wrapper.querySelector('img');
                if (!img) return;
                wrapper.querySelectorAll('source').forEach(function (s) { s.remove(); });
                img.removeAttribute('width');
                img.removeAttribute('height');
                img.classList.remove('tiny');
                img.style.cssText = 'width:100%;height:100%;object-fit:cover;';
                // The box photo's frame has padding and a backdrop; the wide picture fills it like a digital card.
                wrapper.style.padding = '0';
                wrapper.style.background = 'none';
                img.src = address;
              });
            };
            preload.src = address;
          };
          // The site lookup, for when the home server can't answer: one game at a time with a pause, only for cards
          // still near the screen, and it stops for a while if the site pushes back.
          var siteQueue = [], siteBusy = false, siteStopUntil = 0;
          var nearScreen = function (slug) {
            return (cards[slug] || []).some(function (w) {
              var r = w.getBoundingClientRect();
              return r.bottom > -400 && r.top < window.innerHeight + 400;
            });
          };
          var nextSite = function () {
            if (siteBusy || !siteQueue.length || Date.now() < siteStopUntil) return;
            var slug = siteQueue.shift();
            if (!nearScreen(slug)) {
              // Asked again when it comes back on screen.
              asked[slug] = false;
              (cards[slug] || []).forEach(function (w) { observer.observe(w); });
              nextSite();
              return;
            }
            siteBusy = true;
            fetch('/items/' + encodeURIComponent(slug), { credentials: 'same-origin' }).then(function (response) {
              if (!response.ok) { siteStopUntil = Date.now() + 5 * 60 * 1000; siteQueue = []; return null; }
              return response.text();
            }).then(function (html) {
              var match = html && /<meta[^>]+property=["']og:image["'][^>]+content=["']([^"']+)["']/i.exec(html);
              if (match && match[1].indexOf('/images/') >= 0) {
                window.dekuHero(slug, match[1]);
                window.webkit.messageHandlers.heroFound.postMessage(JSON.stringify([slug, match[1]]));
              }
            }).catch(function () {}).then(function () {
              setTimeout(function () { siteBusy = false; nextSite(); }, 1500);
            });
          };
          window.dekuHeroFromSite = function (slug) {
            if (siteQueue.indexOf(slug) < 0) siteQueue.push(slug);
            nextSite();
          };
          scan();
          new MutationObserver(scan).observe(document.body, { childList: true, subtree: true });
        })();
        """#, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
}

/// Passes the cards' games to `HeroImages` and the pictures back to the page, without keeping the page alive.
final class HeroRelay: NSObject, WKScriptMessageHandler {
    weak var web: WKWebView?
    init(web: WKWebView) { self.web = web }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let text = message.body as? String, let data = text.data(using: .utf8),
              let strings = try? JSONDecoder().decode([String].self, from: data) else { return }
        MainActor.assumeIsolated {
            if message.name == "heroFound" {
                if strings.count == 2 { HeroImages.shared.remember(strings[0], address: strings[1]) }
                return
            }
            HeroImages.shared.want(strings, deliver: { [weak web] slug, address in
                web?.evaluateJavaScript("window.dekuHero && window.dekuHero.apply(null, \(Self.json([slug, address])))")
            }, fallback: { [weak web] slug in
                web?.evaluateJavaScript("window.dekuHeroFromSite && window.dekuHeroFromSite.apply(null, \(Self.json([slug])))")
            })
        }
    }

    private static func json(_ values: [String]) -> String {
        (try? JSONSerialization.data(withJSONObject: values)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }
}
