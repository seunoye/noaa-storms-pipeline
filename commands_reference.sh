#!/usr/bin/env bash
# commands_reference.sh
# ---------------------------------------------------------------------------
# Quick-reference examples for common GIS CLI commands, adapted to the NOAA
# Storm Events pipeline.
# This file is NOT meant to be run top-to-bottom — copy individual commands
# into your terminal as needed.
#
# All commands assume you're in the project folder (noaa-storms-pipeline/)
# and have already run ./pipeline.sh so that:
#   data/raw/        contains the downloaded StormEvents_locations-*.csv.gz
#   data/processed/  contains the extracted CSVs and storm_locations.gpkg
#
# The GeoPackage has one point layer per NOAA file, named:
#   StormEvents_locations_<YEAR>_c<CREATED>
#   e.g. StormEvents_locations_2024_c20261119, StormEvents_locations_2025_c20260819, ...
#
# Columns in each layer:
#   YEARMONTH, EPISODE_ID, EVENT_ID, LOCATION_INDEX, RANGE, AZIMUTH,
#   LOCATION, LATITUDE, LONGITUDE, LAT2, LON2   (+ point geometry)
#
# Tools covered: ogrinfo, ogr2ogr, curl, gunzip, wc, head
# ---------------------------------------------------------------------------

# Handy variables used in the examples below. Paste these first.
GPKG="data/processed/storm_locations.gpkg"
LAYER="locations_2026_c20261119"


# =========================================================================
# 1. INSPECTING FILES1: locations_2026_c20261119 (Point)
oluwaseunoyemakinde@MacBookAir noaa-storms-pipeline % ogrinfo -so "$GPKG" "$LAYER"

INFO: Open of `data/processed/storm_locations.gpkg'
      using driver `GPKG' successful.
ERROR 1: Couldn't fetch requested layer StormEvents_locations_2026_c20261119.
oluwaseunoyemakinde@MacBookAir noaa-storms-pipeline % 
# =========================================================================

# --- ogrinfo: summarize a vector file without opening a GIS application ---

# List the layers in the GeoPackage
ogrinfo "$GPKG"

# Show column names, geometry type, feature count, CRS for one layer
ogrinfo -so "$GPKG" "$LAYER"

# Show the first feature with all its attributes
ogrinfo "$GPKG" "$LAYER" -fid 1

# Check CRS / projection info
ogrinfo -so "$GPKG" "$LAYER" | grep -A2 "Layer SRS"

# Feature count for just this layer
ogrinfo -so "$GPKG" "$LAYER" | grep "Feature Count"

# Count rows per month in a layer (handy for comparing two issues of a year)
ogrinfo -dialect SQLite -sql \
    "SELECT YEARMONTH, COUNT(*) AS n FROM $LAYER GROUP BY YEARMONTH ORDER BY YEARMONTH" \
    "$GPKG"

# --- head/wc: quick CSV inspection ---

# Preview the first 5 lines (header + 4 rows)
head -n 5 data/processed/StormEvents_locations_d2024_c20261119.csv

# Count rows (subtract 1 for header)
wc -l data/processed/StormEvents_locations_d2024_c20261119.csv

# List column names from the header, numbered
head -n 1 data/processed/StormEvents_locations_d2026_c20261119.csv | tr ',' '\n' | cat -n

# Peek inside a .gz without extracting it
gunzip -c data/raw/StormEvents_locations-ftp_v1.0_d2026_c20261119.csv.gz | head -n 5


# =========================================================================
# 2. DOWNLOADING DATA
# =========================================================================

# --- curl: download files from the internet ---

# Download a single file (-f fails on HTTP errors, -L follows redirects)
curl -fL -o data/raw/StormEvents_locations-ftp_v1.0_d2026_c20261119.csv.gz \
    "https://www.ncei.noaa.gov/pub/data/swdi/stormevents/csvfiles/StormEvents_locations-ftp_v1.0_d2026_c20261119.csv.gz"

