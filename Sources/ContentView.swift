import Combine
import SwiftUI

/// The tabs of the official Deku Deals app's bottom bar, each a page on the site.
enum SiteTab: String, CaseIterable, Identifiable {
    case home, wishlist, search, collection, browse

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .home: return "house.fill"
        case .wishlist: return "bell.fill"
        case .search: return "magnifyingglass"
        case .collection: return "bookmark.fill"
        case .browse: return "square.grid.2x2.fill"
        }
    }
    var root: URL {
        let path: String
        switch self {
        case .home: path = "/"
        case .wishlist: path = "/wishlist"
        case .search: path = "/mobile/search"
        case .collection: path = "/collection"
        case .browse: path = "/"
        }
        return URL(string: path, relativeTo: WebPage.site)!.absoluteURL
    }
}

/// One web view per tab, made the first time the tab is opened and kept so each tab stays where it was.
@MainActor
final class TabPages: ObservableObject {
    let choice = FormatChoice()
    /// The site's header menus, from the last page any tab loaded (they include the signed-in user's lists).
    @Published private(set) var menu: SiteMenu?
    private var pages: [SiteTab: WebPage] = [:]

    func page(_ tab: SiteTab) -> WebPage {
        if let page = pages[tab] { return page }
        let page = WebPage(root: tab.root, choice: choice)
        page.onMenu = { [weak self] menu in if self?.menu != menu { self?.menu = menu } }
        pages[tab] = page
        return page
    }

    func opened(_ tab: SiteTab) -> Bool { pages[tab] != nil }

    /// The account pages, in a web view of their own (shown in a sheet) so no tab loses its place to them.
    private(set) lazy var accountPage = WebPage(root: URL(string: "/account", relativeTo: WebPage.site)!.absoluteURL, choice: choice)
}

/// The site in web views, each tab under a bar with the Deku Deals logo, in the system tab bar.
struct ContentView: View {
    @StateObject private var pages = TabPages()
    @State private var selection: SiteTab = .home
    /// Tabs opened so far; a tab's web view is made (and its page loaded) the first time it is opened.
    @State private var opened: Set<SiteTab> = [.home]
    /// The Browse tab shows its menu until a link in it is opened; tapping Browse again shows the menu.
    @State private var browseMenu = true
    @State private var showingAccount = false

    /// Tapping the tab already shown goes back to its first page (Browse: back to its menu).
    private var tabSelection: Binding<SiteTab> {
        Binding(
            get: { selection },
            set: { tab in
                if tab == .browse && (tab == selection || !opened.contains(.browse)) { browseMenu = true }
                if tab == selection, tab != .browse { pages.page(tab).goToRoot() }
                opened.insert(tab)
                selection = tab
            })
    }

    var body: some View {
        TabView(selection: tabSelection) {
            ForEach(SiteTab.allCases) { tab in
                Tab(tab.title, systemImage: tab.symbol, value: tab) {
                    if opened.contains(tab) { screen(tab) } else { Color.clear }
                }
            }
        }
        .tint(Theme.blue)
        .modifier(PagingTabBar(page: pages.page(selection)))
        .sheet(isPresented: $showingAccount) { AccountSheet(page: pages.accountPage) }
        // The choice is its own object, so the page follows it directly: picking All / Digital / Physical reloads the
        // page on screen (a list or a game's page) in that format at once.
        .onReceive(pages.choice.$format.dropFirst().removeDuplicates()) { format in pages.page(selection).apply(format) }
        .onChange(of: selection) { pages.page(selection).apply(pages.choice.format) }
    }

    private func screen(_ tab: SiteTab) -> some View {
        // The page runs under the translucent top bar and the glass tab bar; the web view keeps its first and last
        // lines clear of them.
        PageView(page: pages.page(tab))
            .overlay {
                if tab == .browse && browseMenu {
                    BrowseMenu(menu: pages.menu) { url in
                        pages.page(.browse).open(url)
                        browseMenu = false
                    }
                }
            }
            .ignoresSafeArea(.container, edges: [.top, .bottom])
            .safeAreaInset(edge: .top, spacing: 0) {
                TopBar(choice: pages.choice, page: pages.page(tab), home: { pages.page(.home).goToRoot(); selection = .home },
                       account: { showingAccount = true })
            }
    }
}

/// The tab bar shrinks while a page scrolls down, with the page selector (in the tab bar's own glass, while the
/// page on screen is a list of more than one page) moving beside it; iOS brings both back (iOS 26.1 and later).
private struct PagingTabBar: ViewModifier {
    @ObservedObject var page: WebPage

    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content
                .tabBarMinimizeBehavior(.onScrollDown)
                .tabViewBottomAccessory(isEnabled: page.paging != nil) { PageSelector(page: page) }
        } else {
            content
        }
    }
}

