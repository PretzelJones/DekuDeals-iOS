import SwiftUI
import WebKit

/// The All / Digital / Physical choice, shared by every tab and remembered between launches.
@MainActor
final class FormatChoice: ObservableObject {
    private static let key = "format"
    @Published var format: Format {
        didSet { UserDefaults.standard.set(format.rawValue, forKey: Self.key) }
    }

    init() {
        format = UserDefaults.standard.string(forKey: Self.key).flatMap(Format.init(rawValue:)) ?? .physical
    }
}

/// One tab's web view on dekudeals.com, and what the bar shows for it: loading progress, errors.
@MainActor
final class WebPage: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    static let site = URL(string: "https://www.dekudeals.com/")!

    let web: InsetWebView
    let root: URL
    let choice: FormatChoice
    @Published private(set) var progress: Double = 0
    /// The page on screen.
    @Published private(set) var url: URL?
    /// Called with the site's header menus each time a page has loaded.
    var onMenu: ((SiteMenu) -> Void)?
    @Published private(set) var loading = false
    @Published var problem: String?
    /// The page's sort and filter options (list pages only) and the sheet its buttons asked for.
    @Published private(set) var controls: ListControls?
    @Published var panel: ControlPanel?
    /// True when a list page turned out to have no row of list controls (and so no format button of its own).
    @Published private(set) var rowMissing = false
    /// The list's page and page count, while the page on screen is a list with more than one page.
    @Published private(set) var paging: (page: Int, pages: Int)? { didSet { fitUnderBars() } }
    /// How far the bars have shrunk to give the page room: 0 is full size, 1 is small. It follows the scroll.
    @Published private(set) var barProgress: CGFloat = 0
    /// True while the bars glide to rest after the scrolling stops (so that change is animated, and the scroll's own aren't).
    @Published private(set) var barSettling = false
    var compact: Bool { barProgress > 0.5 }
    private var settleTask: Task<Void, Never>?
    private var watchers: [NSKeyValueObservation] = []
    private var lastOffset: CGFloat = 0

    init(root: URL, choice: FormatChoice) {
        self.root = root
        self.choice = choice
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        AdBlock.apply(to: config.userContentController)
        config.userContentController.addUserScript(SiteChrome.styleScript)
        config.userContentController.addUserScript(SiteChrome.menuScript)
        config.userContentController.addUserScript(SiteChrome.moreScript)
        config.userContentController.addUserScript(SiteChrome.alsoAvailableScript)
        config.userContentController.addUserScript(SiteChrome.controlsScript)
        config.userContentController.addUserScript(SiteChrome.gameFlyScript)
        web = InsetWebView(frame: .zero, configuration: config)
        // The bars' room is kept by hand (see `fitUnderBars`), so pinned rows know exactly where the top bar ends.
        web.scrollView.contentInsetAdjustmentBehavior = .never
        super.init()
        web.navigationDelegate = self
        web.onSafeArea = { [weak self] in self?.fitUnderBars() }
        web.uiDelegate = self
        web.configuration.userContentController.add(MenuRelay(page: self), name: "menu")
        web.configuration.userContentController.add(ControlsRelay(page: self), name: "listControls")
        web.configuration.userContentController.add(ControlsRelay(page: self), name: "listPanel")
        web.configuration.userContentController.add(GameFlyRelay(web: web), name: "gamefly")
        web.allowsBackForwardNavigationGestures = true
        let refresh = UIRefreshControl()
        refresh.addTarget(self, action: #selector(pulled(_:)), for: .valueChanged)
        web.scrollView.refreshControl = refresh
        watchers.append(web.observe(\.estimatedProgress) { [weak self] web, _ in
            Task { @MainActor in self?.progress = web.estimatedProgress }
        })
        watchers.append(web.observe(\.url) { [weak self] web, _ in
            Task { @MainActor in self?.url = web.url }
        })
        watchers.append(web.observe(\.isLoading) { [weak self] web, _ in
            Task { @MainActor in self?.loading = web.isLoading }
        })
        watchers.append(web.scrollView.observe(\.contentOffset) { [weak self] scroll, _ in
            let y = scroll.contentOffset.y + scroll.adjustedContentInset.top
            let end = scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.top + scroll.adjustedContentInset.bottom
            Task { @MainActor in self?.scrolled(to: y, end: end, byUser: scroll.isTracking || scroll.isDecelerating) }
        })
        web.load(URLRequest(url: FormatURL.setting(choice.format, on: root)))
    }

    /// Shrinks the bars as the page is scrolled down by hand and grows them as it is scrolled up, as far as the finger
    /// goes; when the scrolling stops they finish the way it was heading. The top and the end of the page always show
    /// them in full (the bounce past either end isn't scrolling).
    private func scrolled(to y: CGFloat, end: CGFloat, byUser: Bool) {
        let delta = y - lastOffset
        lastOffset = y
        if y < 40 || y > end - 40 { settle(to: 0); return }
        // A jump of many points is the page being moved (a new page, the bars changing size), not a finger.
        guard byUser, delta != 0, abs(delta) < 60 else { return }
        barSettling = false
        barProgress = min(1, max(0, barProgress + delta / (delta > 0 ? 90 : 140)))
        let target: CGFloat = delta > 0 ? 1 : 0
        settleTask?.cancel()
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            self?.settle(to: target)
        }
    }

    private func settle(to target: CGFloat) {
        guard barProgress != target else { return }
        settleTask?.cancel()
        barSettling = true
        barProgress = target
    }

    /// Brings the bars back to full size.
    func showBars() { settle(to: 0) }

    /// Shows the page in the chosen format, if it takes one and isn't already in it. The new address replaces the
    /// current history entry, so the format acts as a filter: swiping back leaves the page instead of stepping
    /// through the formats that were tried.
    func apply(_ format: Format) {
        guard let url = web.url, let shown = FormatURL.format(of: url), shown != format else { return }
        replace(FormatURL.setting(format, on: url))
    }

    /// Loads an address in place of the current history entry, so a changed filter or sort doesn't add a step to
    /// swipe back through.
    func replace(_ target: URL) {
        guard let quoted = try? JSONSerialization.data(withJSONObject: [target.absoluteString]),
              let list = String(data: quoted, encoding: .utf8) else {
            web.load(URLRequest(url: target))
            return
        }
        web.evaluateJavaScript("location.replace(\(list)[0])") { [weak web] _, error in
            if error != nil { web?.load(URLRequest(url: target)) }
        }
    }

    /// Every group of choices seen on a list (by page and title), in the order seen. A group leaves the page's
    /// options once one of its choices is in use, so the cache lets the sheet offer the others again.
    private var facetCache: [String: ListControls.Facet] = [:]
    private var facetOrder: [String: [String]] = [:]

    func setControls(_ controls: ListControls) {
        self.controls = controls
        if let page = controls.page, let pages = controls.pages, pages > 1, page >= 1 { paging = (page, pages) } else { paging = nil }
        let path = web.url?.path ?? ""
        for facet in controls.facets where facet.form < 0 && !facet.items.isEmpty {
            if facetCache[path + "|" + facet.title] == nil { facetOrder[path, default: []].append(facet.title) }
            facetCache[path + "|" + facet.title] = facet
        }
    }

    /// The groups of choices to offer: those on the page, and those with a choice already in use.
    var facetRows: [(facet: ListControls.Facet, current: ListControls.Chip?)] {
        guard let controls else { return [] }
        let path = web.url?.path ?? ""
        var rows: [(ListControls.Facet, ListControls.Chip?)] = []
        var seen = Set<String>()
        for title in facetOrder[path] ?? [] {
            if let chip = controls.chips.first(where: { $0.label == title }), let cached = facetCache[path + "|" + title] {
                rows.append((cached, chip)); seen.insert(title)
            } else if let present = controls.facets.first(where: { $0.title == title }) {
                rows.append((present, nil)); seen.insert(title)
            }
        }
        for facet in controls.facets where !seen.contains(facet.title) { rows.append((facet, nil)) }
        return rows
    }

    /// The page runs under the top bar, whose bottom edge is `bottom` points from the top of the web view.
    func setTopInset(_ bottom: CGFloat) {
        guard abs(topBarBottom - bottom) > 0.5 else { return }
        topBarBottom = bottom
        fitUnderBars()
    }

    private var topBarBottom: CGFloat = 0

    /// The page starts below the top bar (as padding the site's pinned row of controls also sticks under) and ends
    /// above the tab bar.
    private func fitUnderBars() {
        let scroll = web.scrollView
        // Room for the floating bars: the tab bar, the page selector above it (on a list with pages) and the margins.
        let bottom = web.safeAreaInsets.bottom + 4 + 64 + 12 + (paging == nil ? 0 : 60)
        scroll.contentInset.bottom = bottom
        scroll.verticalScrollIndicatorInsets = UIEdgeInsets(top: topBarBottom, left: 0, bottom: bottom, right: 0)
        web.evaluateJavaScript("document.documentElement.style.setProperty('--deku-top', '\(Int(topBarBottom.rounded()))px')")
    }

    /// Opens another page of the list on screen.
    func goToPage(_ number: Int) {
        guard let url = web.url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        var items = parts.queryItems ?? []
        items.removeAll { $0.name == "page" }
        items.append(URLQueryItem(name: "page", value: String(number)))
        parts.queryItems = items
        if let target = parts.url { web.load(URLRequest(url: target)) }
    }

    /// Sets one filter to a value, replacing whatever it was before.
    func setFilter(key: String, value: String) {
        guard let url = web.url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        var items = parts.queryItems ?? []
        items.removeAll { $0.name == key || $0.name == "page" }
        items.append(URLQueryItem(name: key, value: value))
        parts.queryItems = items
        if let target = parts.url { replace(target) }
    }

    /// A link from the sort or filter sheets. The filter sheet stays open for the next change; the sort sheet closes.
    func go(_ href: String, closing: Bool = false) {
        if closing { panel = nil }
        if let target = URL(string: href) { replace(target) }
    }

    /// Typed values for a field facet (price range, minimum rating), sent as the site's own form would.
    func applyForm(_ index: Int, values: [String: String]) {
        guard let data = try? JSONSerialization.data(withJSONObject: values), let json = String(data: data, encoding: .utf8) else { return }
        web.evaluateJavaScript("window.dekuApplyForm && window.dekuApplyForm(\(index), \(json))")
    }

    /// The same list with no filters.
    func clearFilters() {
        guard let url = web.url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        parts.queryItems = nil
        if let bare = parts.url { replace(FormatURL.setting(choice.format, on: bare)) }
    }

    @objc private func pulled(_ control: UIRefreshControl) {
        web.reload()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { control.endRefreshing() }
    }

    /// Loads a page on the site in the chosen format.
    func open(_ url: URL) { web.load(URLRequest(url: FormatURL.setting(choice.format, on: url))) }

    /// Back to the tab's first page.
    func goToRoot() { web.load(URLRequest(url: FormatURL.setting(choice.format, on: root))) }
    func reload() { problem = nil; web.reload() }

    // MARK: Navigation

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .allow }
        // GameFly links that are tapped go to the GameFly app; GameFly pages loading on their own (in an ad's frame)
        // are just stopped. Other sites open in Safari.
        if GameFlyLink.isGameFly(url) {
            if action.navigationType == .linkActivated, action.targetFrame?.isMainFrame != false {
                await MainActor.run { GameFlyLink.open(url) }
            }
            return .cancel
        }
        let host = url.host?.lowercased() ?? ""
        let onSite = host == "dekudeals.com" || host.hasSuffix(".dekudeals.com")
        if action.targetFrame?.isMainFrame != false, action.navigationType == .linkActivated, !onSite,
           url.scheme == "http" || url.scheme == "https" {
            await UIApplication.shared.open(url)
            return .cancel
        }
        // A list or game page with no format of its own gets the chosen one.
        if action.targetFrame?.isMainFrame == true, action.request.httpMethod == "GET", onSite,
           let replacement = FormatURL.redirect(url, chosen: choice.format) {
            webView.load(URLRequest(url: replacement))
            return .cancel
        }
        return .allow
    }

    /// Links that open a new window load here (retail links open in Safari through the check above).
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url {
            let host = url.host?.lowercased() ?? ""
            if GameFlyLink.isGameFly(url) { GameFlyLink.open(url) }
            else if host == "dekudeals.com" || host.hasSuffix(".dekudeals.com") { webView.load(action.request) }
            else { UIApplication.shared.open(url) }
        }
        return nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.evaluateJavaScript("window.dekuSendControls && window.dekuSendControls()")
        webView.evaluateJavaScript("!!document.getElementById('deku-controls')") { [weak self] result, _ in
            MainActor.assumeIsolated {
                let hasRow = (result as? Bool) ?? false
                self?.rowMissing = !hasRow && (webView.url.map(FormatURL.isList) ?? false)
            }
        }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        problem = nil
        rowMissing = false
        settleTask?.cancel()
        barSettling = false
        barProgress = 0
        paging = nil
        controls = nil
        fitUnderBars()
        // The bar follows a format chosen on the site itself (its own filters and links).
        if let url = webView.url, let shown = FormatURL.format(of: url), shown != choice.format {
            choice.format = shown
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { show(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { show(error) }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }

    private func show(_ error: Error) {
        let ns = error as NSError
        // Cancelled on purpose (a redirect to the filtered page, a link opened elsewhere).
        if ns.code == NSURLErrorCancelled || (ns.domain == "WebKitErrorDomain" && ns.code == 102) { return }
        problem = error.localizedDescription
    }
}

/// Passes the menu script's message on without the content controller keeping the page alive.
private final class MenuRelay: NSObject, WKScriptMessageHandler {
    weak var page: WebPage?
    init(page: WebPage) { self.page = page }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let text = message.body as? String, let data = text.data(using: .utf8),
              let menu = try? JSONDecoder().decode(SiteMenu.self, from: data) else { return }
        MainActor.assumeIsolated { page?.onMenu?(menu) }
    }
}

/// Passes the list controls' messages on without the content controller keeping the page alive.
private final class ControlsRelay: NSObject, WKScriptMessageHandler {
    weak var page: WebPage?
    init(page: WebPage) { self.page = page }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let text = message.body as? String else { return }
        MainActor.assumeIsolated {
            switch message.name {
            case "listPanel": page?.panel = ControlPanel(rawValue: text)
            default:
                if let data = text.data(using: .utf8), let controls = try? JSONDecoder().decode(ListControls.self, from: data) {
                    page?.setControls(controls)
                }
            }
        }
    }
}

/// The web view, filling its space.
struct WebView: UIViewRepresentable {
    let page: WebPage
    func makeUIView(context: Context) -> WKWebView { page.web }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

/// A web view that says when its safe area changes (the tab bar's room at the bottom).
final class InsetWebView: WKWebView {
    var onSafeArea: (() -> Void)?

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        onSafeArea?()
    }
}
