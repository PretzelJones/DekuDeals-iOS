import Combine
import PhotosUI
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
        page.showsSearchBar = tab == .search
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
    /// Where the top bar ends, from the top of the screen: the Browse list starts below it.
    @State private var topBarBottom: CGFloat = 0

    /// Tapping the tab already shown goes back to its first page (Browse: back to its menu).
    private var tabSelection: Binding<SiteTab> {
        Binding(
            get: { selection },
            set: { tab in
                if tab == .browse && (tab == selection || !opened.contains(.browse)) { browseMenu = true }
                // The Search tab opens ready to type.
                if tab == .search { pages.page(.search).searchRequest += 1 }
                if tab == selection, tab != .browse { pages.page(tab).goToRoot() }
                opened.insert(tab)
                selection = tab
            })
    }

    var body: some View {
        // Every opened tab keeps its web view; only the selected one shows. The tab bar and page selector float over
        // the page in their own glass, and shrink together as it scrolls.
        ZStack {
            ForEach(SiteTab.allCases) { tab in
                if opened.contains(tab) {
                    screen(tab)
                        .opacity(selection == tab ? 1 : 0)
                        .allowsHitTesting(selection == tab)
                        .accessibilityHidden(selection != tab)
                }
            }
        }
        .background(Color(.systemBackground))
        .overlay(alignment: .bottom) { FloatingBars(page: pages.page(selection), selection: tabSelection) }
        .tint(Theme.blue)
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
                    // The menu stays until the chosen page is showing behind it.
                    BrowseMenu(menu: pages.menu, topInset: topBarBottom) { url in
                        pages.page(.browse).open(url) {
                            withAnimation(.easeOut(duration: 0.25)) { browseMenu = false }
                        }
                    }
                    .transition(.opacity)
                }
            }
            .overlay { SearchHistoryOverlay(page: pages.page(tab), topInset: topBarBottom) }
            .ignoresSafeArea(.container, edges: [.top, .bottom])
            .safeAreaInset(edge: .top, spacing: 0) {
                TopBar(choice: pages.choice, page: pages.page(tab), home: { pages.page(.home).goToRoot(); selection = .home },
                       account: { showingAccount = true })
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { topBarBottom = $0 }
            }
    }
}

/// The tab bar and, on a list with several pages, the page selector above it, floating over the page in glass. As the
/// page scrolls down they shrink together: the tab bar to a small circle with the current tab's icon, at the left,
/// the selector to a small pill with the page number beside it. Scrolling up grows them back. One number
/// (`barProgress`, 0 to 1) drives both, so they always move in step.
private struct FloatingBars: View {
    @ObservedObject var page: WebPage
    @Binding var selection: SiteTab

    private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
    private func ramp(_ t: CGFloat, _ from: CGFloat, _ to: CGFloat) -> CGFloat { min(1, max(0, (t - from) / (to - from))) }

