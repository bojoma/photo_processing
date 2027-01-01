library(tidyverse)
library(janitor)
library(readxl)
library(openxlsx)


raw <- read_excel("data/master_taglab_data_copy.xlsx")

# to join re-exported taglab project coords to the master excel
coordinate_exports <- bind_rows(
  read_csv("taglab_projects/nathaniel/nb_red_3-31-26/nb_red_3-31-26_export.csv", show_col_types = FALSE),
  read_csv("taglab_projects/nathaniel/nb_red_2-4-26/nb_red_2-4-26_export.csv", show_col_types = FALSE),
  read_csv("taglab_projects/nathaniel/nb_star_2-6-26/nb_star_2-6-26_export.csv", show_col_types = FALSE),
  read_csv("taglab_projects/nathaniel/nb_yellow_2-5-26/nb_yellow_2-5-26_export.csv", show_col_types = FALSE),
  read_csv("taglab_projects/nathaniel/nb_yellow_2-6-26/nb_yellow_2-6-26_export.csv", show_col_types = FALSE),
  read_csv("taglab_projects/otter/oc_red_4-28-26/oc_red_4-28-26_export.csv", show_col_types = FALSE),
  read_csv("taglab_projects/otter/oc_yellow_4-28-26/oc_yellow_4-28-26_export.csv", show_col_types = FALSE)
) %>%
  select(project_folder, photo_filename, lat_csv = lat, lon_csv = lon) %>%
  distinct(project_folder, photo_filename, .keep_all = TRUE)

master_taglab_data <- read_excel("data/master_taglab_data_copy.xlsx") %>%
  left_join(
    coordinate_exports,
    by = c("project_folder", "photo_filename")
  ) %>%
  mutate(
    lat = coalesce(lat_csv, lat),
    lon = coalesce(lon_csv, lon)
  ) %>%
  select(-lat_csv, -lon_csv)

source_path <- "data/master_taglab_data.xlsx"
output_path <- "data/master_taglab_data_copy.xlsx"
sheet_name <- "master_taglab_data"

# Get the column positions from the original Excel sheet
excel_columns <- names(read_excel(source_path, sheet = sheet_name))

wb <- loadWorkbook(source_path)

writeData(
  wb, sheet_name, master_taglab_data$lat,
  startCol = match("lat", excel_columns),
  startRow = 2, colNames = FALSE
)

writeData(
  wb, sheet_name, master_taglab_data$lon,
  startCol = match("lon", excel_columns),
  startRow = 2, colNames = FALSE
)

saveWorkbook(wb, output_path, overwrite = TRUE)

taglab_data <- raw %>%
  mutate(
    bay = sub("/.*$", "", project_folder),
    taglab_project = sub("^.*/", "", project_folder)) %>% 
  select(-project_folder) %>% 
  select(bay, taglab_project, everything())

sum(is.na(master_taglab_data$lat) | is.na(master_taglab_data$lon))
missing_coords <- master_taglab_data %>%
  filter(is.na(lat) | is.na(lon))
missing_coords %>%
  distinct(bay, taglab_project)

write_csv(master_taglab_data,"data/master_taglab_data.csv")

# to find duplicated coral images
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

# Sum measured area across photos explicitly linked as the same genet in Notes.
# The class exclusions come from taglab_projects/coral_dictionary.json.
excluded_genet_classes <- c(
  "SRAD", "SSID", "SIDE", "SIST", "RSID", "FFRA",
  "PDIG", "PAST", "PDIV", "PFUR", "PORI", "PPOR", "RPOR"
)

if (!"notes" %in% names(master_taglab_data)) {
  stop("The Excel master needs a `notes` column for same-genet links.")
}

genet_photo_rows <- master_taglab_data %>%
  mutate(
    class = as.character(class),
    colony_id = as.character(colony_id),
    area_cm2 = as.numeric(area_cm2),
    photo_number = parse_number(photo_filename),
    note_text = str_to_lower(coalesce(as.character(notes), ""))
  ) %>%
  filter(
    !is.na(class),
    class != "Empty",
    !class %in% excluded_genet_classes,
    !is.na(area_cm2), area_cm2 >= 0,
    !is.na(photo_number)
  ) %>%
  group_by(bay, taglab_project, class, colony_id, photo_filename, photo_number) %>%
  summarise(
    area_cm2 = sum(area_cm2, na.rm = TRUE),
    notes = str_c(sort(unique(note_text[nzchar(note_text)])), collapse = " | "),
    .groups = "drop"
  ) %>%
  group_by(bay, taglab_project, class, colony_id) %>%
  group_modify(~ {
    photo_rows <- arrange(.x, photo_number, photo_filename)
    note_text <- photo_rows$notes
    links_previous <- str_detect(note_text, "same genet.*prev")
    links_following <- str_detect(note_text, "same genet.*(following|next)")
    # These notes mark a boundary even when the previous photo says it links
    # forward to this one. Treat the uncertain "separate genet?" note as a
    # boundary too, so it is not merged without an explicit same-genet link.
    starts_new_genet <- str_detect(note_text, "(different|new|separate) genet")

    genet_sequence <- integer(nrow(photo_rows))
    if (nrow(photo_rows) > 0) {
      genet_sequence[1] <- 1L
      if (nrow(photo_rows) > 1) {
        for (i in 2:nrow(photo_rows)) {
          linked_to_previous <- links_previous[i] || links_following[i - 1]
          if (linked_to_previous && !starts_new_genet[i]) {
            genet_sequence[i] <- genet_sequence[i - 1]
          } else {
            genet_sequence[i] <- genet_sequence[i - 1] + 1L
          }
        }
      }
    }

    mutate(photo_rows, genet_sequence = genet_sequence)
  }) %>%
  ungroup() %>%
  mutate(
    genet_id = paste(bay, taglab_project, class, colony_id, genet_sequence, sep = "::")
  )

genet_area_summary <- genet_photo_rows %>%
  group_by(genet_id, bay, taglab_project, class, colony_id) %>%
  summarise(
    colony_count = 1L,
    photo_count = n_distinct(photo_filename),
    area_sum_cm2 = sum(area_cm2, na.rm = TRUE),
    photos = str_c(photo_filename[order(photo_number)], collapse = ", "),
    notes = str_c(sort(unique(notes[nzchar(notes)])), collapse = " | "),
    .groups = "drop"
  ) %>%
  mutate(multi_photo_genet = photo_count > 1) %>%
  arrange(bay, taglab_project, class, genet_id)

write_csv(genet_area_summary, "data/genet_area_summary.csv", na = "")
write_csv(genet_photo_rows, "data/genet_area_by_photo.csv", na = "")
