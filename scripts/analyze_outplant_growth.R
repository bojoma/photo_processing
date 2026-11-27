#!/usr/bin/env Rscript

suppressPackageStartupMessages(library(tidyverse))

args <- commandArgs(trailingOnly = TRUE)
outplant_dir <- if (length(args) >= 1) args[[1]] else "outplant_photos"
output_dir <- if (length(args) >= 2) args[[2]] else file.path(outplant_dir, "analysis")
last_confirmed_alive <- as.Date("2026-04-24")
relocation_date <- as.Date("2026-05-12")
status_by_coral <- tribble(
  ~outplant_id, ~status_at_relocation,
  "0366", "survived",
  "2169", "survived",
  "2271", "survived",
  "2870", "survived",
  "0693", "appeared_dead",
  "0329", "appeared_dead",
  "1026", "appeared_dead",
  "2216", "appeared_dead",
  "2817", "appeared_dead",
  "2858", "appeared_dead"
) %>%
  mutate(
    last_confirmed_alive_date = last_confirmed_alive,
    relocation_date = relocation_date,
    first_dead_observed_date = if_else(
      status_at_relocation == "appeared_dead",
      relocation_date,
      as.Date(NA)
    )
)

if (!dir.exists(outplant_dir)) {
  stop("Outplant directory not found: ", outplant_dir)
}
outplant_dir <- normalizePath(outplant_dir)
output_dir <- path.expand(output_dir)

export_files <- list.files(
  outplant_dir,
  pattern = "_taglab_project_export\\.csv$",
  recursive = TRUE,
  full.names = TRUE
)
if (length(export_files) == 0) {
  stop("No outplant export CSVs found under ", outplant_dir,
       ". Run scripts/export_outplant_photos.py first.")
}

required_columns <- c(
  "project_folder", "photo_filename", "acquisition_date", "area_cm2",
  "length_cm", "width_cm"
)

taglab_measurements <- map_dfr(export_files, function(path) {
  data <- read_csv(path, show_col_types = FALSE, col_types = cols(
    project_folder = col_character(),
    photo_filename = col_character(),
    acquisition_date = col_date(format = "%Y-%m-%d"),
    .default = col_guess()
  ))
  missing_columns <- setdiff(required_columns, names(data))
  if (length(missing_columns) > 0) {
    stop(
      "Missing required columns in ", path, ": ",
      paste(missing_columns, collapse = ", "),
      ". Re-run scripts/export_outplant_photos.py."
    )
  }
  data %>%
    transmute(
      outplant_id = str_pad(project_folder, width = 4, side = "left", pad = "0"),
      photo_filename,
      acquisition_date,
      area_cm2 = as.numeric(area_cm2),
      length_cm = as.numeric(length_cm),
      width_cm = as.numeric(width_cm),
      measurement_source = "TagLab photo export"
    )
})

workbook_path <- if (length(args) >= 3) {
  path.expand(args[[3]])
} else {
  file.path(dirname(outplant_dir), "..", "..", "..", "steer", "data",
            "NPS CMC STEER Outplant Experiment.xlsx")
}

workbook_measurements <- tibble()
if (file.exists(workbook_path)) {
  coral_data <- readxl::read_excel(workbook_path, sheet = "CoralData")
  workbook_required_columns <- c(
    "Date of Data Collection", "LCDM Tag #", "Area CM^2 Living Tisue in Photo"
  )
  missing_columns <- setdiff(workbook_required_columns, names(coral_data))
  if (length(missing_columns) > 0) {
    stop(
      "Missing required CoralData columns in ", workbook_path, ": ",
      paste(missing_columns, collapse = ", ")
    )
  }
  workbook_measurements <- coral_data %>%
    transmute(
      outplant_id = str_pad(
        as.character(as.integer(`LCDM Tag #`)),
        width = 4, side = "left", pad = "0"
      ),
      photo_filename = as.character(`Photo used in ImageJ`),
      acquisition_date = as.Date(`Date of Data Collection`),
      area_cm2 = as.numeric(`Area CM^2 Living Tisue in Photo`),
      length_cm = NA_real_,
      width_cm = NA_real_,
      measurement_source = "Workbook living-tissue area"
    ) %>%
    filter(!is.na(outplant_id), !is.na(acquisition_date), !is.na(area_cm2))
} else if (length(args) >= 3) {
  stop("Coral workbook not found: ", workbook_path)
} else {
  warning(
    "Coral workbook not found at ", workbook_path,
    "; using TagLab exports only. Supply it as the third script argument ",
    "to include the other coral measurements."
  )
}

