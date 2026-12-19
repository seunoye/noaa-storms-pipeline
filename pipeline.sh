#!/usr/bin/env bash
# ./pipeline.sh
# ---------------------------------------------------------------------------
# NOAA Storm Events pipeline
#
# Downloads NOAA Storm Events locations, details, and fatalities files listed
# in LAYERS below, decompresses them, and stores them in one GeoPackage.
# Locations become point layers (EPSG:4326); details and fatalities are tables.
#
#   download (.csv.gz) -> extract (.csv) -> convert (GeoPackage layer)
#
# Inputs:   None — files are downloaded from NOAA's public server.
# Outputs:  data/raw/        downloaded .csv.gz files (cached between runs)
#           data/processed/  decompressed CSVs + storm_locations.gpkg
#
# Idempotent: safe to re-run. Existing downloads and CSVs are reused, and the
# GeoPackage is rebuilt from scratch each time so it never has duplicate rows.
#
# Prerequisites:
#   - GDAL (ogr2ogr, ogrinfo)   check: ogr2ogr --version
#   - curl, gunzip
#
# Usage:    bash pipeline.sh
# ---------------------------------------------------------------------------

set -euo pipefail   # stop on errors, unset variables, and failed pipes

# --- Configuration (edit this block) --------------------------------------

# Where NOAA publishes the files.
BASE_URL="${BASE_URL:-https://www.ncei.noaa.gov/pub/data/swdi/stormevents/csvfiles}"

# One entry per year/issue, as "YEAR:CREATED_DATE". NOAA reissues a year's file
# under a new created-date (the "_cYYYYMMDD" part of the name), so both the
# year and the date are needed to build the exact filename.
# Each entry downloads all three datasets below for that year and issue.
LAYERS=(
    "2026:20261119"
)

DATASETS=(locations details fatalities)

RAW_DIR="data/raw"
PROC_DIR="data/processed"
GPKG_FILE="$PROC_DIR/storm_locations.gpkg"

# Run relative to this script's folder, wherever you launch it from.
cd "$(dirname "$0")"

# --- STEP 1: Set up --------------------------------------------------------
echo "================================================================"
echo "  STEP 1/4  Set up"
echo "================================================================"

# Fail early with a clear message if a tool is missing.
for CMD in curl gunzip ogr2ogr ogrinfo; do
    if ! command -v "$CMD" >/dev/null 2>&1; then
        echo "❌ '$CMD' not found. Install it first (GDAL provides ogr2ogr/ogrinfo)."
        exit 1
    fi
done
echo "✅ Tools found (GDAL: $(ogr2ogr --version))"

# Create the output folders (-p = no error if they already exist).
mkdir -p "$RAW_DIR" "$PROC_DIR"
echo "✅ Folders ready: $RAW_DIR  $PROC_DIR"
echo "📋 Year/issue combinations: ${#LAYERS[@]}"
echo "📋 Datasets per combination: ${#DATASETS[@]}"

