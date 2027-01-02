# ADR 037 · Presets of one's own

**2 January 2027** · Under ADR 003, 023, 035 and 036. Everything in those stands unless this says otherwise.
**Status** · A design. No code yet.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. A preset holds numbers and a name, and no photo.

## What Dave can do after this step

Keep the light and the color of a photo under a name, and give them to any other photo with one click. Own presets stand below the five of the mockup, with a small picture of what they do to the open photo. They can be changed, renamed and put away.

## What is stored

1. **A table `presets`**, and only rows that are added, as everywhere in Edit (ADR 023). Each row is a state of one preset: its number, its name, the format and the text of its values, and whether it is put away. The latest row of a number counts. So a preset that was changed by mistake can be brought back.
2. **The values are those of ADR 035**, in the same text with the same formats. What a preset leaves alone is not in it: crop, turns, angle, sharpening, noise and masks are taken out before it is stored.
3. **Applying a preset copies its values into the photo.** A photo does not remember the preset. So changing or putting away a preset changes no photo and no version.
4. A preset of a newer Folium is shown by name and cannot be applied or changed. Recovery points contain the table (ADR 009).
5. A name has 1 to 80 characters. Two presets that are shown cannot have the same name, whatever the case of the letters, also not the name of one of the five.

## The page

6. Below the presets comes *Save preset…*. It asks for a name. It is off while light and color are as shot, because that preset exists.
7. A row works like those of the five: a click applies it in one step of *Undo*, and it is marked while the photo has exactly its light and color.
8. Each own preset has a menu like that of a version: *Change to what is set now*, *Rename…*, *Put away*. The first is off while nothing but that preset is set. After *Change* and *Put away* the message at the bottom offers *Undo*.
9. They stand in the order in which they were made.
10. Their small pictures are made after everything else on the page, one by one, and only when nothing moves.

## Not in this step

- Presets with only a part of light and color, or with sharpening or masks.
- Giving a preset to many photos at once, copying all adjustments from photo to photo, and presets as files. None was asked for.
- Recipes of Fujifilm. What the camera recorded is shown where Folium knows it (ADR 003).
