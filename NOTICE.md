# Third-Party Data, APIs, and Asset Notices

AstroPlanner's original source code is licensed under the MIT License (see [`LICENSE`](LICENSE)). Bundled astronomical catalogs, imagery, and live external telemetry APIs are subject to their respective licenses and terms listed below.

---

## Bundled Astronomical Catalogs (CC BY-SA 4.0)

The following bundled JSON catalogs are adapted derivatives of Creative Commons Attribution-ShareAlike 4.0 International ([CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/)) datasets and are redistributed under **CC BY-SA 4.0**. Both files are generated reproducibly by [`Scripts/build_catalogs.py`](Scripts/build_catalogs.py).

### 1. `AstroPlanner/Resources/BrightStarsCatalog.json`
- **Upstream Source:** HYG Database v4.4 — Astronexus ([https://codeberg.org/astronexus/hyg](https://codeberg.org/astronexus/hyg))
- **License:** [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/)
- **Modifications Made (`Scripts/build_catalogs.py`):**
  - Excludes Sol (`id == 0`) and filters the catalog to stars with visual magnitude `mag <= 7.0`.
  - Sorts records brightest-first and retains compact fields: `id` (`i`), proper name (`n`), Hipparcos ID (`h`), Harvard Revised ID (`r`), right ascension in hours rounded to 5 decimals (`a`), declination in degrees rounded to 4 decimals (`d`), visual magnitude rounded to 2 decimals (`m`), B–V color index rounded to 2 decimals (`c`), and 3-letter IAU constellation code (`k`).
  - Matches legacy constellation anchor star IDs within 0.35° angular separation and bundles the stars alongside constellation stick-figure segments (`constellationLines`) and labels (`constellationLabels`).

### 2. `AstroPlanner/Resources/TargetsCatalog.json`
- **Upstream Source:** OpenNGC (`NGC.csv` and `addendum.csv`) — Mattia Verga ([https://github.com/mattiaverga/OpenNGC](https://github.com/mattiaverga/OpenNGC))
- **License:** [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/)
- **Modifications Made (`Scripts/build_catalogs.py`):**
  - Excludes `NonEx`, `Dup`, `*`, `**`, and `Nova` rows unless they correspond to a Messier or Caldwell object.
  - Converts sexagesimal `RA` (`HH:MM:SS`) to decimal hours (4 decimals) and `Dec` (`±DD:MM:SS`) to decimal degrees (3 decimals).
  - Selects `V-Mag` with `B-Mag` fallback (and default magnitude/angular-axis fallbacks when omitted), expands 3-letter IAU constellation abbreviations to full names, and adds Messier (`M1`–`M110`) and Caldwell (`C1`–`C109`) cross-references.
  - Appends curated special objects (Solar System planets, Sgr A\*, M24, M40, M45, M73) and observing notes, sorts planets/Messier/Caldwell and brighter objects first, and writes compact JSON records (`id`, `cat`, `alt`, `name`, `con`, `t`, `ra`, `dec`, `mag`, `maj`, `min`, `pa`, `pk`, `notes`).

---

## Bundled Imagery

### JWST "Cosmic Cliffs" in the Carina Nebula (NGC 3324)
- **Files:**
  - `AstroPlannerTV/Assets.xcassets/App Icon & Top Shelf Image.brandassets/Top Shelf Image.imageset/1.jpeg`
  - `AstroPlannerTV/Assets.xcassets/App Icon & Top Shelf Image.brandassets/Top Shelf Image Wide.imageset/2.jpeg`
- **Credit:** **NASA, ESA, CSA, and STScI**
- **Terms:** Public domain / STScI open reuse policy. Use of this imagery does not imply endorsement by NASA, ESA, CSA, or STScI.

---

## Live External APIs & Map Tile Services

### 1. Open-Meteo Weather Forecast API
- **Endpoint:** `https://api.open-meteo.com/v1/forecast` (including multi-model cloud cover consensus across `ecmwf_ifs`, `icon_seamless`, `gem_seamless`, and `gem_regional`)
- **Data License:** [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) — Weather data by [Open-Meteo.com](https://open-meteo.com/)
- **Usage Terms:** The default free API endpoint configured in `WeatherService.swift` is for **non-commercial use only** (subject to Open-Meteo's free-tier rate limits of fewer than 10,000 calls/day, 5,000/hour, and 600/minute). Commercial use requires a paid [Open-Meteo API subscription](https://open-meteo.com/en/pricing).

### 2. 7Timer! ASTRO
- **Endpoint:** `https://www.7timer.info/bin/api.pl` (`product=astro`)
- **Terms:** Free volunteer-operated astronomical seeing and transparency forecast service with no SLA. AstroPlanner falls back gracefully to calm-air stability estimates when 7Timer! is unavailable.

### 3. NOAA Space Weather Prediction Center (SWPC)
- **Endpoints:** `https://services.swpc.noaa.gov/` (planetary K-index observed/live/3-day forecast, NOAA G-scale status, SWPC geomagnetic bulletins, Earth-propagated L1 & DSCOVR/ACE RTSW solar wind/IMF Bz, OVATION Prime auroral oval JSON grid, and northern/southern hemisphere polar oval forecast images).
- **Terms:** U.S. government public domain telemetry.

### 4. NASA Earthdata GIBS — VIIRS Black Marble
- **Endpoint:** `https://gibs.earthdata.nasa.gov/wmts/epsg3857/best/VIIRS_Black_Marble/default/default/GoogleMapsCompatible_Level8/{z}/{y}/{x}.png`
- **Terms:** NASA public domain imagery ([NASA Earthdata GIBS](https://earthdata.nasa.gov/eosdis/science-system-description/eosdis-components/gibs)).
