# Build a side-by-side gallery from `potential_duplicates` in the current R session.
# Review decisions are stored in data/potential_duplicate_review.csv and carried
# forward when the gallery is rebuilt.

# to find duplicated coral images
master_taglab_data <- read_csv("data/master_taglab_data.csv")

max_distance_m <- 5
min_area_ratio <- 0.9

observations <- master_taglab_data %>%
  transmute(
    taglab_project,
    photo = str_sub(photo_filename, 1, 8),
    colony_id,
    class,
    area = as.numeric(area_cm2),
    lat = as.numeric(lat),
    lon = as.numeric(lon)
  ) %>%
  filter(
    !is.na(area), area > 0,
    !is.na(lat), !is.na(lon),
    !is.na(photo), photo != ""
  ) %>%
  distinct(taglab_project, photo, colony_id, .keep_all = TRUE) %>%
  rename(
    photo_a = photo, colony_a = colony_id, class_a = class,
    area_a = area, lat_a = lat, lon_a = lon
  )

potential_duplicates <- observations %>%
  inner_join(
    observations %>%
      rename(
        project_b = taglab_project, photo_b = photo_a,
        colony_b = colony_a, class_b = class_a,
        area_b = area_a, lat_b = lat_a, lon_b = lon_a
      ),
    by = character(),
    relationship = "many-to-many") %>%
  filter(photo_a < photo_b) %>%
  mutate(
    dlat = (lat_b - lat_a) * pi / 180,
    dlon = (lon_b - lon_a) * pi / 180,
    h = sin(dlat / 2)^2 +
      cos(lat_a * pi / 180) * cos(lat_b * pi / 180) * sin(dlon / 2)^2,
    distance_m = 2 * 6371000 * asin(pmin(1, sqrt(h))),
    area_ratio = pmin(area_a, area_b) / pmax(area_a, area_b),
    same_class = class_a == class_b
  ) %>%
  filter(distance_m <= max_distance_m, area_ratio >= min_area_ratio) %>%
  select(
    taglab_project, project_b, photo_a, colony_a, class_a, area_a,
    photo_b, colony_b, class_b, area_b,
    distance_m, area_ratio, same_class
  ) %>%
  arrange(distance_m, desc(area_ratio))

project_a_column <- if ("project_folder" %in% names(potential_duplicates)) {
  "project_folder"
} else if ("taglab_project" %in% names(potential_duplicates)) {
  "taglab_project"
} else {
  NA_character_
}

required_columns <- c(
  "project_b", "photo_a", "photo_b", "colony_a", "colony_b",
  "class_a", "class_b", "area_a", "area_b", "distance_m", "area_ratio", "same_class"
)
missing_columns <- c(
  if (is.na(project_a_column)) "project_folder or taglab_project",
  setdiff(required_columns, names(potential_duplicates))
)
if (length(missing_columns) > 0) {
  stop("`potential_duplicates` is missing: ", paste(missing_columns, collapse = ", "))
}

photo_key <- function(x) stringr::str_sub(as.character(x), 1, 8)

json_files <- list.files(
  "taglab_projects", pattern = "\\.json$", recursive = TRUE, full.names = TRUE
)
json_files <- json_files[!grepl("(^|[/\\\\])backups([/\\\\]|$)", json_files, ignore.case = TRUE)]
json_files <- json_files[basename(json_files) == paste0(basename(dirname(json_files)), ".json")]
projects_root <- normalizePath("taglab_projects", winslash = "/")
project_map <- tibble::tibble(
  json_path = json_files,
  project_path = substring(
    normalizePath(dirname(json_files), winslash = "/"), nchar(projects_root) + 2
  ),
  project_name = basename(dirname(json_files))
)

resolve_project <- function(x) {
  x <- as.character(x)
  if (x %in% project_map$project_path) return(x)
  matches <- project_map$project_path[project_map$project_name == basename(x)]
  if (length(matches) == 1) return(matches)
  NA_character_
}

project_a_input <- if (project_a_column == "taglab_project" && "bay" %in% names(potential_duplicates)) {
  paste(potential_duplicates$bay, potential_duplicates$taglab_project, sep = "/")
} else {
  potential_duplicates[[project_a_column]]
}

candidate_pairs <- potential_duplicates %>%
  mutate(
    photo_a = photo_key(photo_a),
    photo_b = photo_key(photo_b),
    project_a_path = vapply(project_a_input, resolve_project, character(1)),
    project_b_path = vapply(project_b, resolve_project, character(1))
  ) %>%
  mutate(
    pair_id = paste(
      project_a_path, photo_a, colony_a,
      project_b_path, photo_b, colony_b,
      sep = "::"
    )
  ) %>%
  filter(same_class) %>%
  distinct(pair_id, .keep_all = TRUE)

if (anyNA(candidate_pairs$project_a_path) || anyNA(candidate_pairs$project_b_path)) {
  stop(
    "Could not match these project names to TagLab JSON files: ",
    paste(unique(c(
      candidate_pairs[[project_a_column]][is.na(candidate_pairs$project_a_path)],
      candidate_pairs$project_b[is.na(candidate_pairs$project_b_path)]
    )), collapse = ", ")
  )
}

projects_to_index <- unique(c(candidate_pairs$project_a_path, candidate_pairs$project_b_path))

read_project_images <- function(project) {
  json_path <- project_map$json_path[match(project, project_map$project_path)]
  project_json <- jsonlite::fromJSON(json_path, simplifyVector = FALSE)
  image_records <- lapply(project_json$images, function(image_record) {
    channel <- image_record$channels[[1]]
    tibble::tibble(
      project = project,
      photo = photo_key(image_record$name),
      image_path = channel$filename
    )
  })

  dplyr::bind_rows(image_records) %>%
    dplyr::distinct(project, photo, .keep_all = TRUE)
}