exported_ids <- unique(taglab_measurements$outplant_id)
measurements <- bind_rows(
  taglab_measurements,
  workbook_measurements %>% filter(!outplant_id %in% exported_ids)
) %>%
  left_join(status_by_coral, by = "outplant_id") %>%
  mutate(
    geometric_mean_size_cm = sqrt(length_cm * width_cm),
    analysis_period = case_when(
      acquisition_date <= last_confirmed_alive ~ "pre_disturbance",
      acquisition_date >= relocation_date & status_at_relocation == "survived" ~
        "post_relocation_survivor",
      acquisition_date > last_confirmed_alive & acquisition_date < relocation_date ~
        "disturbance_and_relocation_interval",
      TRUE ~ "after_death_confirmation"
    )
  ) %>%
  arrange(outplant_id, acquisition_date)

if (anyNA(measurements$acquisition_date)) {
  stop("One or more measurements have a missing or invalid acquisition_date.")
}
if (any(!is.finite(measurements$area_cm2)) || any(measurements$area_cm2 < 0)) {
  stop("Area measurements must be finite, non-negative numeric values.")
}
duplicate_dates <- measurements %>%
  count(outplant_id, acquisition_date) %>%
  filter(n > 1)
if (nrow(duplicate_dates) > 0) {
  stop(
    "More than one selected measurement exists for an outplant on a date: ",
    paste(duplicate_dates$outplant_id, duplicate_dates$acquisition_date,
          sep = " on ", collapse = ", ")
  )
}

missing_status_ids <- setdiff(unique(measurements$outplant_id), status_by_coral$outplant_id)
if (length(missing_status_ids) > 0) {
  stop("Coral IDs missing status assignments: ", paste(missing_status_ids, collapse = ", "))
}

calculate_intervals <- function(data, period_name) {
  data %>%
    group_by(outplant_id) %>%
    arrange(acquisition_date, .by_group = TRUE) %>%
    mutate(
      previous_date = lag(acquisition_date),
      interval_days = as.numeric(acquisition_date - previous_date),
      previous_area_cm2 = lag(area_cm2),
      area_change_cm2 = area_cm2 - previous_area_cm2,
      area_growth_cm2_per_year =
        area_change_cm2 / interval_days * 365.25,
      area_relative_growth_percent_per_year = if_else(
        area_cm2 > 0 & previous_area_cm2 > 0,
        100 * log(area_cm2 / previous_area_cm2) / interval_days * 365.25,
        NA_real_
      ),
      previous_size_cm = lag(geometric_mean_size_cm),
      size_change_mm = (geometric_mean_size_cm - previous_size_cm) * 10,
      size_growth_mm_per_year = size_change_mm / interval_days * 365.25,
      analysis_period = period_name
    ) %>%
    ungroup() %>%
    filter(!is.na(previous_date))
}

pre_event_measurements <- measurements %>%
  filter(acquisition_date <= last_confirmed_alive)
post_relocation_measurements <- measurements %>%
  filter(
    acquisition_date >= relocation_date,
    status_at_relocation == "survived"
  )
growth_intervals <- bind_rows(
  calculate_intervals(pre_event_measurements, "pre_disturbance"),
  calculate_intervals(post_relocation_measurements, "post_relocation_survivors")
)

pre_event_summary <- pre_event_measurements %>%
  group_by(outplant_id) %>%
  arrange(acquisition_date, .by_group = TRUE) %>%
  summarise(
    n_pre_event_measurements = n(),
    first_pre_event_date = first(acquisition_date),
    last_pre_event_date = last(acquisition_date),
    initial_pre_event_area_cm2 = first(area_cm2),
    last_pre_event_area_cm2 = last(area_cm2),
    pre_event_area_change_cm2 = last_pre_event_area_cm2 - initial_pre_event_area_cm2,
    pre_event_area_change_percent = if_else(
      initial_pre_event_area_cm2 > 0,
      100 * pre_event_area_change_cm2 / initial_pre_event_area_cm2,
      NA_real_
    ),
    pre_event_duration_years =
      as.numeric(last_pre_event_date - first_pre_event_date) / 365.25,
    pre_event_area_growth_cm2_per_year = if_else(
      pre_event_duration_years > 0,
      pre_event_area_change_cm2 / pre_event_duration_years,
      NA_real_
    ),
    days_before_last_confirmed_alive =
      as.numeric(last_confirmed_alive - last_pre_event_date),
    pre_event_coverage = if_else(
      last_pre_event_date == last_confirmed_alive,
      "Measured on last-confirmed-alive date",
      "Incomplete: no measurement on last-confirmed-alive date"
    ),
    .groups = "drop"
  )

pre_event_linear_extension_summary <- pre_event_measurements %>%
  filter(is.finite(length_cm)) %>%
  group_by(outplant_id) %>%
  arrange(acquisition_date, .by_group = TRUE) %>%
  summarise(
    initial_pre_event_length_cm = first(length_cm),
    final_pre_event_length_cm = last(length_cm),
    pre_event_linear_extension_cm =
      final_pre_event_length_cm - initial_pre_event_length_cm,
    pre_event_linear_extension_cm_per_year = if_else(
      last(acquisition_date) > first(acquisition_date),
      pre_event_linear_extension_cm /
        (as.numeric(last(acquisition_date) - first(acquisition_date)) / 365.25),
      NA_real_
    ),
    .groups = "drop"
  )

