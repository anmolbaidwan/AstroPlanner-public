#!/usr/bin/env python3
"""
AstroPlanner Offline Astronomical Catalog Builder
=================================================

Downloads and preprocesses real astronomical databases into compact,
app-bundled resources so AstroPlanner launches instantaneously with ZERO
live catalog API calls:

1. Stars — HYG Database v4.4 (Astronexus, CC BY-SA-4.0)
   Source: https://codeberg.org/astronexus/hyg
   Keeps id, proper name, hip, hr, ra (hours), dec (deg), mag, ci (B-V), con
   for all stars down to mag <= 7.0, plus constellation stick figures & labels.

2. Deep-Sky Objects — OpenNGC (Mattia Verga, CC BY-SA-4.0)
   Source: https://github.com/mattiaverga/OpenNGC
   Processes NGC.csv + addendum.csv (~13,500+ NGC/IC objects including all
   110 Messier and 109 Caldwell objects) + Solar System planets.
   Keeps catalog ID, cross-refs, common name, OpenNGC type, RA/Dec, V-mag
   (with B-mag fallback), major/minor angular axes (arcmin), and position angle.

Usage:
    python3 Scripts/build_catalogs.py
"""

import csv
import gzip
import io
import json
import math
import os
import re
import ssl
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RESOURCES = ROOT / "AstroPlanner" / "Resources"

HYG_URL = "https://codeberg.org/astronexus/hyg/media/branch/main/data/hyg/CURRENT/hyg_v44.csv.gz"
OPENNGC_URL = "https://raw.githubusercontent.com/mattiaverga/OpenNGC/master/database_files/NGC.csv"
OPENNGC_ADDENDUM_URL = "https://raw.githubusercontent.com/mattiaverga/OpenNGC/master/database_files/addendum.csv"

STAR_MAG_LIMIT = 7.0

# Complete 109 Caldwell catalog -> primary OpenNGC identifier mapping
CALDWELL_MAP = {
    "NGC0188": "C1", "NGC0040": "C2", "NGC4236": "C3", "NGC7023": "C4", "IC0342": "C5",
    "NGC6543": "C6", "NGC2403": "C7", "NGC0559": "C8", "C009": "C9", "NGC0663": "C10",
    "NGC7635": "C11", "NGC6946": "C12", "NGC0457": "C13", "NGC0869": "C14", "NGC6826": "C15",
    "NGC7243": "C16", "NGC0147": "C17", "NGC0185": "C18", "IC5146": "C19", "NGC7000": "C20",
    "NGC4449": "C21", "NGC7662": "C22", "NGC0891": "C23", "NGC1275": "C24", "NGC2419": "C25",
    "NGC4244": "C26", "NGC6888": "C27", "NGC0752": "C28", "NGC5005": "C29", "NGC7331": "C30",
    "IC0405": "C31", "NGC4631": "C32", "NGC6992": "C33", "NGC6960": "C34", "NGC4889": "C35",
    "NGC4559": "C36", "NGC6885": "C37", "NGC4565": "C38", "NGC2392": "C39", "NGC3626": "C40",
    "C041": "C41", "NGC7006": "C42", "NGC7814": "C43", "NGC7479": "C44", "NGC5248": "C45",
    "NGC2261": "C46", "NGC6934": "C47", "NGC2775": "C48", "NGC2237": "C49", "NGC2244": "C50",
    "IC1613": "C51", "NGC4697": "C52", "NGC3115": "C53", "NGC2506": "C54", "NGC7009": "C55",
    "NGC0246": "C56", "NGC6822": "C57", "NGC2360": "C58", "NGC3242": "C59", "NGC4038": "C60",
    "NGC4039": "C61", "NGC0247": "C62", "NGC7293": "C63", "NGC2362": "C64", "NGC0253": "C65",
    "NGC5694": "C66", "NGC1097": "C67", "NGC6729": "C68", "NGC6302": "C69", "NGC0300": "C70",
    "NGC2477": "C71", "NGC0055": "C72", "NGC1851": "C73", "NGC3132": "C74", "NGC6124": "C75",
    "NGC6231": "C76", "NGC5128": "C77", "NGC6541": "C78", "NGC3201": "C79", "NGC5139": "C80",
    "NGC6352": "C81", "NGC6193": "C82", "NGC4945": "C83", "NGC5286": "C84", "IC2391": "C85",
    "NGC6397": "C86", "NGC1261": "C87", "NGC5823": "C88", "NGC6087": "C89", "NGC2867": "C90",
    "NGC3532": "C91", "NGC3372": "C92", "NGC6752": "C93", "NGC4755": "C94", "NGC6025": "C95",
    "NGC2516": "C96", "NGC3766": "C97", "NGC4609": "C98", "C099": "C99", "IC2944": "C100",
    "NGC6744": "C101", "IC2602": "C102", "NGC2070": "C103", "NGC0362": "C104", "NGC4833": "C105",
    "NGC0104": "C106", "NGC6101": "C107", "NGC4372": "C108", "NGC3195": "C109",
}