# Same, with a progress bar
curl -fL --progress-bar -o data/raw/StormEvents_locations-ftp_v1.0_d2026_c20261119.csv.gz \
    "https://www.ncei.noaa.gov/pub/data/swdi/stormevents/csvfiles/StormEvents_locations-ftp_v1.0_d2026_c20261119.csv.gz"

# Download only if the file doesn't already exist
[ -f data/raw/StormEvents_locations-ftp_v1.0_d2026_c20261119.csv.gz ] || \
    curl -fL -o data/raw/StormEvents_locations-ftp_v1.0_d2026_c20261119.csv.gz \
    "https://www.ncei.noaa.gov/pub/data/swdi/stormevents/csvfiles/StormEvents_locations-ftp_v1.0_d2026_c20261119.csv.gz"

# See which files NOAA currently publishes for a year
# (the _cYYYYMMDD part changes when NOAA reissues a file)
curl -sL "https://www.ncei.noaa.gov/pub/data/swdi/stormevents/csvfiles/" \
    | grep -o 'StormEvents_locations-ftp_v1.0_d2026_c[0-9]*\.csv\.gz' | sort -u

# Decompress, keeping the .gz (-c writes to the screen/redirect instead)
gunzip -c data/raw/StormEvents_locations-ftp_v1.0_d2026_c20261119.csv.gz \
    > data/processed/StormEvents_locations_d2026_c20261119.csv


# =========================================================================
# 3. FORMAT CONVERSION WITH ogr2ogr
# =========================================================================

# --- Basic conversions (using the real data files) ---

# CSV with lat/lon → GeoPackage layer (what pipeline.sh does for each file)
ogr2ogr -f "GPKG" data/processed/test.gpkg \
    data/processed/StormEvents_locations_d2026_c20261119.csv \
    -nln StormEvents_locations_2026 \
    -oo X_POSSIBLE_NAMES=LONGITUDE \
    -oo Y_POSSIBLE_NAMES=LATITUDE \
    -oo AUTODETECT_TYPE=YES \
    -a_srs EPSG:4326

# Add another layer to an existing GeoPackage (-update -append)
ogr2ogr -f "GPKG" data/processed/test.gpkg \
    data/processed/StormEvents_locations_d2025_c20261119.csv \
    -nln StormEvents_locations_2025 \
    -oo X_POSSIBLE_NAMES=LONGITUDE \
    -oo Y_POSSIBLE_NAMES=LATITUDE \
    -oo AUTODETECT_TYPE=YES \
    -a_srs EPSG:4326 \
    -update -append

# One layer of the GeoPackage → GeoJSON
ogr2ogr -f "GeoJSON" data/processed/StormEvents_locations_2026.geojson "$GPKG" "$LAYER"

# One layer → GeoParquet (needs a GDAL build with the Parquet driver)
rm -f data/processed/locations_2026.parquet
ogr2ogr -f "Parquet" data/processed/locations_2026.parquet "$GPKG" "$LAYER"

# One layer → Shapefile (creates a folder with .shp, .dbf, .prj, .shx;
# column names longer than 10 characters get shortened)
ogr2ogr -f "ESRI Shapefile" data/processed/locations_2026_shp/ "$GPKG" "$LAYER"

# One layer → plain CSV with the coordinates written out
ogr2ogr -f "CSV" data/processed/locations_2026_export.csv "$GPKG" "$LAYER" \
    -lco GEOMETRY=AS_XY

# --- Reprojection ---

# Reproject from WGS84 (degrees) to Web Mercator (meters)
ogr2ogr -f "GeoJSON" data/processed/locations_2026_3857.geojson "$GPKG" "$LAYER" \
    -s_srs EPSG:4326 -t_srs EPSG:3857

# Reproject to an equal-area projection for the continental US (NAD83 / Conus Albers)
ogr2ogr -f "GPKG" data/processed/locations_2026_albers.gpkg "$GPKG" "$LAYER" \
    -t_srs EPSG:5070 -nln locations_2026_albers

# --- Filtering ---

# Only records from January 2026 onward (YEARMONTH looks like 202601)
ogr2ogr -f "GeoJSON" data/processed/locations_2026_h2.geojson "$GPKG" "$LAYER" \
    -where "YEARMONTH >= 202607" -nln locations_2026_h2