# --- STEPS 2-4 run once per layer -----------------------------------------
# We rebuild the GeoPackage from scratch every run so re-runs never create
# duplicate rows. The CSVs and downloads are cached, so this is quick.
rm -f "$GPKG_FILE"
FIRST=1
COUNT=0
TOTAL=$(( ${#LAYERS[@]} * ${#DATASETS[@]} ))

for ENTRY in "${LAYERS[@]}"; do
    YEAR="${ENTRY%%:*}"       # text before the colon
    CREATED="${ENTRY##*:}"    # text after the colon

    for DATASET in "${DATASETS[@]}"; do
        GZ_FILE="StormEvents_${DATASET}-ftp_v1.0_d${YEAR}_c${CREATED}.csv.gz"
        CSV_FILE="StormEvents_${DATASET}_d${YEAR}_c${CREATED}.csv"
        LAYER="${DATASET}_${YEAR}_c${CREATED}"
        COUNT=$((COUNT + 1))

        echo ""
        echo "################################################################"
        echo "  Layer $COUNT of $TOTAL: $DATASET, year $YEAR (created $CREATED)"
        echo "################################################################"

        # --- STEP 2: Download ----------------------------------------------
        echo "--- STEP 2/4  Download"
        if [ -f "$RAW_DIR/$GZ_FILE" ]; then
            echo "⏭️  Already downloaded, skipping: $GZ_FILE"
        else
            echo "⬇️  Downloading $GZ_FILE"
            # Save to .part so an interrupted download is not reused.
            if ! curl -fL --progress-bar -o "$RAW_DIR/$GZ_FILE.part" "$BASE_URL/$GZ_FILE"; then
                rm -f "$RAW_DIR/$GZ_FILE.part"
                echo "❌ Download failed. Check this filename exists at:"
                echo "   $BASE_URL/$GZ_FILE"
                exit 1
            fi
            SIZE=$(wc -c < "$RAW_DIR/$GZ_FILE.part" | tr -d ' ')
            if ! gunzip -t "$RAW_DIR/$GZ_FILE.part"; then
                rm -f "$RAW_DIR/$GZ_FILE.part"
                echo "❌ Download is not a valid gzip file: $GZ_FILE"
                exit 1
            fi
            mv "$RAW_DIR/$GZ_FILE.part" "$RAW_DIR/$GZ_FILE"
            echo "✅ Downloaded ($SIZE bytes compressed)"
        fi

        # --- STEP 3: Extract -----------------------------------------------
        echo "--- STEP 3/4  Extract"
        if [ -f "$PROC_DIR/$CSV_FILE" ]; then
            echo "⏭️  Already extracted, skipping: $CSV_FILE"
        else
            echo "📦 Decompressing to $CSV_FILE"
            gunzip -c "$RAW_DIR/$GZ_FILE" > "$PROC_DIR/$CSV_FILE.tmp"
            mv "$PROC_DIR/$CSV_FILE.tmp" "$PROC_DIR/$CSV_FILE"
            echo "✅ Extracted"
        fi

        HEADER=$(head -n 1 "$PROC_DIR/$CSV_FILE")
        if [ -z "$HEADER" ] || [[ "$HEADER" != *EVENT_ID* ]]; then
            echo "❌ $CSV_FILE does not look like a NOAA Storm Events CSV. Header was:"
            echo "   $HEADER"
            exit 1
        fi
        if [ "$DATASET" = "locations" ]; then
            if [[ "$HEADER" != *LATITUDE* || "$HEADER" != *LONGITUDE* ]]; then
                echo "❌ $CSV_FILE has no LATITUDE/LONGITUDE columns. Header was:"
                echo "   $HEADER"
                exit 1
            fi
        fi
        echo "📊 Columns: $HEADER"

        # --- STEP 4: Convert to a GeoPackage layer -------------------------
        echo "--- STEP 4/4  Convert to GeoPackage layer '$LAYER'"
        OGR_ARGS=(
            -f GPKG "$GPKG_FILE" "$PROC_DIR/$CSV_FILE"
            -nln "$LAYER"
            -oo AUTODETECT_TYPE=YES
        )
        if [ "$DATASET" = "locations" ]; then
            OGR_ARGS+=(
                -oo X_POSSIBLE_NAMES=LONGITUDE
                -oo Y_POSSIBLE_NAMES=LATITUDE
                -a_srs EPSG:4326
            )
        fi

        if [ "$FIRST" -eq 1 ]; then
            ogr2ogr "${OGR_ARGS[@]}"
            FIRST=0
        else
            ogr2ogr "${OGR_ARGS[@]}" -update -append
        fi

        FEATURES=$(ogrinfo -so "$GPKG_FILE" "$LAYER" | grep "Feature Count" || true)
        echo "✅ Added layer '$LAYER' (${FEATURES:-feature count unavailable})"
    done
done

# --- Summary ----------------------------------------------------------------
echo ""
echo "================================================================"
echo "  Done"
echo "================================================================"
echo "📦 GeoPackage: $GPKG_FILE ($(( $(wc -c < "$GPKG_FILE" | tr -d ' ') / 1048576 )) MB)"
echo "🔍 Layers inside it:"
ogrinfo "$GPKG_FILE"
echo "🎉 Open $GPKG_FILE in QGIS to explore, or query it with ogrinfo / DuckDB."