# IAU 3-letter constellation -> Full name
CONSTELLATION_NAMES = {
    "And": "Andromeda", "Ant": "Antlia", "Aps": "Apus", "Aqr": "Aquarius", "Aql": "Aquila",
    "Ara": "Ara", "Ari": "Aries", "Aur": "Auriga", "Boo": "Bootes", "Cae": "Caelum",
    "Cam": "Camelopardalis", "Cnc": "Cancer", "CVn": "Canes Venatici", "CMa": "Canis Major",
    "CMi": "Canis Minor", "Cap": "Capricornus", "Car": "Carina", "Cas": "Cassiopeia",
    "Cen": "Centaurus", "Cep": "Cepheus", "Cet": "Cetus", "Cha": "Chamaeleon", "Cir": "Circinus",
    "Col": "Columba", "Com": "Coma Berenices", "CrA": "Corona Australis", "CrB": "Corona Borealis",
    "Crv": "Corvus", "Crt": "Crater", "Cru": "Crux", "Cyg": "Cygnus", "Del": "Delphinus",
    "Dor": "Dorado", "Dra": "Draco", "Equ": "Equuleus", "Eri": "Eridanus", "For": "Fornax",
    "Gem": "Gemini", "Gru": "Grus", "Her": "Hercules", "Hor": "Horologium", "Hya": "Hydra",
    "Hyi": "Hydrus", "Ind": "Indus", "Lac": "Lacerta", "Leo": "Leo", "LMi": "Leo Minor",
    "Lep": "Lepus", "Lib": "Libra", "Lup": "Lupus", "Lyn": "Lynx", "Lyr": "Lyra",
    "Men": "Mensa", "Mic": "Microscopium", "Mon": "Monoceros", "Mus": "Musca", "Nor": "Norma",
    "Oct": "Octans", "Oph": "Ophiuchus", "Ori": "Orion", "Pav": "Pavo", "Peg": "Pegasus",
    "Per": "Perseus", "Phe": "Phoenix", "Pic": "Pictor", "Psc": "Pisces", "PsA": "Piscis Austrinus",
    "Pup": "Puppis", "Pyx": "Pyxis", "Ret": "Reticulum", "Sge": "Sagitta", "Sgr": "Sagittarius",
    "Sco": "Scorpius", "Scl": "Sculptor", "Sct": "Scutum", "Ser": "Serpens", "Sex": "Sextans",
    "Tau": "Taurus", "Tel": "Telescopium", "Tri": "Triangulum", "TrA": "Triangulum Australe",
    "Tuc": "Tucana", "UMa": "Ursa Major", "UMi": "Ursa Minor", "Vel": "Vela", "Vir": "Virgo",
    "Vol": "Volans", "Vul": "Vulpecula",
}


def fetch_bytes(url: str) -> bytes:
    print(f"Downloading {url} ...")
    req = urllib.request.Request(url, headers={"User-Agent": "AstroPlanner-CatalogBuilder/1.0"})
    ctx = ssl.create_default_context()
    with urllib.request.urlopen(req, context=ctx, timeout=60) as resp:
        return resp.read()


def angular_sep_deg(ra1_h: float, dec1_d: float, ra2_h: float, dec2_d: float) -> float:
    ra1 = math.radians(ra1_h * 15.0)
    dec1 = math.radians(dec1_d)
    ra2 = math.radians(ra2_h * 15.0)
    dec2 = math.radians(dec2_d)
    cos_sep = math.sin(dec1) * math.sin(dec2) + math.cos(dec1) * math.cos(dec2) * math.cos(ra1 - ra2)
    return math.degrees(math.acos(max(-1.0, min(1.0, cos_sep))))


def parse_hms(text: str):
    if not text:
        return None
    parts = text.strip().split(":")
    if len(parts) < 2:
        return None
    try:
        h = float(parts[0])
        m = float(parts[1])
        s = float(parts[2]) if len(parts) > 2 else 0.0
        return h + m / 60.0 + s / 3600.0
    except ValueError:
        return None


