# ADR 037 · Presets of one's own

**2 January 2027** · Under ADR 003, 023, 035 and 036. Everything in those stands unless this says otherwise.
**Status** · Challenged by a separate Claude before its code, and corrected (*Challenged*, below).

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. A preset holds numbers and a name, and no photo.

## What Dave can do after this step

Keep the light and the color of a photo under a name, and give them to any other photo with one click. Own presets stand below the five of the mockup, with a small picture of what they do to the open photo. They can be changed, renamed and put away.

## What is stored

1. **Two tables, `presets` and `preset_states`**, and only rows that are added, as everywhere in Edit (ADR 023). A preset has a number for good. Each row of its states says its name, the format and the text of its values, and whether it is put away. The latest row counts, and a row that repeats earlier values names the row that had them first.
2. **The values are those of ADR 035**, in the same text with the same formats. What a preset leaves alone is not in it: crop, turns, angle, sharpening, noise and masks are taken out before it is stored. **Exposure, and temperature with tint, are two switches when a preset is saved**, because they are often a correction of one photo. Both are on at first, as in the five. A preset without them leaves those of the photo as they are. The row says so in a second line, and its small picture has those of the photo.
3. **Applying a preset copies its values into the photo.** A photo does not remember the preset. So changing or putting away a preset changes no photo and no version.
4. A preset of a newer Folium is shown by name and cannot be applied or changed. Recovery points contain the table (ADR 009).
5. A name has 1 to 80 characters. Two presets that are shown cannot have the same name, whatever the case of the letters, also not the name of one of the five. If a preset comes back and its name is taken by then, it gets a number.

## The page

6. A plus sign beside the title *Presets* is *Save preset…*. There it moves nothing that the mockup shows. It asks for a name, has the two switches, and says that crop, sharpening, noise and masks stay with the photo. It is off while light and color are as shot, because that preset exists, and while no photo is ready. A preset that would have nothing left without what its switches leave out is not saved, because it would only take light and color away.
7. A row works like those of the five: a click applies it in one step of *Undo*, and it is marked while the photo has exactly its light and color, also if another preset does the same.
8. Each own preset has a menu like that of a version: *Update to current settings*, *Go back to previous settings*, *Rename…*, *Put away*. Going back can be repeated until the first settings are there. The first is off while the photo has its light and color, or nothing that the preset could keep. After an update, going back and *Put away* the message at the bottom offers *Undo*, which takes back exactly that and no name that was given meanwhile. Below the list stands how many are put away, as a menu that brings each back.
9. They stand in the order in which they were made. More than five scroll in a place of their own, so that *Versions* and *Save version* stay near. A new one is brought into sight.
10. Their small pictures are made after everything else on the page, one by one, and only when nothing moves. They have the noise reduction of the photo, because the engine would otherwise begin anew each time. One that cannot be made leaves its place empty until another photo is open, and the photo stays open.

## What Dave did not specify

Dave asked for presets of one's own and has not seen these choices yet. None touches a photo.

| What Folium does | What it costs to change later |
| --- | --- |
| A preset keeps all of light and color, also what is at zero, and so replaces everything that the other photo had there | Small for new presets. For old ones nobody knows later what was meant to stay |
| Sharpening and noise stay with the photo, because they belong to one camera and one ISO | Small. Old presets would go on without them |
| The two switches are decided when a preset is saved. An update does not change them | Small |
| A photo does not remember its preset, so an update reaches no photo that has it already | Photos that have it by then stay unknown |
| A preset can be put away and never removed | Small |
| The five of the mockup cannot be changed or put away | Small |
| Command-Z on the page of Edit takes back steps of the photo only. That of a preset is in its message, in its menu, and in the Catalog | Small |
| Settings that were left by going back are reached only by *Undo*, although they stay stored | Small |

## Not in this step

- Presets with other parts of light and color than these two switches say, or with sharpening or masks.
- Giving a preset to many photos at once, copying all adjustments from photo to photo, and presets as files. None was asked for.
- Recipes of Fujifilm. What the camera recorded is shown where Folium knows it (ADR 003).

## Challenged

A separate Claude read the first draft against the code and found eight points, all in the text above now. One click could have emptied a preset on an untouched photo. The way back after a change existed only for five seconds. *Undo* would have taken back a new name as well, or got stuck on one that was taken. The small pictures were kept by their place in the list and would have shown those of a neighbor. And one preset that cannot be drawn would have closed Edit for every photo.

## At the end

Two separate Claudes read the finished code. A third one looked at the repairs. What they found is repaired: two updates that were taken back one after the other led to the wrong settings, *Undo* of a preset jumped to another photo, a small picture that was interrupted stayed empty until the next start, a preset could still be saved with nothing in it, and a small picture showed another brightness than the click made.
