library(tidyverse)

taglab_data <- read_csv("data/taglab_data.csv")

# Sum measured area across photos explicitly linked as the same genet in Notes.
# The class exclusions come from taglab_projects/coral_dictionary.json.
excluded_genet_classes <- c(
  "SRAD", "SSID", "SIDE", "SIST", "RSID", "FFRA",
  "PDIG", "PAST", "PDIV", "PFUR", "PORI", "PPOR", "RPOR"
)

if (!"notes" %in% names(taglab_data)) {
  stop("The Excel master needs a `notes` column for same-genet links.")
}

genet_photo_rows <- taglab_data %>%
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
    !is.na(area_cm2), area_cm2 > 0,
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

# Make one record per photo-colony first. This collapses multiple annotation
# rows for the same colony in one image without merging across images.
photo_colonies <- taglab_data %>%
  filter(!is.na(class), class != "Empty") %>%
  mutate(colony_id_key = as.character(colony_id)) %>%
  group_by(bay, taglab_project, photo_filename, class, colony_id_key) %>%
  summarise(
    area_cm2 = if (all(is.na(area_cm2))) NA_real_ else sum(as.numeric(area_cm2), na.rm = TRUE),
    substrate_values = {
      values <- sort(unique(as.character(substrate[!is.na(substrate) & nzchar(as.character(substrate))])))
      str_c(values, collapse = ";")
    },
    substrate = {
      values <- sort(unique(as.character(substrate[!is.na(substrate) & nzchar(as.character(substrate))])))
      if (length(values) == 1) values[[1]] else NA_character_
    },
    lat = first(lat[!is.na(lat)], default = NA_real_),
    lon = first(lon[!is.na(lon)], default = NA_real_),
    notes = str_c(sort(unique(as.character(notes[!is.na(notes) & nzchar(as.character(notes))]))), collapse = " | "),
    .groups = "drop"
  )

genet_membership <- genet_photo_rows %>%
  mutate(colony_id_key = as.character(colony_id)) %>%
  select(bay, taglab_project, photo_filename, class, colony_id_key, genet_id) %>%
  distinct()

photo_colonies <- photo_colonies %>%
  left_join(
    genet_membership,
    by = c("bay", "taglab_project", "photo_filename", "class", "colony_id_key"),
    relationship = "many-to-one"
  )

# A genet must have one substrate assignment to be used in the substrate test.
# Keep conflicting/missing substrate values for review rather than guessing.
genet_metadata <- photo_colonies %>%
  filter(!is.na(genet_id)) %>%
  group_by(genet_id) %>%
  summarise(
    substrate_values = str_c(
      sort(unique(unlist(str_split(substrate_values[nzchar(substrate_values)], ";")))),
      collapse = ";"
    ),
    substrate = {
      values <- unique(unlist(str_split(substrate_values[nzchar(substrate_values)], ";")))
      values <- values[nzchar(values)]
      if (length(values) == 1) values[[1]] else NA_character_
    },
    lat = if (all(is.na(lat))) NA_real_ else mean(lat, na.rm = TRUE),
    lon = if (all(is.na(lon))) NA_real_ else mean(lon, na.rm = TRUE),
    .groups = "drop"
  )

permanova_genets <- genet_area_summary %>%
  left_join(genet_metadata, by = "genet_id", relationship = "one-to-one") %>%
  transmute(
    analysis_id = genet_id,
    record_type = "summed_genet",
    bay, taglab_project, class, substrate, substrate_values,
    area_cm2 = area_sum_cm2,
    photo_count,
    photos,
    notes,
    lat,
    lon
  )

# Classes excluded from cross-photo genet merging remain one record per
# photo-colony. Also retain eligible observations that could not be assigned
# a genet because they lacked a usable area or photo number.
permanova_single_photos <- photo_colonies %>%
  filter(is.na(genet_id)) %>%
  mutate(
    analysis_id = paste(
      "photo", bay, taglab_project, photo_filename, class, colony_id_key,
      sep = "::"
    ),
    record_type = if_else(
      class %in% excluded_genet_classes,
      "not_cross_photo_merged",
      "no_genet_assignment"
    ),
    photo_count = 1L,
    photos = photo_filename
  ) %>%
  select(
    analysis_id, record_type, bay, taglab_project, class, substrate,
    substrate_values, area_cm2, photo_count, photos, notes, lat, lon
  )

permanova_colonies <- bind_rows(permanova_genets, permanova_single_photos)

# One-hot species columns: one 1 per colony in its species column, 0 elsewhere.
species_matrix <- permanova_colonies %>%
  distinct(analysis_id, class) %>%
  mutate(present = 1L) %>%
  pivot_wider(names_from = class, values_from = present, values_fill = 0)

permanova_species_matrix <- permanova_colonies %>%
  filter(!is.na(substrate), nzchar(substrate)) %>%
  select(
    analysis_id, bay, taglab_project, substrate, area_cm2,
    photo_count, lat, lon, record_type
  ) %>%
  left_join(species_matrix, by = "analysis_id", relationship = "one-to-one")

write_csv(permanova_colonies, "data/permanova_colony_rows.csv", na = "")
write_csv(permanova_species_matrix, "data/permanova_species_matrix.csv", na = "")
write_csv(
  permanova_colonies %>% filter(is.na(substrate) | !nzchar(substrate)),
  "data/permanova_substrate_review.csv",
  na = ""
)