image_index <- dplyr::bind_rows(lapply(projects_to_index, read_project_images))

review_path <- file.path("data", "potential_duplicate_review.csv")
gallery_path <- file.path("data", "potential_duplicate_gallery.html")

previous_reviews <- if (file.exists(review_path)) {
  readr::read_csv(review_path, show_col_types = FALSE) %>%
    dplyr::select(pair_id, decision, notes) %>%
    dplyr::distinct(pair_id, .keep_all = TRUE)
} else {
  tibble::tibble(pair_id = character(), decision = character(), notes = character())
}

review_table <- candidate_pairs %>%
  dplyr::left_join(
    image_index %>% dplyr::rename(project_a_path = project, photo_a = photo, image_a = image_path),
    by = c("project_a_path", "photo_a")
  ) %>%
  dplyr::left_join(
    image_index %>% dplyr::rename(project_b_path = project, photo_b = photo, image_b = image_path),
    by = c("project_b_path", "photo_b")
  ) %>%
  dplyr::left_join(previous_reviews, by = "pair_id") %>%
  dplyr::mutate(
    decision = dplyr::coalesce(decision, "unreviewed"),
    notes = dplyr::coalesce(notes, "")
  )

readr::write_csv(review_table, review_path, na = "")

pending_pairs <- review_table %>%
  dplyr::filter(!decision %in% c("same_coral", "different_coral"))

escape_html <- function(x) {
  x <- as.character(x)
  x <- gsub("&", "&amp;", x, fixed = TRUE)
  x <- gsub("<", "&lt;", x, fixed = TRUE)
  x <- gsub(">", "&gt;", x, fixed = TRUE)
  x <- gsub("\"", "&quot;", x, fixed = TRUE)
  gsub("'", "&#39;", x, fixed = TRUE)
}

image_uri <- function(path) {
  if (is.na(path) || !file.exists(path)) return(NA_character_)
  paste0("file://", gsub(" ", "%20", normalizePath(path, winslash = "/"), fixed = TRUE))
}

render_image <- function(path) {
  uri <- image_uri(path)
  if (is.na(uri)) {
    return("<div class='missing'>Image file not found</div>")
  }
  paste0("<img src='", escape_html(uri), "' loading='lazy'>")
}

cards <- if (nrow(pending_pairs) == 0) {
  "<p>All candidate pairs have been marked same_coral or different_coral.</p>"
} else {
  vapply(seq_len(nrow(pending_pairs)), function(i) {
    pair <- pending_pairs[i, ]
    paste0(
      "<section class='pair'>",
      "<h2>Pair ", i, "</h2>",
      "<p><b>Review ID:</b> <code>", escape_html(pair$pair_id), "</code></p>",
      "<p><b>Projects:</b> ", escape_html(pair$project_a_path), " &rarr; ",
      escape_html(pair$project_b_path), "</p>",
      "<p><b>Distance:</b> ", round(pair$distance_m, 2), " m &nbsp; ",
      "<b>Area ratio:</b> ", round(pair$area_ratio, 2), " &nbsp; ",
      "<b>Same class:</b> ", escape_html(pair$same_class), "</p>",
      "<div class='photos'>",
      "<figure>", render_image(pair$image_a),
      "<figcaption>", escape_html(pair$photo_a), " / colony ", escape_html(pair$colony_a),
      "<br>", escape_html(pair$class_a), "; area ", escape_html(pair$area_a), " cm&sup2;</figcaption></figure>",
      "<figure>", render_image(pair$image_b),
      "<figcaption>", escape_html(pair$photo_b), " / colony ", escape_html(pair$colony_b),
      "<br>", escape_html(pair$class_b), "; area ", escape_html(pair$area_b), " cm&sup2;</figcaption></figure>",
      "</div>",
      "<p>In <code>data/potential_duplicate_review.csv</code>, set this row's decision to ",
      "<code>same_coral</code>, <code>different_coral</code>, or <code>unsure</code>; add notes if useful.</p>",
      "</section>"
    )
  }, character(1)) %>% paste(collapse = "\n")
}

html <- c(
  "<!doctype html>",
  "<html><head><meta charset='utf-8'><title>Potential coral photo duplicates</title>",
  "<style>",
  "body{font:16px system-ui,sans-serif;max-width:1500px;margin:2rem auto;padding:0 1rem;color:#202124}",
  ".pair{border:1px solid #ccd2d8;border-radius:10px;padding:1rem;margin:1.5rem 0}",
  ".photos{display:grid;grid-template-columns:1fr 1fr;gap:1rem}",
  "figure{margin:0}img{width:100%;height:auto;max-height:70vh;object-fit:contain;background:#111}",
  "figcaption{padding:.5rem 0}.missing{height:240px;background:#eee;display:grid;place-items:center}",
  "code{overflow-wrap:anywhere}",
  "</style></head><body>",
  "<h1>Potential coral photo duplicates</h1>",
  "<p>Review pairs side by side. Mark each row in <code>data/potential_duplicate_review.csv</code>.</p>",
  cards,
  "</body></html>"
)

writeLines(html, gallery_path)
message("Review table: ", normalizePath(review_path, winslash = "/"))
message("Gallery: ", normalizePath(gallery_path, winslash = "/"))
utils::browseURL(normalizePath(gallery_path, winslash = "/"))

source("scripts/make_duplicate_review_gallery.R")