/// Previous, "Page N of M" (tap to pick a page), next.
private struct PageSelector: View {
    @ObservedObject var page: WebPage

    var body: some View {
        let current = page.paging?.page ?? 1, last = page.paging?.pages ?? 1
        HStack {
            Button { page.goToPage(current - 1) } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 36).contentShape(Rectangle())
            }
            .disabled(current <= 1)
            .accessibilityLabel("Previous page")
            Spacer()
            Menu {
                Picker("Page", selection: Binding(get: { current }, set: { page.goToPage($0) })) {
                    ForEach(1...max(last, 1), id: \.self) { Text("Page \($0)").tag($0) }
                }
            } label: {
                HStack(spacing: 4) {
                    Text("Page \(current) of \(last)").font(.subheadline.weight(.semibold))
                    Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.bold))
                }
                .foregroundStyle(.primary)
            }
            Spacer()
            Button { page.goToPage(current + 1) } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 36).contentShape(Rectangle())
            }
            .disabled(current >= last)
            .accessibilityLabel("Next page")
        }
        .font(.body.weight(.semibold))
        .tint(.primary)
        .padding(.horizontal, 8)
    }
}

/// The account pages over the current tab, closed with Done or a swipe down.
private struct AccountSheet: View {
    @ObservedObject var page: WebPage
    @Environment(\.dismiss) private var dismiss
    @AppStorage(GameFlyPlan.enabledKey) private var gameFly = true
    @AppStorage(GameFlyPlan.budgetKey) private var budgetPlan = true

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    Toggle(isOn: $gameFly) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("GameFly")
                            Text("Show rent and buy options on game pages").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if gameFly {
                        Toggle(isOn: $budgetPlan) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Budget Playable only")
                                Text("Only show games the Budget plan can rent").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.top, 8)
                    }
                }
                .tint(Theme.blue)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                Divider()
                PageView(page: page)
            }
                .ignoresSafeArea(.container, edges: .bottom)
                .navigationTitle("Account")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// One tab's web view, with its error message when a page doesn't load.
private struct PageView: View {
    @ObservedObject var page: WebPage

    var body: some View {
        WebView(page: page)
            .sheet(item: $page.panel) { panel in
                switch panel {
                case .sort: SortSheet(page: page)
                case .filters: FiltersSheet(page: page)
                case .format: FormatSheet(page: page)
                }
            }
            .overlay {
                if let problem = page.problem {
                    VStack(spacing: 12) {
                        Text("Couldn't load Deku Deals").font(.headline)
                        Text(problem).font(.footnote).multilineTextAlignment(.center)
                        Button("Try again") { page.reload() }.buttonStyle(.borderedProminent)
                    }
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                    .padding(24)
                }
            }
    }
}

