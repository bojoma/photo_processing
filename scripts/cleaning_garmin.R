library(tidyverse)

# Run from the photo_processing project, optionally passing Garmin CSV paths.
input_args <- commandArgs(trailingOnly = TRUE)
input_files <- if (length(input_args) > 0) {
  path.expand(input_args)
} else {
  list.files(
    file.path("data", "garmin_csvs"),
    pattern = "\\.csv$",
    full.names = TRUE,
    recursive = TRUE,
    ignore.case = TRUE
  )
}
if (length(input_files) == 0) {
  stop("No Garmin CSV files found in data/garmin_csvs.")
}
if (any(!file.exists(input_files))) {
  stop(
    "Input CSV file(s) not found: ",
    paste(input_files[!file.exists(input_files)], collapse = ", ")
  )
}

output_names <- paste0(
  tools::file_path_sans_ext(basename(input_files)),
  "_photo_coordinates.csv"
)
if (anyDuplicated(output_names)) {
  stop("Input CSV files have duplicate basenames; outputs would overwrite each other.")
}

output_dir <- file.path("data", "cleaned_coordinates")

for (input_file in input_files) {
  raw_lines <- readLines(input_file, warn = FALSE)
  header_idx <- which(str_detect(raw_lines, "^ID,lat,lon,ele,time(?:,|$)"))[1]
  if (is.na(header_idx)) {
    stop("Could not find the Garmin waypoint header (ID,lat,lon,ele,time).")
  }

  data_indices <- which(str_detect(raw_lines, "^\\d+,"))
  data_indices <- data_indices[data_indices > header_idx]
  if (length(data_indices) == 0) {
    stop("Could not find photo data in the Garmin waypoint section.")
  }

  gaps <- which(diff(data_indices) > 1)
  last_data_idx <- if (length(gaps) > 0) {
    data_indices[gaps[1]]
  } else {
    data_indices[length(data_indices)]
  }
  extract_lines <- c(raw_lines[header_idx], raw_lines[data_indices[1]:last_data_idx])

  garmin_wpt <- read.csv(
    text = extract_lines,
    header = TRUE,
    stringsAsFactors = FALSE,
    fill = TRUE,
    check.names = FALSE
  )
  column_names <- names(garmin_wpt)
  unnamed_columns <- is.na(column_names) | column_names == ""
  column_names[unnamed_columns] <- paste0("unnamed_", which(unnamed_columns))
  names(garmin_wpt) <- make.unique(column_names)

  required_columns <- c("name", "type", "lat", "lon")
  missing_columns <- setdiff(required_columns, names(garmin_wpt))
  if (length(missing_columns) > 0) {
    stop(
      "Garmin waypoint data is missing columns: ",
      paste(missing_columns, collapse = ", ")
    )
  }

  photo_coordinates <- garmin_wpt %>%
    filter(str_to_lower(str_trim(as.character(type))) == "photo") %>%
    transmute(
      source_name = trimws(as.character(name)),
      filename = substr(source_name, 1, 8),
      lat = as.numeric(lat),
      lon = as.numeric(lon)
    )

  if (nrow(photo_coordinates) == 0) {
    waypoint_types <- unique(str_trim(as.character(garmin_wpt$type)))
    waypoint_types[is.na(waypoint_types) | waypoint_types == ""] <- "<blank>"
    stop(
      "No photo waypoints were found in ", normalizePath(input_file),
      ". Values in the Garmin 'type' column: ",
      paste(head(waypoint_types, 20), collapse = ", ")
    )
  }
  if (anyNA(photo_coordinates$filename) || any(photo_coordinates$filename == "")) {
    stop("One or more photo waypoints have an empty filename.")
  }
  if (anyNA(photo_coordinates$lat) || anyNA(photo_coordinates$lon)) {
    stop("One or more photo waypoints have invalid latitude or longitude values.")
  }
  if (any(abs(photo_coordinates$lat) > 90) || any(abs(photo_coordinates$lon) > 180)) {
    stop("One or more photo waypoints have coordinates outside valid latitude/longitude ranges.")
  }
  duplicate_filenames <- unique(
    photo_coordinates$filename[duplicated(photo_coordinates$filename)]
  )
  if (length(duplicate_filenames) > 0) {
    message(
      "Warning: duplicate 8-character photo filenames in ",
      basename(input_file),
      "; keeping the first waypoint occurrence for: ",
      paste(duplicate_filenames, collapse = ", ")
    )
    photo_coordinates <- photo_coordinates %>%
      distinct(filename, .keep_all = TRUE)
  }

  photo_coordinates <- photo_coordinates %>% select(-source_name)
  dir.create(output_dir, recursive = TRUE, showWarnings = FALSE)
  output_file <- file.path(
    output_dir,
    paste0(tools::file_path_sans_ext(basename(input_file)), "_photo_coordinates.csv")
  )
  write.csv(photo_coordinates, output_file, row.names = FALSE, na = "")
  message("Wrote ", nrow(photo_coordinates), " photo coordinates to ", output_file)
}