def parse_dms(text: str):
    if not text:
        return None
    text = text.strip()
    sign = -1.0 if text.startswith("-") else 1.0
    text = text.lstrip("+-")
    parts = text.split(":")
    if len(parts) < 2:
        return None
    try:
        d = float(parts[0])
        m = float(parts[1])
        s = float(parts[2]) if len(parts) > 2 else 0.0
        return sign * (d + m / 60.0 + s / 3600.0)
    except ValueError:
        return None


def parse_float(text: str):
    if not text:
        return None
    try:
        return float(text.strip())
    except ValueError:
        return None


def parse_int(text: str):
    if not text:
        return None
    try:
        return int(float(text.strip()))
    except ValueError:
        return None


def format_catalog_id(raw: str) -> str:
    """Formats OpenNGC 'NGC0224' -> 'NGC 224', 'IC1805' -> 'IC 1805', 'M031' -> 'M31'."""
    m = re.match(r"^(NGC|IC|M|C|B)0*(\d+)(.*)$", raw.strip(), re.IGNORECASE)
    if not m:
        return raw.strip()
    prefix = m.group(1).upper()
    num = m.group(2)
    suffix = m.group(3)
    if prefix in ("M", "C", "B"):
        return f"{prefix}{num}{suffix}"
    return f"{prefix} {num}{suffix}"