    var body: some View {
        let p = page.barProgress
        GeometryReader { geo in
            let full = geo.size.width - 32
            ZStack(alignment: .bottomLeading) {
                if let paging = page.paging { selector(paging, p: p, full: full) }
                tabBar(p: p, full: full)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .padding(.leading, 16)
            .padding(.bottom, 4)
            .animation(page.barSettling ? .smooth(duration: 0.6) : nil, value: p)
        }
        .frame(height: 150)
    }

    private func tabBar(p: CGFloat, full: CGFloat) -> some View {
        ZStack {
            HStack(spacing: 0) {
                ForEach(SiteTab.allCases) { tab in
                    Button { selection = tab } label: {
                        VStack(spacing: 2) {
                            Image(systemName: tab.symbol).font(.system(size: 20))
                            Text(tab.title).font(.caption2)
                        }
                        .foregroundStyle(selection == tab ? Theme.blue : Color.primary)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background { if selection == tab { Capsule().fill(Theme.blue.opacity(0.15)) } }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 6)
            .frame(width: full)
            .opacity(1 - ramp(p, 0, 0.35))
            .allowsHitTesting(p < 0.3)

            Button { page.showBars() } label: {
                Image(systemName: selection.symbol).font(.system(size: 20)).foregroundStyle(Theme.blue)
                    .frame(width: 52, height: 52).contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Show tab bar")
            .opacity(ramp(p, 0.65, 1))
            .allowsHitTesting(p > 0.7)
        }
        .frame(width: lerp(full, 52, p), height: lerp(64, 52, p))
        .clipShape(Capsule())
        .modifier(GlassCapsule())
    }

    private func selector(_ paging: (page: Int, pages: Int), p: CGFloat, full: CGFloat) -> some View {
        let current = paging.page, last = paging.pages
        return ZStack {
            HStack {
                Button { page.goToPage(current - 1) } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 40).contentShape(Rectangle())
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
                    Image(systemName: "chevron.right").frame(width: 44, height: 40).contentShape(Rectangle())
                }
                .disabled(current >= last)
                .accessibilityLabel("Next page")
            }
            .font(.body.weight(.semibold))
            .tint(.primary)
            .padding(.horizontal, 8)
        }
        // Shrunk, it slides down beside the small tab bar circle and fills the rest of the row, controls and all.
        .frame(width: lerp(full, full - 60, p), height: 52)
        .clipShape(Capsule())
        .modifier(GlassCapsule())
        .offset(x: lerp(0, 60, p), y: lerp(-(64 + 8), 0, p))
    }
}

/// A capsule of the system's glass (iOS 26), or blurred material before it.
private struct GlassCapsule: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.glassEffect(.regular, in: Capsule())
        } else {
            content.background(.ultraThinMaterial, in: Capsule()).overlay(Capsule().stroke(Color.white.opacity(0.3)))
        }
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
                    ProfilePictureRow()
                        .padding(.bottom, 10)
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
            // The Search tab's search page and results have the app's search field (not on pages opened from them).
            if page.showsSearchBar, page.searchQuery != nil, !page.compact { SearchField(page: page) }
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
        .animation(.easeInOut(duration: 0.25), value: page.controls != nil)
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
                Spacer()
                Button(action: account) {
                    ProfileIcon(size: page.compact ? 22 : 30)
                        .frame(width: 44, height: page.compact ? 32 : 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Account")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, page.compact ? 2 : 4)
    }
}

/// The Search tab's search field, under the logo: it shows what the page on screen searched for, and Search on the
/// keyboard loads the results. While typing, Cancel beside it puts the keyboard away.
private struct SearchField: View {
    @ObservedObject var page: WebPage
    @FocusState private var searching: Bool
    @State private var query = ""

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search games, DLC and more", text: $query)
                    .focused($searching)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onSubmit(search)
                if searching, !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear")
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(Color(.tertiarySystemFill), in: Capsule())
            .contentShape(Capsule())
            .onTapGesture { searching = true }
            if searching {
                Button("Cancel") {
                    searching = false
                    query = page.searchQuery ?? ""
                }
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .animation(.smooth(duration: 0.25), value: searching)
        .onChange(of: page.url, initial: true) { if let q = page.searchQuery { query = q } }
        .onChange(of: page.searchRequest) { searching = true }
        .onChange(of: searching) { page.searchFocused = searching }
        .onChange(of: page.searchFocused) { if !page.searchFocused { searching = false } }
        .onChange(of: query) { page.searchDraft = query }
        .onChange(of: page.searchPrefill) { query = page.searchDraft }
        .onDisappear { page.searchFocused = false }
    }

    private func search() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        searching = false
        guard !text.isEmpty else { return }
        page.search(text)
    }
}

/// The recent searches, over the page while the search field has the cursor: tap one to search again, the arrow puts it
/// in the field to change, swipe to remove. They narrow as you type.
private struct SearchHistoryOverlay: View {
    @ObservedObject var page: WebPage
    @ObservedObject private var history = SearchHistory.shared
    let topInset: CGFloat

