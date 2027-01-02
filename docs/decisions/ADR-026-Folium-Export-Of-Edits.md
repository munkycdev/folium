# ADR 026 · Exporting a finished edit

**27 December 2026** · Under ADR 001, 003, 004, 011 and 023
**Status** · The export and the way it writes are decided by Dave. The rest are defaults, listed at the end.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. An export is a new file. It replaces nothing, and Folium never removes one.

## What Dave decided

- **27 December 2026, 4:21 PM Pacific:** the export of finished edits is what comes next.
- **4:28 PM Pacific, on the question what the guard may newly allow:** Folium may create new JPEGs in a folder that Dave picks each time, for exports only. It can't replace, move or remove any file there. The archive drive and connected sources are refused.

## What it does

*Export…* makes a new JPEG of one version, in full size. It is on the page Edit, in the menu of each version there and in the inspector, and on ⇧⌘E, also in the large view.

1. **An export is the picture that Folium kept** (ADR 023, finished pictures). Its picture data is, byte for byte, that of the kept file. Nothing is developed or compressed again, so it looks exactly as the version did. Only the description in front of it is new.
2. **From the page Edit it exports what is on the page.** What is not saved yet is saved as a version first, so each export has a version to go back to. The original is a file already and is not exported. Edit cannot open a photo without its original, so there Folium says that a finished version can be exported from the Catalog.
3. **A version that is not finished is finished first**, while the dialog is open. If its original is away, the dialog says so and goes on by itself once the drive is back. If Folium knows no place at all where the original can be read, it says that instead of waiting. Closing the dialog ends the export, and nothing waits in the background. Only a file that is being written at that moment is written to its end, and Folium says so. This takes the place of ADR 004, *From an offline edit to a full-resolution export*, steps 3 to 5, until an export can wait.
4. **The folder is picked in the window of macOS**, each time. It starts at the last one, and at Pictures the first time. It hangs on the window of Folium, so a folder always belongs to the version it was picked for. Folium uses the window for opening a folder and never the one for saving a file, because that one offers to replace.
5. **The name** is that of the photo with the version: `DSCF6069 Warm.jpg`. If a file of that name is there, the new one gets a number. Signs that would lead out of the folder become a hyphen.
6. **The file says** what Folium knows of camera, lens, focal length, exposure, ISO and the time it was taken, and the colours. **It never says where**, and it has no stars, keywords, album names or names of people. Artist and Copyright, which a camera can write, are not carried over either. Everything else that the kept picture carried in its description is taken out.
7. **Folium keeps no list of exports**, but of those that wait for their original (ADR 039). It remembers only the last folder.

## Which folders are refused

A folder is accepted only if it is on the same disk as the home folder. That refuses the archive drive, every other drive, cards and network disks. After links are followed, the Library folder is refused too, where OneDrive, iCloud Drive and most other cloud programs keep their files now. So is the inside of a photo library and of 13 other kinds of folders that macOS shows as one file. **A synced folder elsewhere on this disk is accepted**, such as a Dropbox or Google Drive folder that lies in the home folder.

If a source is ever connected that is an ordinary folder on this disk, it has to be refused here as well. There is none now.

## How a file is written

The crate `folium-export` is the only code that makes a file outside of Folium's own folder. The engine reaches it through one port with two requests: *create a file that is not there* and *read it back*. Opening, replacing, renaming and removing do not exist in that port.

- The disk has to have room for the file and 1 GB more, or nothing is begun.
- The file is created only if no file has that name, written, forced to the disk, read back and compared by its checksum.
- A file that broke off or reads back differently **stays where it is**. The dialog names it, and the next try takes another name. Quitting Folium waits up to ten seconds for a file that is being written. After a crash or a power cut nobody names it. Folium cannot remove it, and does not ask to.
- If another folder took the place of the one that was picked, no picture is written into it. If that happens at the very moment when the file is made, an empty file can be left there.

**The guard** (`guard/boundaries.py`) refuses the known ways to make a file in the app and in every other crate. Named exceptions are the finished pictures and the recovery points in Folium's own folder, and tests, which make folders for themselves. The source of `folium-export` is kept by its checksum, so no change of it passes unnoticed. The guard reads source and proves nothing about what a program does.

## Left out for now

An export that waits for its original while the dialog is closed (PRODUCT.md, *deferred full-resolution exports*), a smaller size, several photos at once, a switch for the place, other formats, and exports to other drives. Each can come without changing what is above, except the last, which needs Dave's yes.

## Choices that Dave did not make

| What Folium does | What it means |
| --- | --- |
| The colours are Display P3, as in the kept picture | Some print shops and websites expect sRGB and show such a file a little paler |
| Pressing *Export…* saves the version at once | It stays if the dialog is then cancelled. Its automatic name, such as *Version 2*, is in the name of the file |
| Artist and Copyright from the camera are left out | Whoever set them in the camera does not find them in the export |
| A day that Dave typed for an undated photo is left out | It is a day and no moment. Other programs sort such a file by another date |
| The time has no time zone | It is what the clock of the camera said |
| Other drives and cards are refused | A USB stick for a print shop needs a copy by hand |
| An export is not archived | Folium does not copy it to the drive and does not count it |
| The place is always left out | Whoever wants it in the file cannot have it yet |
| The time it was taken stays in | Whoever gets the file sees when the photo was taken |
| The name of the version is in the name of the file | Whoever gets the file can read it |
| A broken file stays in the folder | Dave removes it by hand. After a crash nobody says that it is there |
| Folium does not remember exports | It cannot say later where one went |
| An export can come back | If Dave puts it into Apple Photos, Google Photos or OneDrive, Folium sees a new photo there |
| Desktop, Documents and synced folders in the home folder are accepted | If macOS or another program keeps them in a cloud, the export goes there too |

## What is not proven

The checks in the running app use a folder in memory. The real folder window was tried once by a script that is not kept, on GitHub's Mac: it hung on Folium's window, Return picked *Prints* in Pictures, and the new file lay there with its camera, lens, exposure and time, without a place. In other tries that Mac needed a minute and then opened no window, in a program without Folium as well. Folium says so since then. NOT VERIFIED: Escape in that window, and what macOS asks the first time an app writes into Desktop or Documents. The rules for folders are tested with real folders on Linux and macOS, without a second disk. Only synthetic photos were exported.
