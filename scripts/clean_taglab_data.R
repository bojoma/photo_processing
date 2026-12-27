library(tidyverse)
library(janitor)

raw <- read_csv("data/master_taglab_data.csv")

d <- raw %>%
  mutate(
    bay = sub("/.*$", "", project_folder),
    taglab_project = sub("^.*/", "", project_folder)) %>% 
  select(-project_folder) %>% 
  select(bay, taglab_project, everything())
  
