#!/usr/bin/env bash
# join_events.sh
# ---------------------------------------------------------------------------
# Enriches the NOAA storm LOCATION points with event details and fatality
# counts, by joining on EVENT_ID.
#
#   locations (points)  --LEFT JOIN-->  details   (1 row per event)
#                       --LEFT JOIN-->  fatalities (0..many rows per event,
#                                                   counted per event first)
#
# This is an attribute join on EVENT_ID (not a spatial join): every point
# keeps its geometry and gains the matching event's attributes.
#
# Run pipeline.sh first — it builds data/processed/storm_locations.gpkg.
#
# Inputs:   data/processed/storm_locations.gpkg   (layer locations_<Y>_c<D>)
#           StormEvents_details_d<Y>_c<D>.csv and
#           StormEvents_fatalities_d<Y>_c<D>.csv
#             - used as-is if already in data/processed/ or data/
#             - otherwise downloaded from NOAA and extracted
# Outputs:  data/processed/storm_events_joined_<YEAR>.gpkg
#               layer: storm_events_<YEAR>   (points + event attributes)
#           data/processed/staging_<YEAR>.gpkg  (intermediate tables)
#
# Usage:    bash join_events.sh
# ---------------------------------------------------------------------------

set -euo pipefail

# --- Configuration (edit this block) --------------------------------------
YEAR=2026
CREATED=20261119          # the _cYYYYMMDD part of the NOAA filenames

BASE_URL="${BASE_URL:-https://www.ncei.noaa.gov/pub/data/swdi/stormevents/csvfiles}"
MIN_BYTES="${MIN_BYTES:-1000}"   # smaller than this = error page, not data

DATA_DIR="data"
RAW_DIR="$DATA_DIR/raw"
PROC_DIR="$DATA_DIR/processed"
LOC_GPKG="$PROC_DIR/storm_locations.gpkg"
LOC_LAYER="locations_${YEAR}_c${CREATED}"
STAGING="$PROC_DIR/staging_${YEAR}.gpkg"
OUT_GPKG="$PROC_DIR/storm_events_joined_${YEAR}.gpkg"
OUT_LAYER="storm_events_${YEAR}"

cd "$(dirname "$0")"

# --- STEP 1: Set up and check inputs --------------------------------------
echo "================================================================"
echo "  STEP 1/5  Set up"
echo "================================================================"
for CMD in ogr2ogr ogrinfo; do
    command -v "$CMD" >/dev/null 2>&1 || { echo "❌ '$CMD' not found."; exit 1; }
done
mkdir -p "$RAW_DIR" "$PROC_DIR"

# The locations layer must already exist (made by pipeline.sh).
if [ ! -f "$LOC_GPKG" ] || ! ogrinfo "$LOC_GPKG" "$LOC_LAYER" >/dev/null 2>&1; then
    echo "❌ Layer '$LOC_LAYER' not found in $LOC_GPKG."
    echo "   Add \"${YEAR}:${CREATED}\" to LAYERS in pipeline.sh, re-run it,"
    echo "   and check the layer names with:  ogrinfo $LOC_GPKG"
    exit 1
fi
echo "✅ Found locations layer: $LOC_LAYER"

# --- STEP 2: Find (or download) the details + fatalities CSVs -------------
echo ""
echo "================================================================"
echo "  STEP 2/5  Find the details + fatalities CSVs"
echo "================================================================"
DETAILS_CSV=""
FATAL_CSV=""

for KIND in details fatalities; do
    NAME="StormEvents_${KIND}_d${YEAR}_c${CREATED}.csv"
    GZ="StormEvents_${KIND}-ftp_v1.0_d${YEAR}_c${CREATED}.csv.gz"
    CSV="$PROC_DIR/$NAME"

    if [ -f "$CSV" ]; then
        echo "⏭️  Using existing CSV: $CSV"
    elif [ -f "$DATA_DIR/$NAME" ]; then
        CSV="$DATA_DIR/$NAME"
        echo "⏭️  Using existing CSV: $CSV"
    else
        # Not found locally: download and extract it.
        for CMD in curl gunzip; do
            command -v "$CMD" >/dev/null 2>&1 || { echo "❌ '$CMD' not found."; exit 1; }
        done

        if [ -f "$RAW_DIR/$GZ" ]; then
            echo "⏭️  Already downloaded: $GZ"
        else
            echo "⬇️  Downloading $GZ"
            # Save to .part first so an interrupted download is never reused.
            if ! curl -fL --progress-bar -o "$RAW_DIR/$GZ.part" "$BASE_URL/$GZ"; then
                rm -f "$RAW_DIR/$GZ.part"
                echo "❌ Download failed. Check the filename exists at: $BASE_URL/"
                exit 1
            fi
            SIZE=$(wc -c < "$RAW_DIR/$GZ.part" | tr -d ' ')
            if [ "$SIZE" -lt "$MIN_BYTES" ]; then
                rm -f "$RAW_DIR/$GZ.part"
                echo "❌ Only $SIZE bytes — that looks like an error page."
                exit 1
            fi
            mv "$RAW_DIR/$GZ.part" "$RAW_DIR/$GZ"
            echo "✅ Downloaded ($SIZE bytes)"
        fi

        echo "📦 Extracting to $CSV"
        gunzip -c "$RAW_DIR/$GZ" > "$CSV.tmp"
        mv "$CSV.tmp" "$CSV"
    fi

    # The join key must be in the file.
    HEADER=$(head -n 1 "$CSV")
    if [[ "$HEADER" != *EVENT_ID* ]]; then
        echo "❌ No EVENT_ID column in $CSV. Header was:"
        echo "   $HEADER"
        exit 1
    fi
    echo "📋 $KIND columns: $HEADER"

    if [ "$KIND" = "details" ]; then DETAILS_CSV="$CSV"; else FATAL_CSV="$CSV"; fi
