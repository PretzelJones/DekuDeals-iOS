import WebKit

/// Makes the site look like the official app's pages: the site's own header rows (logo and login, region and
/// platforms, Browse / My Lists / Search) are hidden, since the app has its own bars, and so are ad slots, the
/// "go ad-free" banners and the footer. A second script reads the header's menus (Browse, My Lists, account links)
/// for the More tab, so its list matches the signed-in user's own lists.
enum SiteChrome {
    static let hideCSS = ".nav-area .navbar-1,.nav-area .navbar-15,.nav-area .navbar-2,.ad-unit,[data-nudge-for],"
        + "body > footer,[id^=\"google_ads_iframe\"],ins.adsbygoogle,"
        + ".search-header > .ml-auto,.search-left,.mobile-search-form{display:none !important}"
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
          // The app shows the new page once the site has built it (or enough of it) and drawn something (and again for a page
          // restored by going back).
          var painted = false, built = document.readyState !== 'loading', sent = false;
          var ready = function () {
            if (sent || !painted || !built) return;
            sent = true;
            requestAnimationFrame(function () {
              setTimeout(function () { window.webkit.messageHandlers.ready.postMessage(1); }, 50);
            });
          };
          document.addEventListener('DOMContentLoaded', function () {
            built = true; watch.disconnect(); ready();
            // The whole page is in: the app drops list controls the page didn't send.
            setTimeout(function () { window.webkit.messageHandlers.ready.postMessage(2); }, 0);
          });
          // Lists and game pages don't wait for the whole page: a list is ready once its first two rows of games are
          // in with their pictures (or a moment after they arrive), a game's page once its prices are.
          var cardsSince = 0;
          var enough = function () {
            var cards = document.querySelectorAll('.browse-cards .col');
            if (cards.length >= 5) {
              if (!cardsSince) { cardsSince = Date.now(); setTimeout(check, 500); }
              var waiting = 0;
              for (var i = 0; i < 4; i++) {
                var img = cards[i].querySelector('img');
                if (img && !img.complete) { waiting++; img.addEventListener('load', check, { once: true }); }
              }
              return waiting === 0 || Date.now() - cardsSince >= 500;
            }
            var table = document.querySelector('table.item-price-table');
            return !!(table && table.nextElementSibling);
          };
          var watch = new MutationObserver(function () { check(); });
          var check = function () {
            if (built || !enough()) return;
            built = true;
            watch.disconnect();
            ready();
          };
          if (!built) watch.observe(document.documentElement, { childList: true, subtree: true });
          try {
            new PerformanceObserver(function (list, observer) {
              if (list.getEntriesByName('first-contentful-paint').length) { observer.disconnect(); painted = true; ready(); }
            }).observe({ type: 'paint', buffered: true });
          } catch (e) { painted = true; }
          // No paint report (or none ever comes): a moment after the page is built.
          setTimeout(function () { painted = true; ready(); }, 1200);
          window.addEventListener('pageshow', function (e) { if (e.persisted) window.webkit.messageHandlers.ready.postMessage(1); });
        })();
        """, injectionTime: .atDocumentStart, forMainFrameOnly: true)

    /// Removes the promos as the page is built, before they are ever drawn (`moreScript` runs when it is all there).
    static let promoScript = WKUserScript(source: #"""
        (function () {
          var promos = '[data-promo-name],[data-promo-slot],.supporter-cta,.supporter-cta-banner,[data-nudge-for],.ad-unit';
          var sweep = function () { document.querySelectorAll(promos).forEach(function (el) { el.remove(); }); };
          new MutationObserver(sweep).observe(document.documentElement, { childList: true, subtree: true });
        })();
        """#, injectionTime: .atDocumentStart, forMainFrameOnly: true)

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
    /// Takes PC out of the site: Steam and the stores that sell for it (Green Man Gaming, Humble, Fanatical, ...) in a
    /// game's price tables, release dates and platform list; games on Steam alone in lists; and the Steam choice in
    /// the Platform filter. The site gives every PC store the platform "Steam", and lists mark platforms with icons
    /// only, so Steam's icon is told apart by its shape.
    static let pcScript = WKUserScript(source: #"""
        (function () {
          var steamIcon = 'M124.805 12.5c62';
          var gone = {};
          var sweep = function () {
            // Price tables: the rows labelled Steam, with the notes that belong to them (which can arrive later).
            document.querySelectorAll('table tr').forEach(function (row) {
              var link = row.querySelector('[data-out-analytics-id]');
              var id = link && link.getAttribute('data-out-analytics-id');
              var label = row.querySelector('td.version .text-muted');
              var first = row.firstElementChild;
              if ((label && label.textContent.trim() === 'Steam') ||
                  (first && !first.querySelector('*') && first.textContent.trim() === 'Steam')) {
                if (id) gone[id] = true;
                row.remove();
              } else if (id && gone[id]) {
                row.remove();
              }
            });
            // Release dates, "Platforms: ..." and the platform filter.
            document.querySelectorAll('li').forEach(function (li) {
              var strong = li.firstElementChild;
              if (strong && strong.tagName === 'STRONG' && strong.textContent.trim() === 'Steam' && li.parentElement.tagName === 'UL') li.remove();
            });
            document.querySelectorAll('li a[href="?platform=all"]').forEach(function (a) {
              if (/Steam/.test(a.textContent)) a.textContent = a.textContent.replace(/,\s*Steam|Steam,\s*/, '');
            });
            document.querySelectorAll('a.search-facet-item').forEach(function (a) {
              if (/filter(\[|%5B)(platform|store)(\]|%5D)=(steam|[a-z_]+_us)\b/.test(a.getAttribute('href') || '') &&
                  a.textContent.replace(/\s+/g, ' ').trim().replace(/\s*\d+$/, '') === 'Steam') a.remove();
            });
            // A PC-only game's page: its price history and all-time low are Steam's.
            var history = document.getElementById('price_history_data');
            if (history && !history.dataset.dekuChecked && history.nextSibling) {
              history.dataset.dekuChecked = '1';
              try {
                var headers = JSON.parse(history.textContent).headers || [];
                var pc = /^(Steam|Green Man Gaming|GOG|Epic Games|Humble|Fanatical)\b|\((Steam|PC)\b/;
                if (headers.length && headers.every(function (h) { return pc.test(h); })) document.documentElement.classList.add('deku-pc-only');
              } catch (e) { delete history.dataset.dekuChecked; }
            }
            if (document.documentElement.classList.contains('deku-pc-only')) {
              document.querySelectorAll('h3').forEach(function (h) {
                if (/^\s*Price history/i.test(h.textContent) && h.parentElement) h.parentElement.style.display = 'none';
              });
            }
            // Lists: a game whose platform icons are all Steam's.
            document.querySelectorAll('.browse-cards .col').forEach(function (card) {
              var icons = card.querySelectorAll('.platform-family-icon');
              if (!icons.length) return;
              var pcOnly = Array.prototype.every.call(icons, function (icon) {
                var path = icon.querySelector('path');
                return path && (path.getAttribute('d') || '').indexOf(steamIcon) === 0;
              });
              if (pcOnly) card.remove();
            });
          };
          sweep();
          new MutationObserver(sweep).observe(document.documentElement, { childList: true, subtree: true });
        })();
        """#, injectionTime: .atDocumentStart, forMainFrameOnly: true)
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
            // The heading on its own too, wherever the page puts it.
            document.querySelectorAll('h1, h2, h3, h4, h5, h6').forEach(function (h) {
              if (/^\\s*Also available at/i.test(h.textContent)) (h.parentElement.tagName === 'DIV' ? h.parentElement : h).style.display = 'none';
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
            // Type keeps to software: no hardware, gift cards or amiibo, and Game + DLC (the site's bundles) is always
            // offered.
            if (items.some(function (i) { return i.key === 'filter[type]'; })) {
              items = items.filter(function (i) { return !(i.key === 'filter[type]' && /^(hardware|amiibo|gift)/i.test(i.value || '')); });
              if (!items.some(function (i) { return i.key === 'filter[type]' && i.value === 'bundle'; })) {
                var bundle = new URL(location.href);
                bundle.searchParams.set('filter[type]', 'bundle');
                bundle.searchParams.delete('page');
                items.push({ title: 'Game + DLC', href: bundle.href, key: 'filter[type]', value: 'bundle' });
              }
            }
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
