# NOAA Storms Pipeline

A one-command pipeline that downloads NOAA Storm Events locations, details,
and fatalities files and stores them in one GeoPackage ready for analysis in
QGIS, GeoPandas, or DuckDB.

## What it does

`pipeline.sh` takes a list of years and NOAA created-dates (set at the top
of the script), pulls the `locations`, `details`, and `fatalities` files for
each entry from NOAA's public archive, decompresses them, and stores them in
`data/processed/storm_locations.gpkg`. Locations become WGS 84 point layers
built from `LATITUDE` and `LONGITUDE`; details and fatalities are
non-spatial attribute tables. The layers are named, for example,
`locations_2026_c20261119`, `details_2026_c20261119`, and
`fatalities_2026_c20261119`.

It is safe to re-run: existing downloads and extracted files are reused, and
the GeoPackage is rebuilt from scratch each time so it never holds
duplicate rows.

Total runtime: 3.54 seconds wall-clock for the measured run (`real` from
`/usr/bin/time -p`, 2026-12-03). Runtime varies with network speed and cache
state.

## The data

- **Source:** NOAA Storm Events Database (https://www.ncei.noaa.gov/data/storm-events/)
- **License:** Public domain (US federal data)
- **What's in it:** location records, event details, and reported fatalities
  for storm events in the United States. The records can be related by
  `EVENT_ID`. NOAA reissues a year's file under a new created-date, which is
  why both a year and a created-date are needed to build each filename.

  ## NOAA Storm events, contiguous USA

![SNOAA Storm events, contiguous USA, requested period 1 January–31 October 2026; source data 
currently available through August 2026](<img width="4960" height="3507" alt="storm-events-n1" src="https://github.com/user-attachments/assets/65620016-1836-440b-a29d-10f91407d847" />
)

> Coverage note: September–October 2026 events are not included; the loaded storm-event data currently ends in August 2026.

## How to run it

Requires GDAL (for `ogr2ogr` and `ogrinfo`) and standard Unix utilities
(`curl`, `gunzip`).

```bash
git clone https://github.com/{your-username}/noaa-storms-pipeline.git
cd noaa-storms-pipeline
chmod +x pipeline.sh
./pipeline.sh
```

To change which years are processed, edit the `LAYERS` list at the top of
`pipeline.sh`. Each entry is `"YEAR:CREATED_DATE"`, where the created-date is
the `_cYYYYMMDD` part of the NOAA filename:

```bash
LAYERS=(
  
    "2026:20261119"
)
```

## What I learned

## Reflections and next steps

**What I learned.** I automated a geospatial data pipeline with a single shell
script and GDAL. The script downloads the NOAA Storm Events files for 2026,
decompresses them, converts them to spatial layers with `ogr2ogr`, and writes
them to one GeoPackage that opens directly in QGIS. This replaced a manual
download, unzip and import routine with one repeatable command.

**Limitation: NOAA changes its file names.** NOAA reissues each year's files
under a new creation date (the `_cYYYYMMDD` part of the file name), and the
file layout has changed between releases. It is also important to state that the
data only covers January–August 2026, though the data release reads "20261119", 
so September and October are not included. Because the script uses fixed URLs, 
an update on NOAA's side can make the download step fail with a 404 or a
missing-column error. The script's checks (URL, gzip and header validation)
stop the run with a clear message instead of producing bad output.

**Next steps.**
- Join the details and fatalities files on `EVENT_ID` so every point carries its
  event type.
- Add a validation step that checks feature counts and expected columns after
  each run.

## Stack

- bash
- curl
- GDAL / ogr2ogr
- GeoPackage
