import SwiftUI
import UIKit

/// GameFly links open in the user's GameFly web app (`gameflyweb://open?url=<link>`), else in the GameFly app
/// (`gameflypersonal://open?url=<link>`), and in Safari when neither is installed. One place builds and opens them,
/// so every screen behaves the same.
enum GameFlyLink {
    /// An https address on gamefly.com or one of its subdomains.
    static func isGameFly(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
        return host == "gamefly.com" || host.hasSuffix(".gamefly.com")
    }

    /// The app's address for a GameFly link. Everything but letters, digits and `-._~` is percent-encoded,
    /// `:` `/` `?` `&` `=` `#` included (`.urlQueryAllowed` would leave `&` and `=` alone).
    static func appURL(for url: URL, scheme: String = "gameflyweb") -> URL? {
        var allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        allowed.insert(charactersIn: "-._~")
        guard let encoded = url.absoluteString.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: scheme + "://open?url=" + encoded)
    }

    /// Opens the link in the first of the GameFly web app, the GameFly app and Safari that takes it.
    @MainActor
    static func open(_ url: URL) {
        let apps = ["gameflyweb", "gameflypersonal"].compactMap { appURL(for: url, scheme: $0) }
        func attempt(_ index: Int) {
            guard index < apps.count else {
                UIApplication.shared.open(url, options: [:])
                return
            }
            UIApplication.shared.open(apps[index], options: [:]) { success in
                if !success { attempt(index + 1) }
            }
        }
        attempt(0)
    }

    /// For `.environment(\.openURL, ...)`: GameFly links go to the app, everything else is left to the system.
    static var action: OpenURLAction {
        OpenURLAction { url in
            guard isGameFly(url) else { return .systemAction }
            Task { @MainActor in open(url) }
            return .handled
        }
    }
}
