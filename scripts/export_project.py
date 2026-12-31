#!/usr/bin/env python3
"""Export TagLab project annotations.

Usage:
  python3 scripts/export_project.py --project PATH_OR_NAME
  python3 scripts/export_project.py --project nb_black_2-5-26
  python3 scripts/export_project.py --project princess
  python3 scripts/export_project.py --all

If --all is used, a master CSV will be written to `data/master_taglab_data.csv`.
When exporting a single project, this script now defaults to writing only the
per-project CSV in the project folder (named `<projectname>_export.csv`).
Use `--skip-master` and `--no-project-csv` to control outputs.
Project folders are discovered recursively under `taglab_projects`. Passing a
parent folder to `--project` exports all projects below it.

"""
import argparse
import json
import csv
import re
from pathlib import Path
import sys

REPO_ROOT = Path(__file__).resolve().parents[1]
PROJECTS_ROOT = REPO_ROOT / 'taglab_projects'
DATA_ROOT = REPO_ROOT / 'data'
MASTER_CSV = REPO_ROOT / 'data' / 'master_taglab_data.csv'


def normalize_photo_filename(filename):
    return Path(str(filename).strip()).stem.casefold()


def normalize_project_name(project_name):
    return re.sub(r'[^a-z0-9]', '', str(project_name).strip().casefold())


def load_gps_coordinates():
    coordinate_dir = DATA_ROOT / 'cleaned_coordinates'
    coordinate_files = (
        sorted(coordinate_dir.rglob('*.csv'))
        if coordinate_dir.exists()
        else []
    )

    coordinates_by_project = {}
    sources = {}
    for path in coordinate_files:
        suffix = '_photo_coordinates'
        project_key = path.stem.casefold()
        if not project_key.endswith(suffix):
            continue
        project_key = normalize_project_name(project_key[:-len(suffix)])

        with path.open('r', newline='', encoding='utf-8-sig') as f:
            reader = csv.DictReader(f)
            columns = {
                name.strip().casefold(): name
                for name in (reader.fieldnames or [])
                if name is not None
            }
            if not {'filename', 'lat', 'lon'}.issubset(columns):
                continue

            for line_number, row in enumerate(reader, start=2):
                filename = (row.get(columns['filename']) or '').strip()
                lat = (row.get(columns['lat']) or '').strip()
                lon = (row.get(columns['lon']) or '').strip()
                if not filename or not lat or not lon:
                    continue

                try:
                    latitude = float(lat)
                    longitude = float(lon)
                except ValueError as exc:
                    raise ValueError(
                        f'Invalid GPS coordinates in {path} at row {line_number}'
                    ) from exc
                if not -90 <= latitude <= 90 or not -180 <= longitude <= 180:
                    raise ValueError(
                        f'GPS coordinates out of range in {path} at row {line_number}'
                    )

                photo_key = normalize_photo_filename(filename)
                value = (lat, lon)
                project_coordinates = coordinates_by_project.setdefault(project_key, {})
                source_key = (project_key, photo_key)
                if photo_key in project_coordinates and project_coordinates[photo_key] != value:
                    raise ValueError(
                        f'Conflicting GPS coordinates for {filename!r} in the '
                        f'{project_key!r} project: {sources[source_key]} and {path}'
                    )
                project_coordinates[photo_key] = value
                sources[source_key] = path

    return coordinates_by_project


def add_gps_coordinates(rows, gps_coordinates, project_key):
    project_coordinates = gps_coordinates.get(normalize_project_name(project_key), {})
    for row in rows:
        lat, lon = project_coordinates.get(
            normalize_photo_filename(row['photo_filename']),
            ('', ''),
        )
        row['lat'] = lat
        row['lon'] = lon
    return rows


def is_project_json(path):
    return (
        path.name not in {'coral_dictionary.json', 'template_project.json'}
        and 'backup' not in path.name.lower()
        and not any(part.lower().startswith('backups') for part in path.parts)
    )


def project_jsons(dirpath):
    return sorted(p for p in Path(dirpath).glob('*.json') if is_project_json(p))


def discover_project_dirs(root):
    project_dirs = {
        path.parent
        for path in Path(root).rglob('*.json')
        if is_project_json(path)
    }
    return sorted(project_dirs)


def project_folder_name(dirpath):
    dirp = Path(dirpath).resolve()
    try:
        return dirp.relative_to(PROJECTS_ROOT.resolve()).as_posix()
    except ValueError:
        return dirp.name


