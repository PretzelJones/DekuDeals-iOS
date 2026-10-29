import WebKit

/// Makes the site look like the official app's pages: the site's own header rows (logo and login, region and
/// platforms, Browse / My Lists / Search) are hidden, since the app has its own bars, and so are ad slots, the
/// "go ad-free" banners and the footer. A second script reads the header's menus (Browse, My Lists, account links)
/// for the More tab, so its list matches the signed-in user's own lists.
enum SiteChrome {
    static let hideCSS = ".nav-area .navbar-1,.nav-area .navbar-15,.nav-area .navbar-2,.ad-unit,[data-nudge-for],"
        + "body > footer,[id^=\"google_ads_iframe\"],ins.adsbygoogle,"
        + ".search-header > .ml-auto,.search-left{display:none !important}"
        // The page starts below the app's top bar, which it runs under (the app sets the height).
        + "html{padding-top:var(--deku-top,0px) !important}"

    /// Physical lists give each grid card a box photo in a wide frame; a tall frame lets the photo fill it, with no card behind it.
    static let gridCSS = ".browse-cards.view-grid .img-wrapper{aspect-ratio:7/10 !important;background:none !important;"
        + "padding:0 !important;box-shadow:none !important;border:0 !important}"
        + ".browse-cards.view-grid .img-wrapper img{width:100% !important;height:100% !important;object-fit:contain !important}"

    static let styleScript = WKUserScript(source: """
        (function () {
          var style = document.createElement('style');
          style.textContent = '\(hideCSS + gridCSS)';
          (document.head || document.documentElement).appendChild(style);
        })();
        """, injectionTime: .atDocumentStart, forMainFrameOnly: true)