done

# --- STEP 3: Load everything into one staging GeoPackage ------------------
# SQL can only join tables that live in the same data source, so we copy the
# locations layer and the two CSVs (as non-spatial tables) into one file.
echo ""
echo "================================================================"
echo "  STEP 3/5  Load locations, details and fatalities into $STAGING"
echo "================================================================"
rm -f "$STAGING"

echo "📍 Copying locations layer"
ogr2ogr -f GPKG "$STAGING" "$LOC_GPKG" "$LOC_LAYER" -nln locations

echo "📄 Loading details table from $DETAILS_CSV"
# -oo AUTODETECT_TYPE=YES reads numbers as numbers (so EVENT_ID matches).
ogr2ogr -f GPKG "$STAGING" "$DETAILS_CSV" -nln details \
    -oo AUTODETECT_TYPE=YES -update

echo "📄 Loading fatalities table from $FATAL_CSV"
ogr2ogr -f GPKG "$STAGING" "$FATAL_CSV" -nln fatalities \
    -oo AUTODETECT_TYPE=YES -update
echo "✅ Staging tables ready"

# --- STEP 4: Join with SQL -------------------------------------------------
echo ""
echo "================================================================"
echo "  STEP 4/5  Join on EVENT_ID"
echo "================================================================"
# Why the fatalities subquery? One event can have several fatality rows.
# Joining them directly would repeat each location point once per fatality.
# So we first count fatalities per EVENT_ID (one row per event), then join.
#
# LEFT JOIN keeps every location point even when an event has no matching
# details or fatality rows (those columns are simply empty / 0).
SQL=$(cat <<'EOF'
SELECT
    l.geom,
    l.EVENT_ID, l.EPISODE_ID, l.YEARMONTH, l.LOCATION_INDEX,
    l."RANGE" AS RANGE_MI, l.AZIMUTH, l.LOCATION, l.LATITUDE, l.LONGITUDE,
    d.STATE, d.EVENT_TYPE, d.CZ_NAME, d.WFO,
    d.BEGIN_DATE_TIME, d.END_DATE_TIME,
    d.INJURIES_DIRECT, d.INJURIES_INDIRECT,
    d.DEATHS_DIRECT, d.DEATHS_INDIRECT,
    d.DAMAGE_PROPERTY, d.DAMAGE_CROPS,
    d.MAGNITUDE, d.MAGNITUDE_TYPE, d.TOR_F_SCALE,
    d.EVENT_NARRATIVE,
    COALESCE(f.n_fatalities, 0) AS n_fatalities
FROM locations AS l
LEFT JOIN details AS d
       ON l.EVENT_ID = d.EVENT_ID
LEFT JOIN (SELECT EVENT_ID, COUNT(*) AS n_fatalities
             FROM fatalities
            GROUP BY EVENT_ID) AS f
       ON l.EVENT_ID = f.EVENT_ID
EOF
)

rm -f "$OUT_GPKG"
echo "🔗 Running join -> $OUT_GPKG (layer $OUT_LAYER)"
# -sql    run the query against the staging file
# -nln    name of the output layer
# -nlt    the result is point geometry
# -a_srs  make the CRS explicit (WGS 84)
ogr2ogr -f GPKG "$OUT_GPKG" "$STAGING" \
    -sql "$SQL" \
    -nln "$OUT_LAYER" -nlt POINT -a_srs EPSG:4326

# --- STEP 5: Verify --------------------------------------------------------
echo ""
echo "================================================================"
echo "  STEP 5/5  Verify"
echo "================================================================"
count() { ogrinfo -so "$1" "$2" | awk '/Feature Count/ {print $3}'; }
IN_COUNT=$(count "$LOC_GPKG" "$LOC_LAYER")
OUT_COUNT=$(count "$OUT_GPKG" "$OUT_LAYER")
echo "📊 Location points in:  $IN_COUNT"
echo "📊 Joined points out:   $OUT_COUNT"
if [ "$IN_COUNT" != "$OUT_COUNT" ]; then
    echo "❌ Row counts differ — the join changed the number of points."
    echo "   Check for duplicate EVENT_IDs in the details file."
    exit 1
fi
echo "✅ Counts match: no points lost or duplicated"

echo "🔍 Points with no matching event details (should be few or none):"
ogrinfo -q -dialect SQLite -sql \
    "SELECT COUNT(*) AS unmatched FROM $OUT_LAYER WHERE EVENT_TYPE IS NULL" \
    "$OUT_GPKG" | grep -E "unmatched" || true

echo "🔍 Points belonging to events with fatalities:"
ogrinfo -q -dialect SQLite -sql \
    "SELECT COUNT(*) AS with_fatalities FROM $OUT_LAYER WHERE n_fatalities > 0" \
    "$OUT_GPKG" | grep -E "with_fatalities" || true

echo ""
echo "🎉 Done: $OUT_GPKG (layer $OUT_LAYER)"
echo "   Note: event attributes repeat on every location row of the same"
echo "   event, so don't sum DEATHS_DIRECT or damage across rows without"
echo "   first reducing to one row per EVENT_ID."
