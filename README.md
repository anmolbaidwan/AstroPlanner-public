# AstroPlanner

An iOS, WidgetKit, and Apple TV (tvOS) astrophotography & stargazing planning suite built with SwiftUI, MapKit, and Swift Concurrency.

## Targets

- **`AstroPlanner` (iOS / iPadOS):** Full observing & imaging planner featuring nightly scoring, multi-model cloud cover consensus, live NOAA SWPC aurora telemetry, 60fps sky & AR horizon map, offline HYG/OpenNGC target browser with FOV/rig integration recommendations, NASA GIBS Black Marble light-pollution map, and an offline imaging session logger with CSV export.
- **`AstroPlannerWidgetExtension` (WidgetKit):** Home Screen and Lock Screen widgets displaying tonight's observing score, darkness window, Moon illumination, cloud cover, and live Kp index via an App Group shared snapshot.
- **`AstroPlannerTV` (tvOS):** 4-tab 10-foot Apple TV edition (*Tonight*, *Aurora*, *7-Day*, *Sites*) with Obsidian-Slate glass styling, Red Night Mode, live NOAA Polar Oval & L1 solar wind telemetry, and native MapKit site search.

## Key Features

- **Unified Astronomical Night Scoring (0–100):** Scores each astronomical night (dusk to dawn, with high-latitude nautical fallback) using multi-model Open-Meteo cloud cover consensus (`ecmwf_ifs`, `icon_seamless`, `gem_seamless`, `gem_regional`), 7Timer! seeing & transparency, wind, dew-point spread, and Moon illumination.
- **Live Aurora & Space Weather:** Tracks NOAA SWPC 1-minute & 3-hour Planetary Kp, active G1–G5 storm scales, L1 solar wind (`Bz`, speed, density), 48-hour/3-day Kp forecasts, OVATION Prime local aurora visibility, and northern/southern hemisphere Polar Oval imagery.
- **Offline Star & Deep-Sky Catalogs:** Bundles preprocessed HYG v4.4 stars (`mag <= 7.0`) and OpenNGC deep-sky objects (~12,500+ Messier, Caldwell, NGC, and IC targets plus planets) with zero runtime catalog API dependencies.
- **Light-Pollution Map & Red Night Mode:** Pairs overzoomed NASA GIBS VIIRS Black Marble nighttime lights tiles with an offline `BortleEstimator` model and system-wide Red Night Mode for dark adaptation.
- **Rig Profiles & Session Logger:** Computes FOV framing, filter recommendations, and integration goals, and persists imaging sessions and photos locally with CSV export.

## Building Locally

1. Open `AstroPlanner.xcodeproj` in Xcode.
2. In **Signing & Capabilities** for each target (`AstroPlanner`, `AstroPlannerWidgetExtension`, `AstroPlannerTV`, and test targets):
   - Select your own **Development Team** (`DEVELOPMENT_TEAM`).
   - Update the **Bundle Identifier** (`PRODUCT_BUNDLE_IDENTIFIER`) from `anmol.AstroPlanner*` to a unique reverse-DNS prefix you own.
   - Update the **App Group ID** (`group.anmol.AstroPlanner`) in `AstroPlanner/AstroPlanner.entitlements`, `AstroPlannerWidgetExtension.entitlements`, `AstroPlanner/Models/WidgetSnapshot.swift`, and `AstroPlannerWidget/AstroPlannerWidget.swift` to match your team's App Group identifier.
3. Select the `AstroPlanner` (iOS Simulator/device) or `AstroPlannerTV` (Apple TV Simulator/device) scheme and press **Run (`⌘R`)** or **Test (`⌘U`)**.

> **Offline Catalog Builder:** To regenerate `BrightStarsCatalog.json` and `TargetsCatalog.json` from upstream HYG v4.4 and OpenNGC sources, run:
> ```bash
> python3 Scripts/build_catalogs.py
> ```

## Licensing & Attributions

- **Source Code:** Licensed under the MIT License — see [`LICENSE`](LICENSE).
- **Bundled Catalogs, Imagery & External APIs:** Bundled HYG v4.4 and OpenNGC catalogs are licensed under **CC BY-SA 4.0**; Open-Meteo's default free endpoint is **CC BY 4.0 / non-commercial only**. See [`NOTICE.md`](NOTICE.md) for full licensing, modification notes, and third-party attributions.
