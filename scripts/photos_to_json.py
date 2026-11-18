import os
import json

# 1. Define the BAY directory (The script will process ALL subfolders inside this)
# Change "water" to "nathaniel", "otter", etc., depending on which bay you are doing.
BAY_DIRECTORY = "/Users/margofarley/Desktop/thesis/hurricane_hole/surveys/camera_offloads/princess/"

# 2. Path to your existing dictionary file (UPDATE THIS IF MOVED)
DICT_PATH = "/Users/margofarley/Desktop/thesis/hurricane_hole/surveys/photo_processing/taglab_projects/coral_dictionary.json"

print("Loading labels from dictionary...")

# Load the dictionary and convert it to the format TagLab projects expect
try:
    with open(DICT_PATH, 'r', encoding='utf-8') as f:
        dict_data = json.load(f)
    
    project_labels = {}
    for label in dict_data.get("Labels", []):
        name = label.get("name")
        if name:
            project_labels[name] = {
                "id": name,
                "name": name,
                "description": label.get("description"),
                "fill": label.get("fill", [127, 127, 127]),
                "border": [200, 200, 200], 
                "visible": True
            }
    print(f"  ✅ Loaded {len(project_labels)} classes.")
except Exception as e:
    print(f"  ⚠️ Could not load dictionary: {e}")
    print("  Falling back to basic labels.")
    project_labels = {
        "Empty": {"id": "Empty", "name": "Empty", "description": None, "fill": [127,127,127], "border": [200,200,200], "visible": True},
        "UNK": {"id": "UNK", "name": "UNK", "description": None, "fill": [255,0,255], "border": [200,200,200], "visible": True}
    }

print(f"\nScanning bay directory: {BAY_DIRECTORY}\n")

# Check if the bay directory exists
if not os.path.exists(BAY_DIRECTORY):
    print(f"⚠️ Bay directory not found. Please check the BAY_DIRECTORY path in the script.")
else:
    # 3. Iterate through every subfolder (camera/day) inside the bay
    for folder_name in sorted(os.listdir(BAY_DIRECTORY)):
        folder_path = os.path.join(BAY_DIRECTORY, folder_name)
        
        # Only process directories
        if os.path.isdir(folder_path):
            # Check if there are JPGs to avoid making empty JSONs
            jpgs = [f for f in os.listdir(folder_path) if f.lower().endswith(('.jpg', '.jpeg'))]
            
            if not jpgs:
                print(f"  ⏭️ Skipping {folder_name} (No JPGs found)")
                continue

            print(f"  📂 Processing: {folder_name} ({len(jpgs)} photos)")
            
            json_filename = f"{folder_name}.json"
            json_filepath = f"/Users/margofarley/Desktop/thesis/hurricane_hole/surveys/photo_processing/taglab_projects/princess/{json_filename}"
            
            images_list = []
            
            # Find and sort all JPG images in the subfolder
            for file in sorted(jpgs): 
                abs_img_path = os.path.abspath(os.path.join(folder_path, file))
                img_name = os.path.splitext(file)[0]
                
                img_obj = {
                    "rect": [0.0, 0.0, 0.0, 0.0],
                    "map_px_to_mm_factor": "1",
                    "width": 4000,
                    "height": 3000,
                    "annotations": {"regions": [], "points": []},
                    "layers": [],
                    "channels": [{"filename": abs_img_path, "type": "RGB"}],
                    "id": "P4AD0883", 
                    "name": img_name,
                    "workspace": [],
                    "export_dataset_area": [],
                    "acquisition_date": "2026-11-07",
                    "georef_filename": "",
                    "metadata": {},
                    "sampling_areas": [],
                    "grid": None
                }
                images_list.append(img_obj)

            # Build the main project JSON
            project_data = {
                "filename": json_filepath,
                "working_area": None,
                "dictionary_name": "coral_dictionary",
                "dictionary_description": "Custom dictionary for Hurricane Hole surveys",
                "labels": project_labels, 
                "images": images_list,
                "spatial_reference_system": None,
                "metadata": {}
            }

            # Save the JSON file (Overwrites if it already exists)
            with open(json_filepath, 'w', encoding='utf-8') as f:
                json.dump(project_data, f, indent=2)

    print("\n✅ Done! All camera/day folders in the bay now have fresh TagLab JSONs.")