# Only records with a given compass direction
ogr2ogr -f "GeoJSON" data/processed/locations_north.geojson "$GPKG" "$LAYER" \
    -where "AZIMUTH = 'N'" -nln locations_north

# Records for one named place (LOCATION is the nearest place name)
ogr2ogr -f "GeoJSON" data/processed/locations_place.geojson "$GPKG" "$LAYER" \
    -where "LOCATION LIKE '%OKLAHOMA CITY%'" -nln locations_place

# Clip to a bounding box (rough box around Oklahoma: minx, miny, maxx, maxy)
ogr2ogr -f "GeoJSON" data/processed/locations_oklahoma.geojson "$GPKG" "$LAYER" \
    -clipdst -103 33.6 -94.4 37

# Run a SQL query against the GeoPackage
ogr2ogr -f "GeoJSON" data/processed/locations_sql.geojson "$GPKG" \
    -sql "SELECT * FROM $LAYER WHERE YEARMONTH = 202605" \
    -nln locations_202605

# NOTE: these files hold locations only. Fields like event type or damage
# live in NOAA's separate "details" files, which link to these by EVENT_ID.

# --- Loading into PostGIS (requires a running PostGIS container) ---

# GeoPackage layer → PostGIS table
# ogr2ogr -f "PostgreSQL" \
#     "PG:host=localhost port=5432 dbname=gis user=gis password=gis" \
#     "$GPKG" "$LAYER" \
#     -nln storm_locations_2026 \
#     -overwrite \
#     -lco GEOMETRY_NAME=wkb_geometry \
#     -t_srs EPSG:4326


# =========================================================================
# 4. SHELL SCRIPTING PATTERNS
# =========================================================================

# COPY EACH SNIPPET BELOW INDIVIDUALLY — these are separate examples,
# not a single script to run together.

# --- Snippet A: Loop over every layer in the GeoPackage ---

for LAYER_NAME in $(ogrinfo "$GPKG" | awk '/^[0-9]+:/ {print $2}'); do
    echo "Processing $LAYER_NAME..."
    ogrinfo -so "$GPKG" "$LAYER_NAME" | grep "Feature Count"
done


# --- Snippet A2: Loop over every downloaded CSV ---

for file in data/processed/StormEvents_locations_*.csv; do
    echo "$file: $(( $(wc -l < "$file") - 1 )) rows"
done


# --- Snippet B: Variables for reuse ---
# (Use these at the top of your own scripts)

YEAR=2024
CREATED=20261119
BASE_URL="https://www.ncei.noaa.gov/pub/data/swdi/stormevents/csvfiles"
GZ_FILE="StormEvents_locations-ftp_v1.0_d${YEAR}_c${CREATED}.csv.gz"
mkdir -p data/raw data/processed


# --- Snippet C: Error handling ---
# (Add this at the top of any script to stop on the first error, on unset
#  variables, and on failures inside pipes)

set -euo pipefail


# --- Snippet D: File size check (guard against bad downloads) ---
# A real file is far bigger than an HTML error page.

FILE_SIZE=$(wc -c < "data/raw/$GZ_FILE" | tr -d ' ')
if [ "$FILE_SIZE" -lt 10000 ]; then
    echo "ERROR: file is only $FILE_SIZE bytes — download may have failed"
fi


# --- Snippet E: Progress feedback ---
# Sprinkle echo statements through your scripts so you know what's happening.
# Example (paste one line at a time):
#
#   echo "Step 1/4: Setting up folders..."
#   echo "Step 2/4: Downloading data..."
#   echo "Step 3/4: Extracting..."
#   echo "Step 4/4: Converting to GeoPackage..."
#   echo "Done!"


# --- Snippet F: Skip work that's already done (idempotent scripts) ---

if [ -f "data/processed/StormEvents_locations_d${YEAR}_c${CREATED}.csv" ]; then
    echo "Already extracted, skipping."
else
    gunzip -c "data/raw/$GZ_FILE" > "data/processed/StormEvents_locations_d${YEAR}_c${CREATED}.csv"
fi