def process_project_dir(dirpath, write_project_csv=True, gps_coordinates=None):
    dirp = Path(dirpath).resolve()
    jsons = project_jsons(dirp)
    if not jsons:
        return 0, []
    proj_file = jsons[0]
    try:
        project = json.load(open(proj_file, 'r', encoding='utf-8'))
    except Exception as e:
        print(f"Failed to load {proj_file}: {e}")
        return 0, []

    rows = []
    for img in project.get('images', []):
        photo_name = img.get('name', proj_file.name)
        px_to_mm = float(img.get('map_px_to_mm_factor', 1.0) or 1.0)
        ann = img.get('annotations', {})
        regions = ann.get('regions', [])
        points = ann.get('points', [])

        for r in regions:
            if not isinstance(r, dict):
                continue
            area_px = r.get('area', 0)
            perim_px = r.get('perimeter', 0)
            area_cm2 = (float(area_px) * (px_to_mm ** 2)) / 100.0 if area_px else 0.0
            perim_cm = (float(perim_px) * px_to_mm) / 10.0 if perim_px else 0.0
            bbox = r.get('bbox', [])
            length_cm = width_cm = 0.0
            if isinstance(bbox, (list, tuple)) and len(bbox) == 4:
                w_px = bbox[2]; h_px = bbox[3]
                length_cm = (max(w_px, h_px) * px_to_mm) / 10.0
                width_cm = (min(w_px, h_px) * px_to_mm) / 10.0

            rows.append({
                'project_folder': project_folder_name(dirp),
                'photo_filename': photo_name,
                'colony_id': r.get('id',''),
                'class': r.get('class name',''),
                'substrate': str(r.get('note','')).strip(),
                'area_cm2': round(area_cm2,3),
                'perimeter_cm': round(perim_cm,3),
                'length_cm': round(length_cm,3),
                'width_cm': round(width_cm,3)
            })

        for pt in points:
            if not isinstance(pt, dict):
                continue
            rows.append({
                'project_folder': project_folder_name(dirp),
                'photo_filename': photo_name,
                'colony_id': pt.get('Id',''),
                'class': pt.get('Class',''),
                'substrate': str(pt.get('Note','')).strip(),
                'area_cm2': 0.0,
                'perimeter_cm': 0.0,
                'length_cm': 0.0,
                'width_cm': 0.0
            })

    add_gps_coordinates(rows, gps_coordinates or {}, dirp.name)

    if write_project_csv and rows:
        # write per-project CSV named <project_json_basename>_export.csv (previous format)
        out = dirp / (proj_file.stem + '_export.csv')
        out.parent.mkdir(parents=True, exist_ok=True)
        with open(out, 'w', newline='', encoding='utf-8') as f:
            fieldnames = ['project_folder','photo_filename','colony_id','class','substrate','area_cm2','perimeter_cm','length_cm','width_cm','lat','lon']
            w = csv.DictWriter(f, fieldnames=fieldnames)
            w.writeheader(); w.writerows(rows)
        print(f'Wrote {len(rows)} rows to {out}')

    return len(rows), rows


def select_project_dirs(project):
    project_path = Path(project).expanduser()
    is_path = (
        project_path.is_absolute()
        or len(project_path.parts) > 1
        or project_path.exists()
    )
    if is_path:
        if not project_path.is_dir():
            return []
        if project_jsons(project_path):
            return [project_path.resolve()]
        return discover_project_dirs(project_path)

    matches = project_name_matches(project)
    if matches:
        return matches

    parent_dir = PROJECTS_ROOT / project
    if parent_dir.is_dir():
        return discover_project_dirs(parent_dir)
    return []


def project_name_matches(name):
    matches = []
    for project_dir in discover_project_dirs(PROJECTS_ROOT):
        if project_dir.name == name or any(
            project_file.stem == name for project_file in project_jsons(project_dir)
        ):
            matches.append(project_dir)
    return matches


def main():
    parser = argparse.ArgumentParser()
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument(
        '--project', '-p',
        help='Project folder name/path, or parent folder containing projects',
    )
    group.add_argument('--all', action='store_true', help='Process all project folders recursively')
    parser.add_argument('--no-project-csv', dest='project_csv', action='store_false', help='Do not write per-project CSV (only master)')
    parser.add_argument('--skip-master', dest='skip_master', action='store_true', help='Do not write the master CSV (useful when exporting single projects)')
    args = parser.parse_args()

    gps_coordinates = load_gps_coordinates()
    if gps_coordinates:
        photo_count = sum(len(project_coordinates) for project_coordinates in gps_coordinates.values())
        print(
            f'Loaded GPS coordinates for {photo_count} photos across '
            f'{len(gps_coordinates)} project folders'
        )
    else:
        print('No Garmin photo coordinate CSVs found; lat and lon will be blank')

    # default behavior: when running a single project, do not write the master CSV
    if not args.all:
        args.skip_master = True

    master_rows = []
    if args.all:
        for d in discover_project_dirs(PROJECTS_ROOT):
            n, rows = process_project_dir(
                d,
                write_project_csv=args.project_csv,
                gps_coordinates=gps_coordinates,
            )
            if rows:
                master_rows.extend(rows)
    else:
        project_dirs = select_project_dirs(args.project)
        if not project_dirs:
            print('Project folder or project-containing folder not found:', args.project, file=sys.stderr)
            sys.exit(2)
        if (
            len(Path(args.project).expanduser().parts) == 1
            and not Path(args.project).expanduser().is_absolute()
            and not Path(args.project).expanduser().exists()
        ):
            name_matches = project_name_matches(args.project)
        else:
            name_matches = []
        if len(name_matches) > 1:
            paths = ', '.join(str(path) for path in name_matches)
            print(
                f"Project name '{args.project}' is ambiguous; use a full path. Matches: {paths}",
                file=sys.stderr,
            )
            sys.exit(2)
        for project_dir in project_dirs:
            n, rows = process_project_dir(
                project_dir,
                write_project_csv=args.project_csv,
                gps_coordinates=gps_coordinates,
            )
            if rows:
                master_rows.extend(rows)

    # write master CSV unless the user requested skipping it
    if master_rows and not args.skip_master:
        MASTER_CSV.parent.mkdir(parents=True, exist_ok=True)
        with open(MASTER_CSV, 'w', newline='', encoding='utf-8') as f:
            fieldnames = ['project_folder','photo_filename','colony_id','class','substrate','area_cm2','perimeter_cm','length_cm','width_cm','lat','lon']
            w = csv.DictWriter(f, fieldnames=fieldnames)
            w.writeheader(); w.writerows(master_rows)
        print(f'Wrote master CSV with {len(master_rows)} rows to {MASTER_CSV}')


if __name__ == '__main__':
    main()
