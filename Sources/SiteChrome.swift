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
        // The site's pop-ups (editing a wishlist entry, ...) fit between the app's top bar and its bottom bars.
        + ".modal{top:var(--deku-top,0px) !important;bottom:var(--deku-bottom,0px) !important;height:auto !important}"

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
          // Remembered for this list's pages that come without them (see dekuMerge).
          if (sorts.length) {
            try {
              sessionStorage.setItem('deku-sorts:' + location.pathname, JSON.stringify(sorts.map(function (o) {
                return { title: o.title, value: new URL(o.href).searchParams.get('sort'), active: o.active };
              }).filter(function (o) { return o.value; })));
            } catch (e) {}
          }
          var sortButton = document.getElementById('sort-dropdown');
          var sortTitle = rename(clean(sortButton && sortButton.textContent).replace(/^Sort by:\s*/i, ''));

          var views = [], seenView = {};
          all(header, 'ul.pagination a[title$=" view"]').forEach(function (a) {
            var title = a.getAttribute('title');
            if (seenView[title]) return;
            seenView[title] = true;
            views.push({ title: title, href: a.href, active: !!(a.parentElement && a.parentElement.classList.contains('active')) });
          });

          // Every list page with controls takes the app's format, whether or not the site draws its own Format filter
          // there (Recommended for you, ...). Search is the exception (the app keeps it to every format).
          var takesFormat = !/^\/search/.test(location.pathname);
          // A store's own sales (eShop Sales, PlayStation Store and Xbox deals, from the home page or the Browse menu): the
          // store is set, so the app leaves out the Store filter (unless several stores are chosen). So does any page whose
          // Store filter offers just one store.
          var here = new URLSearchParams(location.search);
          var storeCard = all(document, '.search-left .search-facet.card').filter(function (card) {
            var head = card.querySelector('.card-header');
            return head && clean(head.textContent) === 'Store';
          })[0];
          var storeSale = /^\/(eshop-sales|ps-deals|xbox-deals)(\/|$)/.test(location.pathname) ||
            (/^(eshop|playstation_us|microsoft_us)$/.test(here.get('filter[store]') || '') && here.get('filter[discount]') === 'discounted') ||
            (!!storeCard && storeCard.querySelectorAll('a.search-facet-item').length <= 1);
          var chips = all(document, '.search-left a.search-left-item').map(function (a) {
            var strong = a.querySelector('strong');
            var label = clean(strong && strong.textContent);
            var value = clean(clean(a.textContent).slice(label.length).replace(/^\s*:/, ''));
            return { label: rename(label), value: value, href: a.href };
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
            // The app keeps to the account's consoles, so the site's "Other platforms" switch has no place.
            items = items.filter(function (i) { return i.key !== 'include[all_platforms]'; });
            var form = card.querySelector('form'), fields = [], index = -1;
            if (form) {
              index = forms.push(form) - 1;
              all(form, 'input').forEach(function (input) {
                if (input.type === 'hidden' || !input.name) return;
                fields.push({ name: input.name, placeholder: input.placeholder || '' });
              });
            }
            return { title: rename(clean(head && head.textContent)), items: items, fields: fields, form: index };
          }).filter(function (f) { return f.title && f.title !== 'Format' && (f.items.length || f.fields.length); });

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

          // Several platforms or stores at once (the site's filter takes one): the app passes the other combinations (each
          // a set of filter values), and the same page of each of their lists is brought in and merged with this one. Sorts
          // the cards show (name, price, discount) are merged in order; the others take each list's games in turn, best
          // first. A game in more than one of the lists shows once.
          window.dekuMerge = function (variants) {
            var holder = function (root) { return root.querySelector('.browse-cards .row') || root.querySelector('.browse-cards'); };
            var list = holder(document);
            var tag = JSON.stringify(variants);
            // The stores chosen besides this page's own, for the games opened from it (see storeFocusScript).
            window.dekuMergeStores = variants.map(function (v) { return v['filter[store]']; }).filter(function (v, i, a) {
              return v && a.indexOf(v) === i;
            });
            // A page past the end of this platform's list has no list at all (just "No items matched"): the other
            // platforms' lists fill it.
            var mark = list || document.documentElement;
            if (mark.dataset.dekuMerged === tag) return;
            mark.dataset.dekuMerged = tag;
            var cardsOf = function (root) { var l = holder(root); return l ? Array.prototype.slice.call(l.children) : []; };
            var active = sorts.filter(function (s) { return s.active; })[0];
            var sort = new URL(location.href).searchParams.get('sort') || (active ? new URL(active.href).searchParams.get('sort') : '');
            var money = function (el) {
              if (!el) return null;
              if (/^\s*free\s*$/i.test(el.textContent)) return 0;
              var m = /\$([\d,]+(?:\.\d+)?)/.exec(el.textContent);
              return m ? parseFloat(m[1].replace(/,/g, '')) : null;
            };
            var key = {
              name: function (c) { var h = c.querySelector('h6'); return h ? clean(h.textContent).toLowerCase() : null; },
              price: function (c) { return money(c.querySelector('strong')); },
              discount: function (c) { var b = c.querySelector('.badge-danger'); var m = b && /(\d+)\s*%/.exec(b.textContent); return m ? +m[1] : null; },
              discount_amount: function (c) {
                var was = money(c.querySelector('s')), now = money(c.querySelector('strong'));
                return was !== null && now !== null ? was - now : null;
              }
            }[sort];
            var mine = cardsOf(document);
            // The last page number in a page's page links (0 when it has none).
            var pagesIn = function (root) {
              var pages = 0;
              root.querySelectorAll('.pagination_controls .page-link').forEach(function (a) {
                var n = parseInt(clean(a.textContent), 10);
                if (n > pages) pages = n;
              });
              return pages;
            };
            // A list asked for in the background gets only a "next" link, with no count of pages (and the site can't be
            // framed), so the last page is found by trying page numbers: doubling until a page is empty, then halving
            // the gap. Once per list, remembered for its other pages.
            var countPages = function (href) {
              var base = new URL(href);
              base.searchParams.delete('page');
              var remembered = 'deku-pages:' + base.href;
              try { var known = parseInt(sessionStorage.getItem(remembered), 10); if (known) return Promise.resolve(known); } catch (e) {}
              var has = function (n) {
                var u = new URL(base.href);
                u.searchParams.set('page', String(n));
                return fetch(u.href, { credentials: 'include' }).then(function (r) { return r.text(); }).then(function (html) {
                  return cardsOf(new DOMParser().parseFromString(html, 'text/html')).length > 0;
                });
              };
              var grow = function (lo, n) { return has(n).then(function (ok) { return ok ? grow(n, n * 2) : narrow(lo, n); }); };
              var narrow = function (lo, hi) {
                if (hi - lo <= 1) return Promise.resolve(lo);
                var mid = Math.floor((lo + hi) / 2);
                return has(mid).then(function (ok) { return ok ? narrow(mid, hi) : narrow(lo, mid); });
              };
              return grow(1, 2).then(function (n) {
                try { sessionStorage.setItem(remembered, String(n)); } catch (e) {}
                return n;
              }).catch(function () { return 0; });
            };
            Promise.all(variants.map(function (variant) {
              var u = new URL(location.href);
              Object.keys(variant).forEach(function (k) { u.searchParams.set(k, variant[k]); });
              return fetch(u.href, { credentials: 'include' }).then(function (r) { return r.text(); }).then(function (html) {
                var doc = new DOMParser().parseFromString(html, 'text/html');
                var next = !!doc.querySelector('.pagination_controls a.page-link[href*="page="]');
                return { cards: cardsOf(doc), pages: pagesIn(doc), next: next, url: u.href, doc: doc };
              }).catch(function () { return { cards: [], pages: 0, next: false }; });
            })).then(function (results) {
              var lists = [mine].concat(results.map(function (r) { return r.cards; }));
              var merged = [];
              if (key) {
                // Which way the sort runs, from the lists themselves.
                var up = null;
                lists.forEach(function (l) {
                  if (up !== null || l.length < 2) return;
                  var a = key(l[0]), b = key(l[l.length - 1]);
                  if (a !== null && b !== null && a !== b) up = a < b;
                });
                if (up === null) up = sort === 'name' || sort === 'price';
                var entries = [];
                lists.forEach(function (l, li) { l.forEach(function (c, i) { entries.push({ c: c, k: key(c), li: li, i: i }); }); });
                entries.sort(function (x, y) {
                  if (x.k === null || y.k === null) return x.k === y.k ? x.i - y.i || x.li - y.li : x.k === null ? 1 : -1;
                  if (x.k !== y.k) return (x.k < y.k) === up ? -1 : 1;
                  return x.i - y.i || x.li - y.li;
                });
                merged = entries.map(function (e) { return e.c; });
              } else {
                var longest = Math.max.apply(null, lists.map(function (l) { return l.length; }));
                for (var i = 0; i < longest; i++) lists.forEach(function (l) { if (l[i]) merged.push(l[i]); });
              }
              var shown = {};
              merged = merged.filter(function (c) {
                var a = c.querySelector("a[href*='/items/']");
                var id = a ? new URL(a.getAttribute('href'), location.href).pathname : null;
                if (!id) return true;
                if (shown[id]) return false;
                return (shown[id] = true);
              });
              if (!list) {
                var source = results.filter(function (r) { return r.cards.length; })[0];
                if (!source) return;
                // The other list's frame, emptied, where the site's "No items matched" message is.
                var frame = document.importNode(source.doc.querySelector('.browse-cards'), true);
                list = holder(frame);
                while (list.firstChild) list.removeChild(list.firstChild);
                var empty = all(document, 'body *').filter(function (el) {
                  return !el.children.length && /^\s*No items matched/i.test(el.textContent);
                })[0];
                var anchor = empty || document.getElementById('deku-controls');
                if (!anchor) return;
                anchor.insertAdjacentElement('afterend', frame);
                if (empty) empty.style.display = 'none';
                list.dataset.dekuMerged = tag;
                // The site leaves out its sort menu too (and so does every list asked for in the background): the one
                // remembered from this list's other pages, set on this page's address.
                if (!sorts.length) {
                  try {
                    var saved = JSON.parse(sessionStorage.getItem('deku-sorts:' + location.pathname) || '[]');
                    var chosen = new URL(location.href).searchParams.get('sort');
                    sorts = saved.map(function (o) {
                      var u = new URL(location.href);
                      u.searchParams.set('sort', o.value);
                      u.searchParams.delete('page');
                      return { title: o.title, href: u.href, active: chosen ? o.value === chosen : !!o.active };
                    });
                    var on = sorts.filter(function (o) { return o.active; })[0];
                    if (on) sortTitle = on.title;
                  } catch (e) {}
                }
              }
              while (list.firstChild) list.removeChild(list.firstChild);
              merged.forEach(function (c) { list.appendChild(document.importNode(c, true)); });
              results.forEach(function (r) { if (r.pages > last) last = r.pages; });
              if (!current) current = parseInt(new URL(location.href).searchParams.get('page'), 10) || 1;
              if (last < current) last = current;
              // Until the counts are in, a list with more to come allows at least the next page.
              results.forEach(function (r) { if (r.next && last <= current) last = current + 1; });
              window.dekuSendControls();
              Promise.all(results.filter(function (r) { return !r.pages && r.next; }).map(function (r) { return countPages(r.url); }))
                .then(function (counts) {
                  var before = last;
                  counts.forEach(function (n) { if (n > last) last = n; });
                  if (last !== before) window.dekuSendControls();
                });
            });
          };

          // Sent again whenever the app asks: a page restored by going back doesn't run this script a second time.
          window.dekuSendControls = function () {
            handlers.listControls.postMessage(JSON.stringify({ sortTitle: sortTitle, sorts: sorts, chips: chips, facets: facets, takesFormat: takesFormat, storeSale: storeSale,
              page: current, pages: last, layout: other ? { title: other.title, href: other.href } : null }));
          };
          window.dekuSendControls();
          // Going back to this page restores it as it was without running this script again: send the controls then too.
          window.addEventListener('pageshow', function (e) { if (e.persisted) window.dekuSendControls(); });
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
    /// The page offers the site's Format filter (so it takes the app's format).
    var takesFormat: Bool?
    /// A store's own sales (see `WebPage.hiddenFacets`).
    var storeSale: Bool?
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


