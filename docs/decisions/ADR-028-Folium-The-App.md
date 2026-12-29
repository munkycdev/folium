# ADR 028 · The app that reads Dave's photos

**28 December 2026** · Under ADR 001, 002, 006, 009, 011, 012 and 024
**Status** · Dave chose on 28 December 2026, 7:54 PM Pacific, that the app to double-click opens "My own photos, read only", over one that shows made up photos first. Draft, not built. Dave is asked again before it opens real photos.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy.

## What it is for

Folium has a window, an engine and Edit, but started normally it shows a made up Mac and forgets everything. A first look (ADR 024) opens at most 500 copies and starts new each time. This is the first Folium that somebody can use: it opens from the Dock, shows the photos of a folder or drive that Dave picks, and keeps stars, flags, keywords, albums and edits for good. It copies and moves nothing.

## Defaults

1. **macOS lets the app read and nothing else.** It runs in Apple's App Sandbox. Its rights are: files that the person picked, *read-only*; to remember that pick; and the network for the map (ADR 025). No fault in Folium can then change, move or remove a photo, also not through a library that it uses. The guard compares the list of rights with the one that is written down here.
2. **Folium asks macOS whether it could write before it opens a folder**, and each time the folder comes back. If macOS would allow it, Folium does not open the folder, and says so. So a build without its sandbox opens no real photo.
3. **One folder.** It can be a folder on this Mac or a whole drive. It is picked once in macOS' own dialog and found again at each start. It is known by the identity of its volume and its own, and not by its path. If the drive is away, the photos stay in view as they do today. Something else in its place is not opened.
4. **It plays the archive drive with its lock on**, as the image of a first look does, so that the code that lists, reads and shows is the code that ran on real files already. The reader gets a second way in beside the image. It lists folder by folder, in order and without holding everything in memory, because a drive can hold hundreds of thousands of files. The limit of 500 files stays for the image only.
5. **What is left out, and counted where the person can see it:** hidden files, links, other volumes inside the folder, packages such as a Photos library, and files whose content is only in a cloud, because reading one would download it.
6. **The catalog lives in the app's own place** (`~/Library/Containers/…/Application Support/Folium`), with the finished edits beside it. An update takes over the catalog that is there. Before it changes its form, it makes a recovery point.
7. **No word says that a photo is safe.** Nothing is archived here. The words of the first look stay, without *copies* and *trial*: a line says *Folium only reads this folder. It is no backup.*
8. **Not in this version:** import, cards, sources, the archive with its moves, and export. Export needs a right to write to a folder that is picked, and macOS gives that right for every folder that is picked, also for that of the photos.
9. **Each file is read in full once**, because Folium knows a file by its content. The smallest come first, and pictures appear as they are read. It goes on after a restart. A drive with 1 TB takes about two hours on a fast disk and up to a day on a slow one.
10. **Folium looks again** when it starts, when the drive comes back, and when somebody asks for it. A file that is gone stays in the catalog with its stars and is shown as not available. A file that was moved is found by its content.
11. **A file with other content under the same path** is a new version of the same photo, and takes over the stars, flag, keywords and albums. Other programs write into a JPEG or DNG whenever somebody rates it there.
12. **One command makes the app and puts it into `~/Applications`:** `python3 -B tools/app.py --install`. It is signed for this Mac only (*ad hoc*), and is given to nobody. An app of another maker with that name is not replaced.

## Open, and being tried on a Mac

- Whether the program that develops photos works from inside the App Sandbox. Its own sandbox (`sandbox-exec`) probably cannot start there. The choices are a service of its own with no rights at all (XPC), or a child that inherits the app's rights, which could then read the folder and go online.
- Whether macOS finds the picked folder again after the app was built and signed anew.
- Whether asking (`faccessat` with `W_OK`) gives the sandbox's answer.

## What is proven first

- A made up folder on a Mac: 14 ways to change it are tried from inside the app's own sandbox and fail, and work outside of it. Bytes, dates and attributes are the same afterwards.
- The reader with 200,000 made up files: time and memory of a look, and that it ends in order.
- The drive leaves in the middle, comes back under another path, or another drive comes in its place.
- Stars, an album and an edit are still there after quitting, after an update, and after the folder was away.

## What Dave decides

- Which folder, and when. That is a separate yes, once it has passed on made up files.
