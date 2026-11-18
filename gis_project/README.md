# Hurricane Hole coral photo gallery

This static gallery shows photos with at least one of the selected coral annotations. It groups multiple annotation rows into one photo card and includes one optional substrate/note filter.

## Preview locally

From the repository root, run:

```bash
python3 -m http.server 8000 --directory gis_project
```

Then open <http://localhost:8000>. Serving the folder over HTTP is needed because the page loads `photos.json` with `fetch`.

## Publish with GitHub Pages

If GitHub Pages is configured to publish the repository's branch root, the gallery will be available at:

```text
https://<account>.github.io/<repository>/gis_project/
```

All gallery paths are relative, so the site also works when served from a subfolder. In the repository's **Settings → Pages**, choose the branch and `/ (root)` as the publishing source. No build step is required.

The selected original JPEGs currently take about 657 MB. GitHub Pages has a 1 GB published-site limit, so there is room for the static gallery but not unlimited additional photos. Lazy loading helps visitors avoid downloading every image at once; it does not reduce the files needed to publish the site.

## Refresh the gallery data

`photos.json` is the gallery's index: one entry per photo, with its annotation classes and substrate/note values. If the photo collection or `annotations.csv` changes, regenerate this file so entries point to the filenames in `photos/`.

The substrate/note values are shown as recorded in the source exports. In particular, blank values are exposed as **Unrecorded**; other free-text values are not normalized.
