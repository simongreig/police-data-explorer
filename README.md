# Police Data Explorer for iOS

A native SwiftUI app that explores the live [data.police.uk](https://data.police.uk/docs/) API around any place in England, Wales and Northern Ireland. It is the iOS counterpart of the web Data Explorer in `../Data Explorer/`.

- **Maps:** Apple Maps through MapKit for SwiftUI. No API key. It has search completion, reverse geocoding, Look Around and Standard, Hybrid and Imagery styles.
- **Data:** the live data.police.uk API and postcodes.io. No key and no account.
- **UI:** iOS 26 Liquid Glass. That means a floating tab bar that minimises on scroll, a bottom accessory showing the place and month, a detached Search tab, glass buttons and cards, and zoom transitions into the full-screen map.
- **Charts:** Swift Charts with accessibility descriptors.

## Run it in the simulator

Requirements are Xcode 26.1 or later (built and tested with Xcode 27.2) and a Mac with an iOS 26.1+ simulator runtime.

1. Open `DataExplorer.xcodeproj`.
2. Choose any iPhone simulator in the toolbar (for example iPhone 17 Pro or later).
3. Press **Run** (⌘R).

From a terminal:

```bash
xcodebuild -project DataExplorer.xcodeproj -scheme DataExplorer \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build
```

Use a device name that `xcrun simctl list devices available` shows on your machine. The simulator needs internet access.

To run on a real iPhone, select the target, then **Signing & Capabilities**, then choose your team. The bundle id `com.example.dataexplorer` may also need changing to one you own.

## What is in it

| Tab | What it shows |
|---|---|
| Overview | Map hero, live headline figures, shortcuts. Toolbar buttons open Compare, Forces and Data availability. |
| Compare | Two places on the same charts: headline figures, crimes by category, outcome shares, stop and search, and a two-line six-month trend. Open it from Overview, or from a dropped pin or a long-pressed search result. |
| Crime | Counts, six-month trend, categories. Tap a category for outcomes, top streets, a map and records with live outcome history. |
| Stops | Stop and search figures, what was searched for, and a banner when the local force has not published that month. |
| Local | The policing neighbourhood: boundary map, team, events and priorities. |
| Search | Apple Maps place search, postcodes and coordinates, sample places, your location, or touch and hold the map to drop a pin, then tap Search here or Compare. The search field sits at the bottom, over the map. |

The default place is 20 York Rd, London SE1 7ND. The place and month are chosen from the bottom accessory. The place is remembered between launches.

## Good to know

- **Rate limits:** data.police.uk allows 15 requests a second. The client spaces requests, retries on 429 and 5xx, and caches in memory. On a 429 it waits up to 10 seconds, so a screen can pause briefly if you move through many screens quickly.
- **Gaps in the data:** some forces miss stop and search months. The Met is missing 4 of the last 12 as of December 2026, and the app says so rather than showing zero.
- **More than 10,000 records:** the API returns 503, and the app explains this instead of failing silently.
- **Location in the simulator:** use **Features, Location** in the Simulator menu, or the app's Search tab, to move around.
- **Debug launch flags** (Debug builds only), useful for screenshots: `-startTab overview|crime|stops|neighbourhood|search` and `-startRoute forces|availability|compare|force:<id>|category:<slug>`.

## Layout

```
DataExplorer.xcodeproj
DataExplorer/
  DataExplorerApp.swift   AppState.swift
  Data/    Models, PoliceAPI (actor, rate limiter, cache), Geocoder, Format
  Views/   RootView (tabs, routes), Overview, Crime, Stops, Neighbourhood,
           Forces, Search, Compare, MapViews, Components
  Assets.xcassets         App icon and accent colour
```

Data is Open Government Licence v3.0 from data.police.uk. The app is not affiliated with data.police.uk, the Home Office or any police force; data discrepancies should be raised with the local police force. Map data is from Apple Maps.
