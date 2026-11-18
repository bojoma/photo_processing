#!/usr/bin/env python3
"""Build photo-level GIS data for the NB black 2-4-26 survey."""

import argparse
import csv
import json
import shutil
import subprocess
from collections import defaultdict
from pathlib import Path
from urllib.parse import quote


REPO_ROOT = Path(__file__).resolve().parents[1]
DEFAULT_INPUT = (
    REPO_ROOT
    / "taglab_projects"
    / "nathaniel"
    / "nb_black_2-4-26"
    / "nb_black_2-4-26_export.csv"
)
DEFAULT_PHOTO_ROOT = (
    REPO_ROOT.parent
    / "camera_offloads"
    / "nathaniel"
    / "Black_NB_2-4-26"
)
OUTPUT_DIR = REPO_ROOT / "gis_project" / "nb_black_2-4-26"
DEFAULT_LOCAL_URL_PREFIX = "../../../../camera_offloads/nathaniel/Black_NB_2-4-26"


def parse_args():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input-csv", type=Path, default=DEFAULT_INPUT)
    parser.add_argument("--photo-root", type=Path, default=DEFAULT_PHOTO_ROOT)
    parser.add_argument(
        "--photo-base-url",
        help=(
            "Public base URL for uploaded photos, e.g. "
            "https://storage.googleapis.com/BUCKET/nb_black_2-4-26. "
            "When omitted, use the local camera_offloads folder for preview."
        ),
    )
    return parser.parse_args()


def find_photo(photo_root, photo_filename):
    matches = [
        path
        for path in photo_root.iterdir()
        if path.is_file()
        and path.stem.casefold() == photo_filename.casefold()
        and path.suffix.casefold() in {".jpg", ".jpeg"}
    ]
    if len(matches) != 1:
        raise ValueError(
            f"Expected one JPEG for {photo_filename} in {photo_root}, found {len(matches)}"
        )
    return matches[0]


def read_photos(input_csv, photo_root, photo_base_url):
    groups = defaultdict(list)
    with input_csv.open(newline="", encoding="utf-8-sig") as file:
        reader = csv.DictReader(file)
        required_fields = {
            "project_folder",
            "photo_filename",
            "class",
            "colony_id",
            "substrate",
            "lat",
            "lon",
        }
        missing_fields = required_fields.difference(reader.fieldnames or [])
        if missing_fields:
            raise ValueError(f"CSV is missing required columns: {', '.join(sorted(missing_fields))}")
        for row in reader:
            groups[(row["project_folder"], row["photo_filename"])].append(row)

    photos = []
    for (project_folder, photo_filename), annotations in sorted(groups.items()):
        if any(not row["lat"].strip() or not row["lon"].strip() for row in annotations):
            raise ValueError(f"Missing or conflicting coordinates for {photo_filename}")
        coordinates = {
            (float(row["lat"]), float(row["lon"]))
            for row in annotations
        }
        if len(coordinates) != 1:
            raise ValueError(f"Missing or conflicting coordinates for {photo_filename}")
        latitude, longitude = coordinates.pop()
        if not -90 <= latitude <= 90 or not -180 <= longitude <= 180:
            raise ValueError(f"Coordinates out of range for {photo_filename}")

        source_photo = find_photo(photo_root, photo_filename)
        classes = sorted({row["class"].strip() for row in annotations if row["class"].strip()})
        substrates = sorted(
            {row["substrate"].strip() for row in annotations if row["substrate"].strip()}
        )
        details = [
            "class={class_name}; colony_id={colony_id}; substrate={substrate}; "
            "area_cm2={area}; perimeter_cm={perimeter}; length_cm={length}; width_cm={width}".format(
                class_name=row["class"].strip(),
                colony_id=row["colony_id"].strip(),
                substrate=row["substrate"].strip(),
                area=row.get("area_cm2", "").strip(),
                perimeter=row.get("perimeter_cm", "").strip(),
                length=row.get("length_cm", "").strip(),
                width=row.get("width_cm", "").strip(),
            )
            for row in annotations
        ]
        if photo_base_url:
            photo_url = (
                photo_base_url.rstrip("/")
                + "/"
                + quote(source_photo.name, safe="")
            )
        else:
            photo_url = f"{DEFAULT_LOCAL_URL_PREFIX}/{quote(source_photo.name, safe='')}"

        photos.append(
            {
                "project_folder": project_folder,
                "photo_filename": source_photo.name,
                "annotation_count": len(annotations),
                "classes": ", ".join(classes),
                "substrates": ", ".join(substrates),
                "has_unrecorded_substrate": any(
                    not row["substrate"].strip() for row in annotations
                ),
                "annotation_details": "\n".join(details),
                "photo_url": photo_url,
                "lat": latitude,
                "lon": longitude,
            }
        )
    return photos


def main():
    args = parse_args()
    input_csv = args.input_csv.expanduser().resolve()
    photo_root = args.photo_root.expanduser().resolve()
    if not input_csv.is_file():
        raise FileNotFoundError(f"Coordinate export not found: {input_csv}")
    if not photo_root.is_dir():
        raise FileNotFoundError(f"Photo directory not found: {photo_root}")

    photos = read_photos(input_csv, photo_root, args.photo_base_url)
    OUTPUT_DIR.mkdir(parents=True, exist_ok=True)
    geojson_path = OUTPUT_DIR / "photo_points.geojson"
    csv_path = OUTPUT_DIR / "photo_points.csv"
    gpkg_path = OUTPUT_DIR / "photo_points.gpkg"
    fields = [
        "project_folder",
        "photo_filename",
        "annotation_count",
        "classes",
        "substrates",
        "has_unrecorded_substrate",
        "annotation_details",
        "photo_url",
        "lat",
        "lon",
    ]

    features = [
        {
            "type": "Feature",
            "properties": {field: photo[field] for field in fields},
            "geometry": {
                "type": "Point",
                "coordinates": [photo["lon"], photo["lat"]],
            },
        }
        for photo in photos
    ]
    with geojson_path.open("w", encoding="utf-8") as file:
        json.dump(
            {"type": "FeatureCollection", "features": features},
            file,
            ensure_ascii=False,
            allow_nan=False,
            separators=(",", ":"),
        )
        file.write("\n")

    with csv_path.open("w", newline="", encoding="utf-8") as file:
        writer = csv.DictWriter(file, fieldnames=fields)
        writer.writeheader()
        writer.writerows(photos)

    ogr2ogr = shutil.which("ogr2ogr")
    if not ogr2ogr:
        raise RuntimeError(
            "ogr2ogr was not found. Install GDAL, then rerun to create the QGIS GeoPackage."
        )
    subprocess.run(
        [
            ogr2ogr,
            "-f",
            "GPKG",
            "-overwrite",
            str(gpkg_path),
            str(geojson_path),
            "-nln",
            "photo_points",
            "-a_srs",
            "EPSG:4326",
            "-lco",
            "SPATIAL_INDEX=YES",
        ],
        check=True,
    )
    print(f"Built {len(photos)} photo points from {input_csv}")
    print(f"GeoPackage: {gpkg_path}")
    print(f"GeoJSON:    {geojson_path}")
    print(f"CSV:        {csv_path}")


if __name__ == "__main__":
    main()
