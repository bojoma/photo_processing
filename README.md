# Photo Processing

## Overview

This repository contains utilities and data for processing TagLab photo exports and cleaning imagery-related survey data for the Hurricane Hole surveys project.

## Key contents

- `data/` : raw and derived CSV exports (including `master_taglab_data.csv`).
- `scripts/` : processing scripts (Python and R). Notable files:
  - `scripts/batch_export_taglab.py` — batch processes TagLab exports.
    - `scripts/export_project.py` — master exporter CLI; preferred way to export a single project or all projects. See usage below.
  - `scripts/cleaning_garmin.R` — R script for cleaning Garmin/track metadata.
- `taglab_projects/` : TagLab project JSONs, dictionaries, and per-project exports.
- `photo_processing.Rproj` : RStudio project file for R-based workflows.
- `index.html` and `Classifier_Instructions.md` : documentation and instructions for classification workflows.

## Getting started

1. Inspect the data directory:

```bash
ls -la data
```

2. Export TagLab annotations (recommended):

- Run the master exporter for a single project (by folder name or path):

```bash
# by project folder name (runs exporter and writes a per-project CSV next to the project JSON)
python3 scripts/export_project.py --project nb_black_2-5-26

# or by explicit path
python3 scripts/export_project.py --project taglab_projects/nb_black_2-5-26
```

- Export all projects and create/update the master CSV:

```bash
python3 scripts/export_project.py --all
```

- Export outplant geometry and photo-level presence/absence flags:

```bash
python3 scripts/export_outplant_photos.py
```

This writes a `<project>_taglab_project_export.csv` next to each outplant
project JSON and combines them into
`outplant_photos/master_outplant_photos_export.csv`, including the image
`acquisition_date`. The `CCA`, `turf`, `red algae`, and `bivalve` columns are `P` if
the photo has a matching annotation and `A` otherwise. Mixed CCA+turf classes
count as present for both; `CCA Other` counts as CCA. The red algae flag
includes `Red algae`, `Galaxaura`, and `Peysonnelia`, as well as an `Other`
annotation whose note is `red algae` or `red aglae`. The outplant project
dictionaries include `Red algae` and `Bivalve` labels for annotation. Exports
have one row per photo; when multiple regions are annotated, area and
perimeter are summed and length/width come from the largest region.

- Analyze outplant growth from the dated geometry exports:

```bash
Rscript scripts/analyze_outplant_growth.R
```

The script writes measurement and interval growth tables, an outplant summary,
and area trajectory plots to `outplant_photos/analysis/`. The summary includes
initial and final `length_cm` measurements and their difference (linear
extension in cm), plus linear extension per year (cm/year), for the
pre-disturbance and post-relocation periods. Annualized extension is blank when
fewer than two dated length measurements are available; endpoint fields are
blank when no length measurements are available for a period. It separates
pre-disturbance growth (through the last confirmed-alive date, April 24, 2026)
from post-relocation growth (May 12, 2026 onward) for the four survivors. The
low-tide event date is not known from the records; May 12 is the move date and
the first date the six corals were observed to appear dead. The script does
not impute zero growth after death. It also reads the sibling
`steer/data/NPS CMC STEER Outplant Experiment.xlsx` workbook when available;
for IDs without TagLab exports, its CoralData living-tissue areas are used.
The current workbook measurements for those six end on January 2, so the
summary flags their pre-disturbance coverage as incomplete. Once those corals
are measured in TagLab, their exports will take precedence over the workbook
records. The workbook and TagLab measurements use different workflows, so
compare survivor and dead-coral growth rates only after measuring the dead
corals with the same method. The results are descriptive for these ten
individuals; the low-tide event and subsequent relocation cannot be separated
causally.

Notes:
- Per-project wrapper scripts (`export_taglab.py`) were removed in favor of the single canonical script above. If you prefer lightweight wrappers, run `scripts/generate_project_exporters.py` to recreate them.
- To avoid creating or updating the master CSV when exporting a single project, pass `--skip-master`.
- Project discovery is recursive under `taglab_projects`, so projects grouped under folders such as `princess/` are included by `--all`. Pass a parent folder to `--project` to export its nested projects, or use a project folder name/path for one project. If a folder name matches multiple projects, use an explicit path.

3. Clean Garmin photo waypoints and join them to TagLab exports:

   - Open `photo_processing.Rproj` in RStudio and run `scripts/cleaning_garmin.R`.
   - Running `scripts/cleaning_garmin.R` processes every CSV in
     `data/garmin_csvs/` and writes a separate
     `<source>_photo_coordinates.csv` file for each one under
     `data/cleaned_coordinates/`. To process only specific files, pass one or
     more paths to the script, for example:

     ```bash
     Rscript scripts/cleaning_garmin.R data/garmin_csvs/nb_black_2-4-26.csv
     ```

     The script does not overwrite the source CSVs.
     Filenames are reduced to eight characters to remove digits Garmin may
     append. If multiple waypoints reduce to the same filename, the script
     warns and keeps the first occurrence in the source CSV.
   - Run `python3 scripts/export_project.py --all`. Matching `lat` and
     `lon` columns are added to per-project and master TagLab exports by
     photo filename. Photos without matching Garmin coordinates have blank
     coordinate fields.

   Only coordinate CSVs under `data/cleaned_coordinates/` are included in the
   join. Their filename stem (for example, `nb_black_2-4-26` in
   `nb_black_2-4-26_photo_coordinates.csv`) must match the TagLab project
   folder name. Coordinates are matched within that folder, so repeated photo
   filenames in other projects remain separate.

4. Use the R project for other cleaning or analysis in RStudio by opening `photo_processing.Rproj`.

## Data notes

- `master_taglab_data.csv` is the consolidated TagLab export used for downstream analysis.
- Per-project TagLab JSONs and CSVs are stored under `taglab_projects/` grouped by project folder.

## Contributing

If you add scripts or change data processing steps, please:

- Keep data exports in `taglab_projects/` named consistently (project-specific folder).

## Contact

For questions about the processing pipeline, contact the repository owner.