post_relocation_summary <- post_relocation_measurements %>%
  group_by(outplant_id) %>%
  arrange(acquisition_date, .by_group = TRUE) %>%
  summarise(
    n_post_relocation_measurements = n(),
    first_post_relocation_date = first(acquisition_date),
    last_post_relocation_date = last(acquisition_date),
    initial_post_relocation_area_cm2 = first(area_cm2),
    final_post_relocation_area_cm2 = last(area_cm2),
    post_relocation_area_change_cm2 =
      final_post_relocation_area_cm2 - initial_post_relocation_area_cm2,
    post_relocation_duration_years =
      as.numeric(last_post_relocation_date - first_post_relocation_date) / 365.25,
    post_relocation_area_growth_cm2_per_year = if_else(
      post_relocation_duration_years > 0,
      post_relocation_area_change_cm2 / post_relocation_duration_years,
      NA_real_
    ),
    .groups = "drop"
  )

post_relocation_linear_extension_summary <- post_relocation_measurements %>%
  filter(is.finite(length_cm)) %>%
  group_by(outplant_id) %>%
  arrange(acquisition_date, .by_group = TRUE) %>%
  summarise(
    initial_post_relocation_length_cm = first(length_cm),
    final_post_relocation_length_cm = last(length_cm),
    post_relocation_linear_extension_cm =
      final_post_relocation_length_cm - initial_post_relocation_length_cm,
    post_relocation_linear_extension_cm_per_year = if_else(
      last(acquisition_date) > first(acquisition_date),
      post_relocation_linear_extension_cm /
        (as.numeric(last(acquisition_date) - first(acquisition_date)) / 365.25),
      NA_real_
    ),
    .groups = "drop"
  )

growth_summary <- status_by_coral %>%
  left_join(pre_event_summary, by = "outplant_id") %>%
  left_join(pre_event_linear_extension_summary, by = "outplant_id") %>%
  left_join(post_relocation_summary, by = "outplant_id") %>%
  left_join(post_relocation_linear_extension_summary, by = "outplant_id") %>%
  arrange(outplant_id)

dir.create(output_dir, recursive = TRUE, showWarnings = FALSE)
write_csv(measurements, file.path(output_dir, "outplant_measurements.csv"))
write_csv(growth_intervals, file.path(output_dir, "outplant_growth_intervals.csv"))
write_csv(growth_summary, file.path(output_dir, "outplant_growth_summary.csv"))
write_csv(status_by_coral, file.path(output_dir, "outplant_status.csv"))

area_plot <- ggplot(
  pre_event_measurements,
  aes(
    x = acquisition_date, y = area_cm2,
    color = status_at_relocation, group = outplant_id
  )
) +
  geom_line(linewidth = 0.8) +
  geom_point(size = 2) +
  geom_vline(
    xintercept = last_confirmed_alive,
    linetype = "dashed", color = "black"
  ) +
  labs(
    title = "Pre-disturbance area measurements",
    subtitle = paste(
      "TagLab area for survivors; workbook living-tissue area for corals without TagLab exports.",
      "Several corals lack measurements through the last-confirmed-alive date."
    ),
    x = "Acquisition date",
    y = expression("Area (cm"^2*")"),
    color = "Status at relocation"
  ) +
  theme_minimal() +
  facet_wrap(vars(outplant_id), scales = "free_y")

post_relocation_plot <- ggplot(
  post_relocation_measurements,
  aes(
    x = acquisition_date,
    y = area_cm2,
    color = outplant_id,
    group = outplant_id
  )
) +
  geom_line(linewidth = 0.8) +
  geom_point(size = 2) +
  labs(
    title = "TagLab area of survivors after relocation",
    subtitle = "Do not interpret this as an isolated relocation effect; low-tide injury preceded the move.",
    x = "Acquisition date",
    y = expression("Area (cm"^2*")"),
    color = "Outplant"
  ) +
  theme_minimal() +
  facet_wrap(vars(outplant_id), scales = "free_y")

ggsave(
  file.path(output_dir, "outplant_pre_disturbance_area.png"),
  area_plot, width = 8, height = 5, dpi = 300
)
ggsave(
  file.path(output_dir, "outplant_survivor_post_relocation_area.png"),
  post_relocation_plot, width = 8, height = 5, dpi = 300
)

message(
  "Status at relocation: ",
  sum(status_by_coral$status_at_relocation == "survived"), " survived; ",
  sum(status_by_coral$status_at_relocation == "appeared_dead"),
  " appeared dead on ", relocation_date, "."
)
message(
  "The low-tide disturbance date is not specified; the last confirmed-alive ",
  "date is ", last_confirmed_alive, "."
)
print(growth_summary, n = Inf)
message("Analysis outputs written to ", normalizePath(output_dir))