    var body: some View {
        let terms = history.matching(page.searchDraft)
        if page.showsSearchBar, page.searchFocused, !terms.isEmpty {
            List {
                Section {
                    ForEach(terms, id: \.self) { term in
                        Button { page.searchFocused = false; page.search(term) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary)
                                Text(term).foregroundStyle(.primary).lineLimit(1)
                                Spacer(minLength: 8)
                                Button { page.searchDraft = term; page.searchPrefill += 1 } label: {
                                    Image(systemName: "arrow.up.left").foregroundStyle(.secondary).frame(width: 36, height: 36)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Use \(term) in the search field")
                            }
                        }
                        .swipeActions { Button("Delete", role: .destructive) { history.remove(term) } }
                    }
                } header: {
                    HStack {
                        Text("Recent searches")
                        Spacer()
                        Button("Clear") { history.clear() }.textCase(nil)
                    }
                }
            }
            .listStyle(.plain)
            .scrollDismissesKeyboard(.interactively)
            .background(Color(.systemBackground))
            .padding(.top, topInset)
            .background(Color(.systemBackground))
            .transition(.opacity)
        }
    }
}

/// A list's Sort, Filters and layout buttons, under the logo in the same bar. Each opens its sheet.
private struct ControlsRow: View {
    @ObservedObject var page: WebPage
    let controls: ListControls

    var body: some View {
        HStack(spacing: 8) {
            if !controls.sorts.isEmpty {
                pill("Sort: \(controls.sortTitle)", chevron: true, wide: true) { page.panel = .sort }
            }
            if !page.chips.isEmpty || !controls.facets.isEmpty || page.url.flatMap(FormatURL.format(of:)) != nil {
                let count = page.chips.count + (page.url.flatMap(FormatURL.format(of:)).inUse ? 1 : 0)
                pill(count == 0 ? "Filters" : "Filters · \(count)", on: count > 0) {
                    page.panel = .filters
                }
            }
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
    let topInset: CGFloat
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
        .contentMargins(.top, topInset, for: .scrollContent)
        .contentMargins(.bottom, 90, for: .scrollContent)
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

/// The profile picture chosen in the account sheet, kept on this device and shown in the top bar.
@MainActor
final class ProfilePicture: ObservableObject {
    static let shared = ProfilePicture()
    @Published private(set) var image: UIImage?

    private static var file: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("profile.jpg")
    }

    private init() { image = UIImage(contentsOfFile: Self.file.path) }

    /// Keeps a picture, made square and small enough for an icon.
    func set(_ picked: UIImage) {
        let side = min(picked.size.width, picked.size.height)
        let crop = CGRect(x: (picked.size.width - side) / 2, y: (picked.size.height - side) / 2, width: side, height: side)
        let target = CGSize(width: 240, height: 240)
        let square = UIGraphicsImageRenderer(size: target).image { _ in
            picked.draw(in: CGRect(x: -crop.minX * target.width / side, y: -crop.minY * target.height / side,
                                   width: picked.size.width * target.width / side, height: picked.size.height * target.height / side))
        }
        try? square.jpegData(compressionQuality: 0.85)?.write(to: Self.file, options: .atomic)
        image = square
    }

    func remove() {
        try? FileManager.default.removeItem(at: Self.file)
        image = nil
    }
}

/// The profile picture in a circle, or the generic account symbol when there is none.
struct ProfileIcon: View {
    @ObservedObject private var picture = ProfilePicture.shared
    let size: CGFloat

    var body: some View {
        if let image = picture.image {
            Image(uiImage: image).resizable().scaledToFill()
                .frame(width: size, height: size)
                .clipShape(Circle())
                .overlay(Circle().stroke(Theme.blue, lineWidth: 1.5))
        } else {
            Image(systemName: "person.crop.circle").font(.system(size: size * 0.9)).foregroundStyle(Theme.blue)
        }
    }
}

/// The account sheet's row for choosing (or removing) the profile picture from the photo library.
private struct ProfilePictureRow: View {
    @ObservedObject private var picture = ProfilePicture.shared
    @State private var item: PhotosPickerItem?

    var body: some View {
        HStack(spacing: 12) {
            ProfileIcon(size: 44)
            Text("Profile picture")
            Spacer()
            PhotosPicker(selection: $item, matching: .images) {
                Text(picture.image == nil ? "Choose" : "Change")
            }
            if picture.image != nil {
                Button("Remove", role: .destructive) { picture.remove() }
                    .padding(.leading, 8)
            }
        }
        .onChange(of: item) { _, picked in
            guard let picked else { return }
            Task {
                if let data = try? await picked.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    picture.set(image)
                }
                item = nil
            }
        }
    }
}
