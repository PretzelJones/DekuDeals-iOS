import WebKit

/// Blocks requests to ad networks (the site's ads come through Playwire's ramp.js and Google's ad
/// servers) with a WebKit content rule list. Cloudflare's bot check and the site's own analytics are not on it.
@MainActor
enum AdBlock {
    static let domains = [
        "intergient.com", "playwire.com",
        "doubleclick.net", "googlesyndication.com", "googletagservices.com", "googleadservices.com",
        "adservice.google.com", "imasdk.googleapis.com",
        "amazon-adsystem.com", "adnxs.com", "rubiconproject.com", "pubmatic.com", "openx.net",
        "casalemedia.com", "indexww.com", "criteo.com", "criteo.net", "3lift.com", "triplelift.com",
        "sharethrough.com", "adsrvr.org", "smartadserver.com", "yieldmo.com", "media.net", "teads.tv",
        "taboola.com", "outbrain.com", "gumgum.com", "kargo.com", "sonobi.com", "33across.com",
        "lijit.com", "sovrn.com", "moatads.com", "adsafeprotected.com", "doubleverify.com",
        "confiant-integrations.net", "id5-sync.com", "rlcdn.com",
    ]

    private static var list: WKContentRuleList?
    private static var waiting: [WKUserContentController] = []
    private static var compiling = false

    /// Adds the rules to a web view's content controller now, or as soon as they are compiled.
    static func apply(to controller: WKUserContentController) {
        if let list { controller.add(list); return }
        waiting.append(controller)
        guard !compiling else { return }
        compiling = true
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "DekuAdBlock", encodedContentRuleList: rulesJSON
        ) { compiled, _ in
            Task { @MainActor in
                list = compiled
                if let compiled { waiting.forEach { $0.add(compiled) } }
                waiting = []
            }
        }
    }

    /// One rule per domain: the rule language has no alternation. The pattern matches the domain and
    /// its subdomains.
    private static var rulesJSON: String {
        let rules = domains.map { domain -> String in
            let escaped = domain.replacingOccurrences(of: ".", with: "\\\\.")
            return #"{"trigger":{"url-filter":"^[^:]+://+([^:/]+\\.)?\#(escaped)[:/]"},"action":{"type":"block"}}"#
        }
        return "[" + rules.joined(separator: ",") + "]"
    }
}
