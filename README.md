# Deku Deals (iOS)

dekudeals.com in web views, one per tab, wrapped in a native SwiftUI app: a top bar with the account button, a floating
tab bar and page selector, native Sort / Filters sheets, the Browse menu, search with history, and the account sheet
(profile picture, GameFly settings). Page scripts strip the site's own chrome and send its list controls to the app.

The Android version (`DekuDeals-Android`) ports the same app and copies these page scripts; keep the two in step.

## Build

Xcode, iOS 18 or later.

```
xcodebuild -project DekuDealsWeb.xcodeproj -scheme DekuDealsWeb -destination "id=<device id>" \
  -derivedDataPath build-device -allowProvisioningUpdates build
xcrun devicectl device install app --device <device id> build-device/Build/Products/Debug-iphoneos/DekuDealsWeb.app
```

Tests (format URL rules and filter order): `xcodebuild test -scheme DekuDealsWeb -destination "platform=iOS Simulator,name=<simulator>"`.

## Layout

- `WebPage.swift`: one web view and its state: navigation, the bars' scroll behavior, the cross-fade between pages,
  filter rows, and several platforms or stores chosen at once.
- `SiteChrome.swift`: the page scripts (hidden site chrome, list controls, merging several platforms' or stores' lists,
  case backdrops, store-only price tables on game pages).
- `ContentView.swift`, `ListControlsView.swift`: the SwiftUI bars, sheets, Browse menu and account sheet.
- `FormatURL.swift`: URL rules for the Digital / Physical format, and the filter sheet's order.
- `GameFly.swift`, `GameFlyLink.swift`: GameFly rental and purchase prices on game pages.
- `AdBlock.swift`, `SearchHistory.swift`, `HeroImages.swift`, `Theme.swift`.

## Filters

- Order: Type, Platform, Format, Critic score, Store, Price, Genre, then the rest as the site has them.
- The site's filters take one value. For several platforms or stores, the app loads each combination's list and merges
  the cards (in sort order where the cards show the sort key; one copy of each game).
- No Store filter on a store's own deals (eShop, PlayStation, Xbox).
- A game opened from a list filtered to stores shows only those stores' prices.
