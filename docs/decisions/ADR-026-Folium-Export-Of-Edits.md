# ADR 026 · Exporting a finished edit

**27 December 2026** · Under ADR 001, 003, 004, 011 and 023
**Status** · Proposed. Nothing is built.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. An export is a new file. It replaces nothing, and Folium never removes one.

## What it is for

Folium develops a photo, keeps each finished edit in full size and shows it in the Catalog. There is no way yet to get one out: to print it, send it or post it. *Export…* makes a new JPEG of a chosen version in a folder that Dave picks.

## Defaults

1. **An export is the picture that Folium kept.** At full size its picture data is, byte for byte, that of the kept file (ADR 023, finished pictures). Nothing is developed or compressed again, so it looks exactly as the version did, whatever the engine of that day does. Only the description of the photo is put in front of it.
2. **A version that is not finished yet is finished first.** If its original is away, the export waits, says for what, and starts by itself once the original is back (ADR 004). It keeps the state that was asked for, also if the edit goes on.
3. **The folder is picked in the window of macOS**, each time, and starts at the last one. The name is that of the photo with the version: `DSCF6069 Warm.jpg`. If a file of that name is there, the new one gets a number. No file is ever replaced, and Folium says which name it took.
4. **Not every folder is allowed.** The archive drive is refused, because only the archive writer makes files there. So is the folder of a connected source, from where the export would come back as a new photo.
5. **What is written in the file.** Camera, lens, exposure, the time it was taken and the colours. **The place is left out** unless a switch in the dialog says otherwise. It would show where Dave lives to everybody who gets the file. Stars, keywords and names of people stay in Folium.
6. **Sizes.** Full size, or 2,048 pixels on the long edge for sending. Only the smaller one is compressed anew.
7. **Several at once.** From the Catalog every selected photo that shows a version can be exported in one go. Photos without one are named and left out.

## How a file is written

One new port with one request: *create a file that is not there, in this folder*. It cannot open, replace, rename or remove one, because those do not exist in its type. After writing, the file is read back and compared. One that was cut off stays where it is, is named as incomplete, and the next try takes a new name.

A row in the catalog holds the state, the folder, the name, the size and the checksum before the first byte is written, and what became of it afterwards. So an export that was interrupted is known after a restart.

## What Dave decides

- What the guard newly allows: Folium creates new files in a folder that Dave picked, and never replaces, moves or removes one.
