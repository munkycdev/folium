# Folium · What we are building

Find a photograph by what you remember about it. Know which files exist and where. Finish a photograph without damaging the original. Publish exactly the interpretation you chose.

The initial photographer uses a MacBook Air, makes large Fujifilm X-T5 files, and has roughly 4.5 TB of mixed media from many devices. OneDrive, Apple Photos and Google Photos still receive new pictures. The designated removable drive is the single consolidation destination. Its inventory may be incomplete. Historical Apple Photos gaps are expected. Never assume that the drive or any service contains everything.

## First experience

1. Offer **Start a catalog** or **Restore Folium**. Introduce the archive, its verified identity and available space. Keep an accessible read-only browsing path when it is unplugged.
2. Inventory accessible sources. Show source scope and freshness separately from verified archive copies and offline readiness. Let the grid become useful before indexing, classification or full verification finishes.
3. A camera card always prompts. Import new, choose specific items or leave it alone. After explicit approval automate the work. Highlight interrupted transfers and gaps without turning an ordinary session into a queue-management exercise.
4. Starting a new session must preserve selections that the user explicitly saved, recovery state, album rules and edit versions. Never restore a stale grant to read a camera card.

## Native Mac interface

Use SwiftUI with AppKit where needed for a macOS 27 desktop. The dark visual references are interactive studies. Recreate their behaviours using native components. Treat placeholder metadata and imagery as sample material.

| Area | User experience |
| --- | --- |
| Window | Compact far-left rail for Catalog, Explore, Edit and Shared. Secondary navigation sits immediately beside it. Keep selection, filters and position across navigation. Support history, keyboard access and a resizable inspector. |
| Catalog | Uniform grid, adaptive grid and list. One entry per capture, separate file evidence in the inspector. Collect across screens in the Lightbox. Compare before committing picks. |
| Explore | Explore by place, time, people and pets, trips, subjects, colour, seasons, time of day, cameras and lenses. Combine filters and save them as rules. Retain an explicit route to items without GPS. |
| Edit | Overlapping circles identify the module. Keep the Fuji JPEG handy for comparison, enable RAW development, local masks, versions and deferred full-resolution exports. |
| Shared | Present the approved edition, outstanding changes and audience. Preview on a phone. Keep suggestions and unpublished edits private. |

Use the aperture with one copper blade indicating the active module. Retain an independent selection indicator and accessible names. Use system typography and controls. The reference colours include a charcoal canvas `#181A19`, dark green sidebar `#1C2420`, ivory text `#F3F0E8`, sage `#8FB49A` and copper `#D18B54`. Keyboard examples include Space for Quick Look, B for Lightbox and P for pick. Avoid destructive shortcuts. Use accessible descriptions, semantic progress announcements, keyboard equivalents and reduced motion.

## Capture timeline · new Catalog interaction

The narrow strip between results and inspector answers “when was I busy?” It navigates the current results without changing the search or the selection. Explore → Timeline remains the larger browsing and filtering experience.

- Use capture time. Newest first is the initial Catalog view. Reverse the strip with chronological order. Other sorts hide it. Choosing Timeline explicitly restores chronological order. No surprise sorting on hover.
- In the study, each small line is a capture. Busier dates form larger, brighter groups. Copper tracks position. Days without matches take no space. One day of results switches to active hours. Recompute after a filter change. Count a confirmed RAW/JPEG pair and copies once. Keep videos discoverable.
- Hover or focus to preview representative frames, date, known places, total captures, video count and flagged count. Prefer a spread of images across the interval. Never invent a place for an unlocated photo.
- Drag to move through the grid. Mark the destination briefly, keeping the selection intact. Support arrow keys, Home, End and Escape to cancel an in-progress drag. Keep navigation usable with just the keyboard.
- **Proposed native scale-up.** At years of history, choose the finest unit that fits the available height. Start with years or months, then let a second action expand a period into months, days or hours without losing the return position. Provide a jump to an exact date and an explicit undated group. Include dates, counts and gaps in accessibility output. A long period with no images is not a period the app has necessarily finished scanning.
- For a million captures, use indexed aggregate counts for the current query, seek by capture time and stable ID, and fetch only the nearby results and sampled previews. Coalesce scrubbing updates. Cancel outdated requests. Never enumerate every visible match on the UI thread. The six-day reference deliberately uses simple in-memory data.

## The map

Use Dave’s [custom Folium map](https://cloud.maptiler.com/maps/01a2ab11-449a-746f-833a-e27dcfb4ff0a/), ID `01a2ab11-449a-746f-833a-e27dcfb4ff0a`. This replaces Backdrop and Topo. The reference uses MapLibre GL JS and the vector style at `https://api.maptiler.com/maps/01a2ab11-449a-746f-833a-e27dcfb4ff0a/style.json`. Supply credentials separately. Never commit the temporary key. Prefer a native style-compatible adapter. Keep provider attribution visible and validate the current service requirements before shipping.

The handoff starts with the offline illustration. A local browser key can be entered for the session in Explore → Places. The live reference loads MapLibre from jsDelivr and requests styles and tiles from MapTiler. Map providers see requests for the visible area. Draw album pins, previews and counts locally. Do not send private media, tags or library records to the map provider. In the product, preserve local place navigation when map service access is unavailable. Exact publication coordinates require explicit review.

## What is deliberate and what is provisional

ADR 001–011 and the latest user decisions govern over mockup shortcuts. The app is single-host initially, the engine can be tested without a window, and a guest host serves published renditions separately. Automatic backup of accessible originals does not imply unattended access to an entire provider. Never use an inferred match as proof of archive coverage.

V1 includes enthusiast editing, optional guest favourites and comments, configurable recommendations and useful offline editing. Individual pet recognition, provider automation, rendering quality and performance require evidence. Named assistance levels and their wording are proposed. Taste learning, automatic private recipe drafts, collaborative guest uploads, remote engine hosting and professional compositing tools remain later work.