/// Logo (tap for the home page) and the All / Digital / Physical choice, with the current tab's loading line.
private struct TopBar: View {
    @ObservedObject var choice: FormatChoice
    @ObservedObject var page: WebPage
    let home: () -> Void
    let account: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            logoRow
            if let controls = page.controls { ControlsRow(page: page, controls: controls) }
        }
        .frame(maxWidth: .infinity)
        .background(.bar)
        .overlay(alignment: .bottom) {
            if page.loading {
                ProgressView(value: page.progress).progressViewStyle(.linear).tint(Theme.blue)
            } else {
                Divider()
            }
        }
        .animation(.easeInOut(duration: 0.4), value: page.compact)
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { page.setTopInset($0) }
    }

    /// The format pill (where it applies), the logo (tap for the home page) and the account button.
    private var logoRow: some View {
        ZStack {
            Button(action: home) {
                Image("DekuLogo").resizable().scaledToFit().frame(height: page.compact ? 20 : 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Deku Deals home")
            HStack {
                if showsFormat { formatPill }
                Spacer()
                Button(action: account) {
                    Image(systemName: "person.crop.circle").font(.system(size: page.compact ? 20 : 26)).foregroundStyle(Theme.blue)
                        .frame(width: 44, height: page.compact ? 32 : 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Account")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, page.compact ? 2 : 4)
    }

    /// The pill is only where the format does something and nothing else offers it: game pages, and lists without
    /// their own row of controls. Home, search and the other pages ignore the format.
    private var showsFormat: Bool {
        guard let url = page.url else { return false }
        return FormatURL.isItem(url) || (FormatURL.isList(url) && page.rowMissing)
    }

    /// The current format, as a small button that opens the three choices.
    private var formatPill: some View {
        Menu {
            Picker("Format", selection: $choice.format) {
                ForEach(Format.allCases) { Text($0.title).tag($0) }
            }
        } label: {
            HStack(spacing: 4) {
                Text(choice.format.title).font(.subheadline.weight(.semibold))
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Theme.blue, in: Capsule())
        }
        .accessibilityLabel("Format: \(choice.format.title)")
    }
}

/// A list's Sort, Filters, Format and layout buttons, under the logo in the same bar. Each opens its sheet.
private struct ControlsRow: View {
    @ObservedObject var page: WebPage
    let controls: ListControls

    var body: some View {
        HStack(spacing: 8) {
            if !controls.sorts.isEmpty {
                pill("Sort: \(controls.sortTitle)", chevron: true, wide: true) { page.panel = .sort }
            }
            if !controls.chips.isEmpty || !controls.facets.isEmpty {
                pill(controls.chips.isEmpty ? "Filters" : "Filters · \(controls.chips.count)", on: !controls.chips.isEmpty) {
                    page.panel = .filters
                }
            }
            pill(format.title, chevron: true) { page.panel = .format }
            if let layout = controls.layout, let url = URL(string: layout.href, relativeTo: page.url)?.absoluteURL {
                Button { page.replace(url) } label: {
                    Image(systemName: layout.title.lowercased().hasPrefix("list") ? "list.bullet" : "square.grid.2x2")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 40, height: 32)
                        .overlay(Capsule().stroke(Color.secondary.opacity(0.5)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(layout.title)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    /// The format in the list's address (All when it has none).
    private var format: Format {
        let value = page.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
            .queryItems?.first { $0.name == FormatURL.listParameter }?.value
        return value.flatMap(Format.init(rawValue:)) ?? .all
    }

    private func pill(_ title: String, chevron: Bool = false, on: Bool = false, wide: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title).lineLimit(1).truncationMode(.tail)
                if chevron { Image(systemName: "chevron.down").font(.caption2.weight(.bold)) }
            }
            .frame(maxWidth: wide ? .infinity : nil, alignment: .leading)
            .font(.subheadline)
            .foregroundStyle(on ? Color.white : Color.primary)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(on ? Theme.blue : Color.clear, in: Capsule())
            .overlay(Capsule().stroke(on ? Theme.blue : Color.secondary.opacity(0.5)))
        }
        .buttonStyle(.plain)
    }
}

/// The Browse tab: the site's Browse links in a set order, then the signed-in user's own lists from the site's menu.
private struct BrowseMenu: View {
    let menu: SiteMenu?
    let open: (URL) -> Void

    private static let digital = "filter%5Bformat%5D=digital&filter%5Bdiscount%5D=discounted&sort=hottest"

    /// The site's Browse links, games first. The store deals are the games list narrowed to that store's sales.
    private static let groups: [(title: String?, items: [[String]])] = [
        (nil, [["Games", "/games"], ["Hottest Deals", "/hottest"], ["Recent Price Drops", "/recent-drops"],
               ["Bang for your Buck", "/bang-for-your-buck"], ["Ending Soon", "/ending-soon"], ["Most Wanted", "/most-wanted"],
               ["eShop Sales", "/eshop-sales"],
               ["PlayStation Store Deals", "/games?filter%5Bstore%5D=playstation_us&" + digital],
               ["Xbox Store Deals", "/games?filter%5Bstore%5D=microsoft_us&" + digital]]),
        ("More games", [["Upcoming Releases", "/upcoming-releases"], ["Recently Released", "/recently-released"],
                        ["Top Rated Games", "/top-rated"], ["Highly Rated", "/highest-rated"], ["Staff Picks", "/staff-picks"],
                        ["Deepest Discounts", "/deepest-discounts"], ["Newly Listed", "/newest-listings"],
                        ["Trending Games", "/trending"], ["Switch 2 Upgrades", "/switch-2-upgrades"],
                        ["Game-Key Cards", "/guides/about-game-key-card-games"], ["Accessory Guides", "/switch-2#guides"]]),
        ("Other", [["Hardware", "/hardware"], ["Gift Cards", "/giftcards"], ["amiibo", "/amiibo"], ["DLC", "/dlc"]]),
    ]

    var body: some View {
        List {
            ForEach(Array(Self.groups.enumerated()), id: \.offset) { _, group in
                Section(group.title ?? "Browse") { rows(group.items) }
            }
            // The user's own lists (Wishlist, Collection, custom lists) come from the site's menu.
            ForEach((menu?.sections ?? []).filter { !$0.title.localizedCaseInsensitiveContains("browse") }, id: \.title) { section in
                Section(section.title) { rows(section.items) }
            }
        }
        .listStyle(.insetGrouped)
    }

    @ViewBuilder
    private func rows(_ items: [[String]]) -> some View {
        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
            if item.count == 2, let url = URL(string: item[1], relativeTo: WebPage.site)?.absoluteURL {
                Button { open(url) } label: {
                    HStack {
                        Text(item[0]).foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                }
            }
        }
    }
}
