const substrateFilter = document.querySelector("#substrate-filter");
const gallery = document.querySelector("#gallery");
const resultCount = document.querySelector("#result-count");
const emptyState = document.querySelector("#empty-state");
const loadError = document.querySelector("#load-error");
const photoDialog = document.querySelector("#photo-dialog");
const dialogImage = document.querySelector("#dialog-image");
const dialogTitle = document.querySelector("#dialog-title");
const dialogProject = document.querySelector("#dialog-project");
const dialogClasses = document.querySelector("#dialog-classes");
const dialogSubstrates = document.querySelector("#dialog-substrates");
const UNRECORDED = "__unrecorded__";

let photos = [];

function createTag(text) {
  const tag = document.createElement("span");
  tag.className = "tag";
  tag.textContent = text;
  return tag;
}

function showPhoto(photo) {
  dialogImage.src = photo.src;
  dialogImage.alt = photo.filename;
  dialogTitle.textContent = photo.filename;
  dialogProject.textContent = `Survey: ${photo.project}`;
  dialogClasses.textContent = `Annotated classes: ${photo.classes.join(", ") || "None listed"}`;
  dialogSubstrates.textContent = `Substrate / note: ${photo.substrates.length ? photo.substrates.join(", ") : "Unrecorded"}`;
  photoDialog.showModal();
}

function renderGallery() {
  const selectedSubstrate = substrateFilter.value;
  const visiblePhotos = photos.filter((photo) => {
    if (selectedSubstrate === "") return true;
    if (selectedSubstrate === UNRECORDED) return photo.hasUnrecordedSubstrate;
    return photo.substrates.includes(selectedSubstrate);
  });

  gallery.replaceChildren();
  for (const photo of visiblePhotos) {
    const card = document.createElement("article");
    card.className = "photo-card";

    const openButton = document.createElement("button");
    openButton.type = "button";
    openButton.setAttribute("aria-label", `Open ${photo.filename}`);

    const image = document.createElement("img");
    image.src = photo.src;
    image.alt = photo.filename;
    image.loading = "lazy";
    image.decoding = "async";
    openButton.append(image);
    openButton.addEventListener("click", () => showPhoto(photo));

    const caption = document.createElement("div");
    caption.className = "photo-caption";
    const title = document.createElement("h2");
    title.textContent = photo.filename;
    const project = document.createElement("p");
    project.className = "project-name";
    project.textContent = photo.project;
    const tags = document.createElement("div");
    tags.className = "tags";
    for (const className of photo.classes) tags.append(createTag(className));
    for (const substrate of photo.substrates) tags.append(createTag(`Substrate ${substrate}`));
    if (photo.hasUnrecordedSubstrate) tags.append(createTag("Substrate unrecorded"));

    caption.append(title, project, tags);
    card.append(openButton, caption);
    gallery.append(card);
  }

  resultCount.textContent = `${visiblePhotos.length} of ${photos.length} photos`;
  emptyState.hidden = visiblePhotos.length > 0;
}

function populateSubstrateFilter() {
  const values = [...new Set(photos.flatMap((photo) => photo.substrates))].sort((a, b) => a.localeCompare(b));
  for (const value of values) {
    const option = document.createElement("option");
    option.value = value;
    option.textContent = value;
    substrateFilter.append(option);
  }
  if (photos.some((photo) => photo.hasUnrecordedSubstrate)) {
    const option = document.createElement("option");
    option.value = UNRECORDED;
    option.textContent = "Unrecorded";
    substrateFilter.append(option);
  }
  substrateFilter.disabled = false;
}

async function loadPhotos() {
  try {
    const response = await fetch("photos.json");
    if (!response.ok) throw new Error(`Could not load photos.json (${response.status})`);
    photos = await response.json();
    populateSubstrateFilter();
    renderGallery();
  } catch (error) {
    console.error(error);
    resultCount.textContent = "Photo list unavailable";
    loadError.hidden = false;
  }
}

substrateFilter.addEventListener("change", renderGallery);
document.querySelector(".dialog-close").addEventListener("click", () => photoDialog.close());
photoDialog.addEventListener("click", (event) => {
  if (event.target === photoDialog) photoDialog.close();
});

loadPhotos();