    /// The "View all >>" link under each home page section title: a blue pill with a chevron.
    static let moreScript = WKUserScript(source: #"""
        (function () {
          // The Supporter promos ("Support your deal-hunting community", "Go ad-free", ...) are taken out of the page;
          // the site's styles outrank any hiding rule, and pages load more of them as they go.
          var promos = '[data-promo-name],[data-promo-slot],.supporter-cta,.supporter-cta-banner,[data-nudge-for],.ad-unit';
          var sweep = function () { document.querySelectorAll(promos).forEach(function (el) { el.remove(); }); };
          sweep();
          new MutationObserver(sweep).observe(document.documentElement, { childList: true, subtree: true });
          var links = document.querySelectorAll('.view-all');
          if (!links.length) return;
          if (!document.getElementById('deku-more-style')) {
            var style = document.createElement('style');
            style.id = 'deku-more-style';
            style.textContent = '.view-all{display:inline-flex !important;align-items:center;gap:6px;margin-top:6px;padding:7px 8px 7px 16px;'
              + 'border-radius:999px;background:#1aa6dc;color:#fff !important;font-size:15px;font-weight:600;line-height:1.2}'
              + '.view-all.d-none{display:none !important}'
              + '@media (min-width:992px){.view-all.d-lg-inline{display:inline-flex !important}.view-all.d-lg-none{display:none !important}}'
              + '.view-all:after{content:"";width:8px;height:8px;margin:0 8px 0 2px;border:solid #fff;border-width:2.5px 2.5px 0 0;'
              + 'transform:rotate(45deg)}';
            document.head.appendChild(style);
          }
          links.forEach(function (el) { el.textContent = el.textContent.replace(/[\s\u00a0>\u00bb]+$/, '').trim(); });
        })();
        """#, injectionTime: .atDocumentEnd, forMainFrameOnly: true)

    static let menuScript = WKUserScript(source: """
        (function () {
          var area = document.querySelector('.nav-area');
          if (!area || !window.webkit || !window.webkit.messageHandlers.menu) return;
          var clean = function (s) { return (s || '').replace(/\\s+/g, ' ').trim(); };
          var sections = [], seen = {};
          area.querySelectorAll('.nav-item.dropdown').forEach(function (li) {
            var menu = li.querySelector('.dropdown-menu');
            if (!menu || menu.classList.contains('country-select')) return;
            var toggle = li.querySelector('.dropdown-toggle');
            var title = clean(toggle && toggle.textContent);
            if (!title || seen[title]) return;
            var items = [];
            menu.querySelectorAll('a.dropdown-item[href]').forEach(function (a) {
              if (a.classList.contains('dropdown-toggle') || a.getAttribute('data-method')) return;
              var text = clean(a.textContent);
              if (text) items.push([text, a.href]);
            });
            if (items.length) { seen[title] = true; sections.push({ title: title, items: items }); }
          });
          var top = [], topSeen = {};
          area.querySelectorAll('a.nav-link[href]').forEach(function (a) {
            if (a.closest('.dropdown-menu') || a.classList.contains('dropdown-toggle') || a.getAttribute('data-method')) return;
            var text = clean(a.textContent), href = a.getAttribute('href');
            if (!text || !href || href === '#' || topSeen[text]) return;
            topSeen[text] = true;
            top.push([text, a.href]);
          });
          window.webkit.messageHandlers.menu.postMessage(JSON.stringify({ sections: sections, top: top }));
        })();
        """, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
}

extension SiteChrome {
    /// On a game's page, hides the "Also available at…" price table (imports, third-party sellers, out-of-stock rows):
    /// its heading, the table and the notes under it, up to the next heading.
    static let alsoAvailableScript = WKUserScript(source: """
        (function () {
          if (!/^\\/items\\/[^\\/]+\\/?$/.test(location.pathname)) return;
          function hide() {
            var table = document.querySelector('table.item-price-table');
            if (!table) return;
            var hiding = false;
            Array.from(table.parentElement.children).forEach(function (el) {
              var heading = el.tagName === 'DIV' ? el.querySelector('h1, h2, h3, h4, h5, h6') : null;
              if (heading) hiding = /^\\s*Also available at/i.test(heading.textContent);
              if (hiding) el.style.display = 'none';
            });
          }
          hide();
          new MutationObserver(hide).observe(document.body, { childList: true, subtree: true });
        })();
        """, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
}

/// The site's header menus, as the More tab lists them.
struct SiteMenu: Decodable, Equatable {
    struct Section: Decodable, Equatable {
        let title: String
        let items: [[String]]
    }
    let sections: [Section]
    let top: [[String]]
}

extension SiteChrome {
    /// On a list page (Hottest Deals, Games, ...), hides the site's own sort, view and filter controls, reads their
    /// options for the app's sheets, and adds a compact row of three buttons in their place.
    static let controlsScript = WKUserScript(source: #"""
        (function () {
          var header = document.querySelector('.search-header');
          var handlers = window.webkit && window.webkit.messageHandlers;
          if (!header || !handlers || !handlers.listControls) return;
          // Icon-font glyphs in the site's text mean nothing outside its pages (they show as boxes).
          var clean = function (s) { return (s || '').replace(/[\uE000-\uF8FF]/g, '').replace(/\s+/g, ' ').trim(); };
          var all = function (root, sel) { return Array.prototype.slice.call(root.querySelectorAll(sel)); };

          // The site's "Metacritic" scores are called critic and user scores here.
          var rename = function (t) {
            return t.replace(/^Metacritic \(metascore\)$/i, 'Critic score').replace(/^Metacritic \(user score\)$/i, 'User score')
              .replace(/^Metacritic score$/i, 'Critic score');
          };
          var sorts = all(header, '.search_sort a.dropdown-item').map(function (a) {
            return { title: rename(clean(a.textContent)), href: a.href, active: a.classList.contains('active') };
          });
          var sortButton = document.getElementById('sort-dropdown');
          var sortTitle = rename(clean(sortButton && sortButton.textContent).replace(/^Sort by:\s*/i, ''));

          var views = [], seenView = {};
          all(header, 'ul.pagination a[title$=" view"]').forEach(function (a) {
            var title = a.getAttribute('title');
            if (seenView[title]) return;
            seenView[title] = true;
            views.push({ title: title, href: a.href, active: !!(a.parentElement && a.parentElement.classList.contains('active')) });
          });

          var chips = all(document, '.search-left a.search-left-item').map(function (a) {
            var strong = a.querySelector('strong');
            var label = clean(strong && strong.textContent);
            var value = clean(clean(a.textContent).slice(label.length).replace(/^\s*:/, ''));
            return { label: label, value: value, href: a.href };
          }).filter(function (c) { return c.label && c.label !== 'Format'; });

          // The one setting a facet link changes, so a choice can be rebuilt on whatever the address is by then.
          var current = new URLSearchParams(location.search);
          var change = function (a) {
            var found = null;
            new URL(a.href).searchParams.forEach(function (value, key) {
              if (key !== 'page' && current.get(key) !== value) found = { key: key, value: value };
            });
            return found;
          };
          var forms = [];
          var facets = all(document, '.search-left .search-facet.card').map(function (card) {
            var head = card.querySelector('.card-header');
            var items = all(card, 'a.search-facet-item').map(function (a) {
              var c = change(a);
              return { title: clean(a.textContent), href: a.href, key: c && c.key, value: c && c.value };
            });
            var form = card.querySelector('form'), fields = [], index = -1;
            if (form) {
              index = forms.push(form) - 1;
              all(form, 'input').forEach(function (input) {
                if (input.type === 'hidden' || !input.name) return;
                fields.push({ name: input.name, placeholder: input.placeholder || '' });
              });
            }
            return { title: rename(clean(head && head.textContent)), items: items, fields: fields, form: index };
          }).filter(function (f) { return f.title && f.title !== 'Format' && f.title !== 'Store' && (f.items.length || f.fields.length); });

          // A field facet's form, with the typed values, as the site would send it (keeping the other filters).
          window.dekuApplyForm = function (index, values) {
            var form = forms[index];
            if (!form) return;
            var params = new URLSearchParams();
            Array.prototype.forEach.call(form.elements, function (el) {
              if (!el.name || el.tagName === 'BUTTON' || el.type === 'submit') return;
              var value = el.type === 'hidden' ? el.value : (values[el.name] || '');
              if (value !== '') params.append(el.name, value);
            });
            location.replace(location.pathname + '?' + params.toString());
          };

          // The row of Sort / Filters / Format / layout is drawn by the app in its top bar; this empty, hidden one
          // marks lists that have it.
          var row = document.getElementById('deku-controls');
          if (row) row.remove();
          row = document.createElement('div');
          row.id = 'deku-controls';
          row.style.display = 'none';
          header.insertAdjacentElement('afterend', row);
          var other = views.filter(function (v) { return !v.active; })[0];

          // The page number and count, for the app's page selector (which replaces the site's own page links).
          var current = 0, last = 0;
          var pager = document.querySelector('.pagination_controls');
          if (pager) {
            var activeItem = pager.querySelector('.page-item.active');
            current = activeItem ? parseInt(clean(activeItem.textContent), 10) || 1 : 1;
            last = current;
            pager.querySelectorAll('.page-link').forEach(function (a) {
              var n = parseInt(clean(a.textContent), 10);
              if (n > last) last = n;
            });
            document.querySelectorAll('.pagination_controls').forEach(function (el) { el.style.display = 'none'; });
          }

          // Sent again whenever the app asks: a page restored by going back doesn't run this script a second time.
          window.dekuSendControls = function () {
            handlers.listControls.postMessage(JSON.stringify({ sortTitle: sortTitle, sorts: sorts, chips: chips, facets: facets,
              page: current, pages: last, layout: other ? { title: other.title, href: other.href } : null }));
          };
          window.dekuSendControls();
        })();
        """#, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
}

/// A list page's sort, filter and view options, read from the site's own controls.
struct ListControls: Decodable, Equatable {
    struct Choice: Decodable, Equatable, Identifiable {
        let title: String
        let href: String
        var active: Bool?
        /// The address setting this choice changes (a filter's name and value).
        var key: String?
        var value: String?
        var id: String { href }
    }
    struct Chip: Decodable, Equatable, Identifiable {
        let label: String
        let value: String
        let href: String
        var id: String { href }
    }
    struct Field: Decodable, Equatable {
        let name: String
        let placeholder: String
    }
    struct Facet: Decodable, Equatable, Identifiable {
        let title: String
        let items: [Choice]
        let fields: [Field]
        let form: Int
        var id: String { title }
    }
    let sortTitle: String
    let sorts: [Choice]
    let chips: [Chip]
    let facets: [Facet]
    /// The other layout (list or grid) to switch to.
    var layout: Choice?
    /// The page shown and the number of pages (0 when the list has no page links).
    var page: Int?
    var pages: Int?
}

/// Which of the app's sheets a list page's buttons open.
enum ControlPanel: String, Identifiable {
    case sort, filters, format
    var id: String { rawValue }
}