def build_stars_catalog():
    existing_path = RESOURCES / "BrightStarsCatalog.json"
    existing_data = json.loads(existing_path.read_text(encoding="utf-8"))
    constellation_lines = existing_data.get("constellationLines", [])
    constellation_labels = existing_data.get("constellationLabels", [])
    existing_stars = existing_data.get("stars", [])

    # Collect existing star IDs referenced by constellation lines + named legacy stars
    referenced_ids = set()
    for line in constellation_lines:
        referenced_ids.add(line["starA"])
        referenced_ids.add(line["starB"])

    legacy_anchors = [s for s in existing_stars if s["id"] in referenced_ids or s.get("isNamed")]

    raw_gz = fetch_bytes(HYG_URL)
    csv_text = gzip.decompress(raw_gz).decode("utf-8", errors="replace")

    hyg_stars = []
    reader = csv.DictReader(io.StringIO(csv_text))
    for row in reader:
        hyg_id = parse_int(row.get("id", ""))
        if hyg_id is None or hyg_id == 0:
            continue  # Skip Sol
        mag = parse_float(row.get("mag", ""))
        if mag is None or mag > STAR_MAG_LIMIT:
            continue
        ra = parse_float(row.get("ra", ""))
        dec = parse_float(row.get("dec", ""))
        if ra is None or dec is None:
            continue

        proper = (row.get("proper") or "").strip()
        hip = parse_int(row.get("hip", ""))
        hr = parse_int(row.get("hr", ""))
        ci = parse_float(row.get("ci", ""))
        con = (row.get("con") or "").strip()

        hyg_stars.append({
            "hyg_id": hyg_id,
            "id": f"hyg-{hyg_id}",
            "proper": proper,
            "hip": hip,
            "hr": hr,
            "ra": ra,
            "dec": dec,
            "mag": mag,
            "ci": ci,
            "con": con,
        })

    # Sort brightest first for optimal render & label priority
    hyg_stars.sort(key=lambda s: s["mag"])

    # Match legacy constellation anchor stars to HYG v4.4 stars so all 320 stick-figure
    # segments resolve cleanly to exact HYG coordinates without breaking IDs.
    used_legacy_ids = set()
    matched_count = 0
    for anchor in legacy_anchors:
        a_ra = anchor["raHours"]
        a_dec = anchor["decDeg"]
        a_mag = anchor["magnitude"]
        a_id = anchor["id"]
        if a_id in used_legacy_ids:
            continue

        best_star = None
        best_score = 999.0
        for s in hyg_stars:
            if abs(s["dec"] - a_dec) > 0.45:
                continue
            sep = angular_sep_deg(a_ra, a_dec, s["ra"], s["dec"])
            if sep < 0.35:
                score = sep * 4.0 + abs(s["mag"] - a_mag) * 0.25
                if score < best_score and not s["id"] in used_legacy_ids:
                    best_score = score
                    best_star = s

        if best_star is not None:
            best_star["id"] = a_id
            if not best_star["proper"] and anchor.get("name"):
                best_star["proper"] = anchor["name"]
            used_legacy_ids.add(a_id)
            matched_count += 1

    print(f"HYG v4.4 stars <= mag {STAR_MAG_LIMIT}: {len(hyg_stars)} (matched {matched_count}/{len(legacy_anchors)} constellation anchors)")

    # Verify constellation line integrity
    star_id_set = {s["id"] for s in hyg_stars}
    valid_lines = [l for l in constellation_lines if l["starA"] in star_id_set and l["starB"] in star_id_set]
    print(f"Constellation lines resolved: {len(valid_lines)}/{len(constellation_lines)}")

    # Compact representation: i=id, n=proper, h=hip, r=hr, a=ra, d=dec, m=mag, c=ci, k=con
    compact_stars = []
    for s in hyg_stars:
        obj = {
            "i": s["id"],
            "a": round(s["ra"], 5),
            "d": round(s["dec"], 4),
            "m": round(s["mag"], 2),
        }
        if s["proper"]:
            obj["n"] = s["proper"]
        if s["hip"] is not None:
            obj["h"] = s["hip"]
        if s["hr"] is not None:
            obj["r"] = s["hr"]
        if s["ci"] is not None:
            obj["c"] = round(s["ci"], 2)
        if s["con"]:
            obj["k"] = s["con"]
        compact_stars.append(obj)

    bundle = {
        "source": "HYG v4.4 (Astronexus, CC BY-SA-4.0)",
        "magLimit": STAR_MAG_LIMIT,
        "stars": compact_stars,
        "constellationLines": valid_lines,
        "constellationLabels": constellation_labels,
    }

    out_path = RESOURCES / "BrightStarsCatalog.json"
    out_bytes = json.dumps(bundle, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    out_path.write_bytes(out_bytes)
    print(f"Wrote {out_path} ({len(out_bytes) / 1024:.1f} KB)")


def build_openngc_catalog():
    existing_path = RESOURCES / "TargetsCatalog.json"
    existing_targets = json.loads(existing_path.read_text(encoding="utf-8"))
    curated_by_cat = {}
    curated_special = []
    for t in existing_targets:
        cat_key = t.get("catalogID", "").upper().replace(" ", "")
        curated_by_cat[cat_key] = t
        if t.get("planetKey") or t.get("id") in ("sgrA", "m24", "m40", "m45", "m73"):
            curated_special.append(t)

    ngc_csv = fetch_bytes(OPENNGC_URL).decode("utf-8", errors="replace")
    addendum_csv = fetch_bytes(OPENNGC_ADDENDUM_URL).decode("utf-8", errors="replace")

    records = []
    seen_ids = set()
    seen_messier = set()
    seen_caldwell = set()

    def process_csv(text: str):
        reader = csv.DictReader(io.StringIO(text), delimiter=";")
        for row in reader:
            raw_name = (row.get("Name") or "").strip()
            obj_type = (row.get("Type") or "").strip()
            if not raw_name or obj_type in ("NonEx", "Dup", "*", "**", "Nova"):
                # Still allow if it's a Messier or Caldwell object (e.g. M40 is **, M73 is *Grp)
                m_col = (row.get("M") or "").strip()
                if not m_col and raw_name not in CALDWELL_MAP:
                    continue

            ra = parse_hms(row.get("RA", ""))
            dec = parse_dms(row.get("Dec", ""))
            if ra is None or dec is None:
                continue

            v_mag = parse_float(row.get("V-Mag", ""))
            b_mag = parse_float(row.get("B-Mag", ""))
            mag = v_mag if v_mag is not None else b_mag

            maj = parse_float(row.get("MajAx", ""))
            min_ax = parse_float(row.get("MinAx", ""))
            pa = parse_float(row.get("PosAng", ""))

            con_abbr = (row.get("Const") or "").strip()
            con_full = CONSTELLATION_NAMES.get(con_abbr, con_abbr)

            m_num = (row.get("M") or "").strip()
            messier_id = f"M{int(m_num)}" if m_num.isdigit() else None
            caldwell_id = CALDWELL_MAP.get(raw_name)
            if raw_name.startswith("C") and raw_name[1:].isdigit():
                caldwell_id = f"C{int(raw_name[1:])}"

            formatted_raw = format_catalog_id(raw_name)
            primary_cat = messier_id or formatted_raw
            alt_parts = []
            if messier_id and formatted_raw != messier_id:
                alt_parts.append(formatted_raw)
            if caldwell_id and caldwell_id != primary_cat:
                alt_parts.append(caldwell_id)
            if raw_name.startswith("M") and raw_name[1:].isdigit():
                messier_id = f"M{int(raw_name[1:])}"
                primary_cat = messier_id

            common_raw = (row.get("Common names") or "").strip()
            common_name = common_raw.split(",")[0].strip() if common_raw else ""

            # Check curated overrides (notes & common names)
            curated = curated_by_cat.get(primary_cat.upper().replace(" ", "")) or curated_by_cat.get(formatted_raw.upper().replace(" ", ""))
            if not common_name and curated:
                common_name = curated.get("name", "")
            if not common_name:
                common_name = primary_cat

            # Resolve ID: use lowercase m31 / ngc7000 / ic1805
            rec_id = (messier_id.lower() if messier_id else raw_name.lower())
            if rec_id in seen_ids:
                continue
            seen_ids.add(rec_id)
            if messier_id:
                seen_messier.add(messier_id)
            if caldwell_id:
                seen_caldwell.add(caldwell_id)

            # Default sizes & mag fallbacks
            if maj is None or maj <= 0:
                maj = 2.0 if obj_type in ("G", "GGroup", "GPair", "GTrpl") else (1.0 if obj_type == "PN" else 5.0)
            if min_ax is None or min_ax <= 0:
                min_ax = maj * (0.65 if obj_type == "G" else 0.85)
            if mag is None:
                mag = 9.5 if (messier_id or caldwell_id) else 13.5

            entry = {
                "id": rec_id,
                "cat": primary_cat,
                "name": common_name,
                "con": con_full,
                "t": obj_type,
                "ra": round(ra, 4),
                "dec": round(dec, 3),
                "mag": round(mag, 2),
                "maj": round(maj, 2),
                "min": round(min_ax, 2),
            }
            if alt_parts:
                entry["alt"] = ", ".join(alt_parts)
            if pa is not None:
                entry["pa"] = round(pa, 1)
            if curated and curated.get("notes"):
                entry["notes"] = curated["notes"]

            records.append(entry)

    process_csv(ngc_csv)
    process_csv(addendum_csv)

    # Ensure any curated special objects (planets, Sgr A*, M24, M40, M45, M73) not already present are added
    for t in curated_special:
        tid = t["id"]
        if tid in seen_ids:
            continue
        seen_ids.add(tid)
        cat = t["catalogID"]
        if cat.startswith("M") and cat[1:].isdigit():
            seen_messier.add(cat)
        cat_to_type = {
            "Planet": "Pln",
            "Milky Way": "MW",
            "Cluster": "OCl",
            "Nebula": "Neb",
            "Galaxy": "G",
            "Planetary": "PN",
        }
        entry = {
            "id": tid,
            "cat": cat,
            "name": t["name"],
            "con": t["constellation"],
            "t": cat_to_type.get(t["category"], "Neb"),
            "ra": round(t["rightAscensionHours"], 4),
            "dec": round(t["declinationDegrees"], 3),
            "mag": round(t["magnitude"], 2),
            "maj": round(t["widthArcmin"], 2),
            "min": round(t["heightArcmin"], 2),
        }
        if t.get("planetKey"):
            entry["pk"] = t["planetKey"]
        if t.get("notes"):
            entry["notes"] = t["notes"]
        records.append(entry)

    # Sort: Messier & Planets & Caldwell & bright named objects first, then by magnitude
    def sort_key(r):
        is_planet = 0 if r.get("pk") else 1
        is_messier = 0 if r["cat"].startswith("M") and r["cat"][1:].isdigit() else 1
        is_caldwell = 0 if (r.get("alt") and "C" in r["alt"]) or (r["cat"].startswith("C") and r["cat"][1:].isdigit()) else 1
        return (is_planet, is_messier, is_caldwell, r["mag"], r["cat"])

    records.sort(key=sort_key)

    print(f"OpenNGC total objects: {len(records)} | Messier: {len(seen_messier)}/110 | Caldwell: {len(seen_caldwell)}/109")

    out_path = RESOURCES / "TargetsCatalog.json"
    out_bytes = json.dumps(records, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    out_path.write_bytes(out_bytes)
    print(f"Wrote {out_path} ({len(out_bytes) / 1024:.1f} KB)")


def main():
    RESOURCES.mkdir(parents=True, exist_ok=True)
    build_stars_catalog()
    build_openngc_catalog()
    print("Done! All offline catalogs built successfully.")


if __name__ == "__main__":
    main()