extension SiteChrome {
    /// A box photo narrower than its grid frame (Switch 2 cases) gets a blurred copy of itself behind it, filling the
    /// frame, like the site's Switch photos already have.
    static let backdropScript = WKUserScript(source: #"""
        (function () {
          var style = document.createElement('style');
          style.textContent = '.deku-backdrop-frame{position:relative !important;overflow:hidden !important;isolation:isolate}'
            + '.deku-backdrop{position:absolute;inset:0;z-index:-1;background-size:cover;background-position:center;'
            + 'filter:blur(12px) saturate(1.1);transform:scale(1.25);pointer-events:none}';
          (document.head || document.documentElement).appendChild(style);
          var check = function (img) {
            var wrapper = img.closest('.img-wrapper');
            if (!wrapper || !img.naturalWidth || !img.naturalHeight) return;
            var source = img.currentSrc || img.src;
            var old = wrapper.querySelector(':scope > .deku-backdrop');
            if (img.naturalWidth / img.naturalHeight >= 0.68 || !source) {
              if (old) old.remove();
              wrapper.classList.remove('deku-backdrop-frame');
              return;
            }
            if (old && old.getAttribute('data-src') === source) return;
            var backdrop = old || document.createElement('div');
            backdrop.className = 'deku-backdrop';
            backdrop.setAttribute('data-src', source);
            backdrop.style.backgroundImage = 'url(' + JSON.stringify(source) + ')';
            if (!old) wrapper.insertBefore(backdrop, wrapper.firstChild);
            wrapper.classList.add('deku-backdrop-frame');
          };
          // Cards are copied when platform lists merge, which drops per-image listeners, so loads are caught for the
          // whole page and every card is looked at again when the list changes.
          document.addEventListener('load', function (e) {
            if (e.target.tagName === 'IMG' && e.target.closest('.browse-cards.view-grid')) check(e.target);
          }, true);
          var scan = function () {
            document.querySelectorAll('.browse-cards.view-grid .img-wrapper img').forEach(function (img) {
              if (img.complete) check(img);
            });
          };
          var pending = false;
          var start = function () {
            scan();
            new MutationObserver(function (records) {
              // Only the app's own backdrop changes: nothing to look at.
              if (pending || records.every(function (r) {
                return [].every.call(r.addedNodes, function (n) { return n.className === 'deku-backdrop'; })
                  && [].every.call(r.removedNodes, function (n) { return n.className === 'deku-backdrop'; });
              })) return;
              pending = true;
              requestAnimationFrame(function () { pending = false; scan(); });
            }).observe(document.body, { childList: true, subtree: true });
          };
          if (document.body) start(); else document.addEventListener('DOMContentLoaded', start);
        })();
        """#, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
}

extension SiteChrome {
    /// A game opened from a list narrowed to stores shows only those stores' rows in its price table (all of them if
    /// none of the stores has the game). The stores go with the game's address in the tab's session, so going back
    /// to the game or reloading it keeps them.
    static let storeFocusScript = WKUserScript(source: #"""
        (function () {
          var key = function (path) { return 'deku-stores:' + path; };
          // The site's store names (as its price table shows them), by filter value, from any Store filter seen.
          // Names compare by their letters and digits only (the site's chips carry an icon after the name).
          var norm = function (s) { return (s || '').toLowerCase().replace(/[^a-z0-9]/g, ''); };
          var names = { amazon: 'amazoncom', bestbuy: 'bestbuy', gamestop: 'gamestop', target: 'target', walmart: 'walmart',
                         eshop: 'nintendoeshop', playstation_us: 'playstationstore', microsoft_us: 'microsoftstore',
                         ps_direct: 'playstationdirect', my_nintendo_store_us: 'nintendostore', limitedrun: 'limitedrungames' };
          try {
            var saved = JSON.parse(sessionStorage.getItem('deku-store-names') || '{}');
            Object.keys(saved).forEach(function (k) { if (norm(saved[k])) names[k] = norm(saved[k]); });
          } catch (e) {}
          var text = function (el) { return el.textContent.replace(/\s+/g, ' ').trim(); };
          var learn = function () {
            var changed = false;
            var note = function (value, name) {
              name = norm(name);
              if (value && name && names[value] !== name) { names[value] = name; changed = true; }
            };
            // The Store filter's choices (shown while no store is chosen).
            document.querySelectorAll('.search-left .search-facet.card').forEach(function (card) {
              var head = card.querySelector('.card-header');
              if (!head || text(head) !== 'Store') return;
              card.querySelectorAll('a.search-facet-item').forEach(function (a) {
                note(new URL(a.href, location.href).searchParams.get('filter[store]'), text(a).replace(/\s*\d[\d,]*$/, ''));
              });
            });
            // The chosen store, from its "Store: ..." chip.
            document.querySelectorAll('.search-left a.search-left-item').forEach(function (a) {
              var m = /^Store:\s*([^-]+)/.exec(text(a));
              if (m) note(new URLSearchParams(location.search).get('filter[store]'), m[1].trim());
            });
            if (changed) try { sessionStorage.setItem('deku-store-names', JSON.stringify(names)); } catch (e) {}
          };
          if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', learn); else learn();
          document.addEventListener('click', function (e) {
            var a = e.target.closest && e.target.closest("a[href*='/items/']");
            if (!a) return;
            var path = new URL(a.getAttribute('href'), location.href).pathname;
            if (!/^\/items\/[^\/]+\/?$/.test(path)) return;
            learn();
            var here = new URLSearchParams(location.search).get('filter[store]');
            var stores = (here ? [here] : []).concat(window.dekuMergeStores || []);
            var chosen = stores.map(function (v) { return names[v]; }).filter(Boolean);
            try {
              if (chosen.length) sessionStorage.setItem(key(path), JSON.stringify(chosen));
              else sessionStorage.removeItem(key(path));
            } catch (err) {}
          }, true);
          if (!/^\/items\/[^\/]+\/?$/.test(location.pathname)) return;
          var chosen;
          try { chosen = JSON.parse(sessionStorage.getItem(key(location.pathname)) || 'null'); } catch (e) {}
          if (!chosen || !chosen.length) return;
          chosen = chosen.map(norm);
          var at = function (row) {
            return Array.prototype.some.call(row.querySelectorAll('img'), function (img) { return chosen.indexOf(norm(img.alt)) >= 0; });
          };
          var apply = function () {
            var table = document.querySelector('table.item-price-table');
            if (!table) return;
            var rows = Array.prototype.slice.call(table.rows);
            if (!rows.some(function (r) { return r.cells.length >= 3 && at(r); })) return;
            // A store's row and the notes under it (one-cell rows) go together.
            var keep = true;
            rows.forEach(function (r) {
              if (r.cells.length >= 3) keep = at(r);
              var display = keep ? '' : 'none';
              if (r.style.display !== display) r.style.display = display;
            });
          };
          var start = function () {
            apply();
            new MutationObserver(apply).observe(document.body, { childList: true, subtree: true });
          };
          if (document.body) start(); else document.addEventListener('DOMContentLoaded', start);
        })();
        """#, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
}
