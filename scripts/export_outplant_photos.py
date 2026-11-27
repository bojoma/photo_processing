#!/usr/bin/env python3
"""Export outplant TagLab geometry and photo-level benthic presence flags."""
import argparse
import csv
import json
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
DEFAULT_PROJECT_ROOT = REPO_ROOT / 'outplant_photos'
PRESENCE_CLASSES = {
    'CCA': {'CCA', 'CCA Other', '30/70 CCA + Turf', '70/30 CCA + Turf', '50/50 CCA + Turf'},
    'turf': {'Turf', '30/70 CCA + Turf', '70/30 CCA + Turf', '50/50 CCA + Turf'},
    'red algae': {'Red algae', 'Galaxaura', 'Peysonnelia'},
    'bivalve': {'Bivalve'},
}
RED_ALGAE_NOTES = {'red algae', 'red aglae'}
MASTER_EXPORT_NAME = 'master_outplant_photos_export.csv'
EXPORT_COLUMNS = [
    'project_folder',
    'photo_filename',
    'acquisition_date',
    'area_cm2',
    'perimeter_cm',
    'length_cm',
    'width_cm',
    *PRESENCE_CLASSES,
]


def photo_presence(annotations):
    annotation_groups = [
        (annotations.get('regions', []), 'class name'),
        (annotations.get('points', []), 'Class'),
    ]
    class_names = {
        region.get('class name', '')
        for region in annotations.get('regions', [])
        if isinstance(region, dict)
    }
    class_names.update(
        point.get('Class', '')
        for point in annotations.get('points', [])
        if isinstance(point, dict)
    )
    red_algae_in_other_note = any(
        annotation.get(class_key) == 'Other'
        and (annotation.get('Note') or annotation.get('note') or '')
        .strip()
        .casefold() in RED_ALGAE_NOTES
        for group, class_key in annotation_groups
        for annotation in group
        if isinstance(annotation, dict)
    )
    return {
        column: 'P'
        if class_names.intersection(classes)
        or (column == 'red algae' and red_algae_in_other_note)
        else 'A'
        for column, classes in PRESENCE_CLASSES.items()
    }


def photo_geometry(regions, px_to_mm):
    valid_regions = [region for region in regions if isinstance(region, dict)]
    area_cm2 = sum(float(region.get('area', 0) or 0) for region in valid_regions)
    area_cm2 *= px_to_mm**2 / 100.0
    perimeter_cm = sum(
        float(region.get('perimeter', 0) or 0) for region in valid_regions
    )
    perimeter_cm *= px_to_mm / 10.0

    largest_region = max(
        valid_regions,
        key=lambda region: float(region.get('area', 0) or 0),
        default={},
    )
    bbox = largest_region.get('bbox', [])
    length_cm = width_cm = 0.0
    if isinstance(bbox, (list, tuple)) and len(bbox) == 4:
        width_px, height_px = bbox[2], bbox[3]
        length_cm = max(width_px, height_px) * px_to_mm / 10.0
        width_cm = min(width_px, height_px) * px_to_mm / 10.0

    return {
        'area_cm2': round(area_cm2, 3),
        'perimeter_cm': round(perimeter_cm, 3),
        'length_cm': round(length_cm, 3),
        'width_cm': round(width_cm, 3),
    }


def export_project(project_file, project_root):
    with project_file.open('r', encoding='utf-8') as f:
        project = json.load(f)

    project_folder = project_file.parent.relative_to(project_root).as_posix()
    rows = []
    for image in project.get('images', []):
        photo_name = image.get('name', project_file.name)
        px_to_mm = float(image.get('map_px_to_mm_factor', 1.0) or 1.0)
        annotations = image.get('annotations', {})
        presence = photo_presence(annotations)
        row = {
            'project_folder': project_folder,
            'photo_filename': photo_name,
            'acquisition_date': image.get('acquisition_date', ''),
            **photo_geometry(annotations.get('regions', []), px_to_mm),
            **presence,
        }
        rows.append(row)

    output_file = project_file.with_name(f'{project_file.stem}_export.csv')
    with output_file.open('w', newline='', encoding='utf-8') as f:
        writer = csv.DictWriter(f, fieldnames=EXPORT_COLUMNS)
        writer.writeheader()
        writer.writerows(rows)
    print(f'Wrote {len(rows)} rows to {output_file}')
    return len(rows)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        '--project-root',
        type=Path,
        default=DEFAULT_PROJECT_ROOT,
        help=f'Root folder containing outplant project directories (default: {DEFAULT_PROJECT_ROOT})',
    )
    args = parser.parse_args()
    project_root = args.project_root.expanduser().resolve()
    if not project_root.is_dir():
        parser.error(f'Project root does not exist or is not a directory: {project_root}')

    project_files = sorted(
        path for path in project_root.rglob('*_taglab_project.json')
        if path.is_file()
    )
    if not project_files:
        parser.error(f'No *_taglab_project.json files found under {project_root}')

    for project_file in project_files:
        export_project(project_file, project_root)

    master_rows = []
    for project_file in project_files:
        export_file = project_file.with_name(
            f'{project_file.stem}_export.csv'
        )
        with export_file.open('r', newline='', encoding='utf-8') as project_csv:
            reader = csv.DictReader(project_csv)
            if reader.fieldnames != EXPORT_COLUMNS:
                raise ValueError(f'Unexpected columns in {export_file}')
            master_rows.extend(reader)

    master_file = project_root / MASTER_EXPORT_NAME
    with master_file.open('w', newline='', encoding='utf-8') as f:
        writer = csv.DictWriter(f, fieldnames=EXPORT_COLUMNS)
        writer.writeheader()
        writer.writerows(master_rows)
    print(f'Wrote master export to {master_file}')


if __name__ == '__main__':
    main()
