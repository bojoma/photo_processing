# NB Black photo map test

This folder contains a photo-level map for `nb_black_2-4-26_export.csv`.
Repeated annotation rows for a photo are combined into one point, and the
popup lists its annotation classes, substrate values, and measurements.

## Build or refresh the map data

Run this from the repository root after changing the coordinate export or
adding images to the camera-offload folder:

```bash
python3 scripts/build_nb_black_photo_map.py
```

The script writes:

- `photo_points.gpkg` — open this in QGIS as the photo point layer.
- `photo_points.geojson` — the web map's point data.
- `photo_points.csv` — a one-row-per-photo table with longitude and latitude.

The input export is one row per annotation, so its 208 rows become 171
photo-level points. The export itself remains unchanged.

In QGIS, open `photo_points.gpkg` using **Layer → Add Layer → Add Vector
Layer**. The point layer uses EPSG:4326, with longitude as X and latitude as
Y. For an imagery backdrop, add an XYZ tile connection with this URL:

```text
https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}
```

Set the project CRS to EPSG:3857 if QGIS asks to reproject the basemap. The
Esri World Imagery layer's resolution and image date vary by location and zoom;
the layer does not guarantee the highest-resolution imagery for every site.
Keep Esri's tile attribution visible when using this service.

## Preview the Quarto site locally

Install Quarto if needed, then from the repository root run:

```bash
quarto render gis_project/nb_black_2-4-26
python3 -m http.server 8000 --directory ..
```

Run the server command from the repository root and open
<http://localhost:8000/photo_processing/gis_project/nb_black_2-4-26/_site/>.
Serving the surveys directory lets the local preview load the original images
from the sibling `camera_offloads` directory. The photo locations and Esri
imagery also require an internet connection.

## Move photo URLs to Google Cloud Storage

This test map points to the local original files. After creating a bucket and
uploading the JPEGs, rebuild the data with its public object URL prefix:

```bash
gcloud storage rsync ../camera_offloads/nathaniel/Black_NB_2-4-26 gs://YOUR_BUCKET/nb_black_2-4-26 --recursive
python3 scripts/build_nb_black_photo_map.py \
  --photo-base-url https://storage.googleapis.com/YOUR_BUCKET/nb_black_2-4-26
quarto render gis_project/nb_black_2-4-26
```

Replace `YOUR_BUCKET` with the bucket name. The bucket objects must be readable
by site visitors; a public static site cannot securely access a private bucket
without a backend that issues signed URLs. Check your organization's public
access policy before making objects public. The upload command is an example,
not an action run by the map builder.

After rendering with bucket URLs, publish the generated `_site` folder with
your chosen static host. Future photos can be added by updating the export and
photo directory, then rerunning the data builder before rendering again.
