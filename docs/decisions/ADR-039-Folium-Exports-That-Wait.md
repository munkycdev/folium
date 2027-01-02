# ADR 039 · Exports that wait, and the export in the installed app

**2 January 2027** · Under ADR 001, 003, 004, 023, 026, 028 and 038
**Status** · A design, before any code. **The right to write belongs to Dave**: nothing of the second part is built before Dave has answered.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. An export is a new file. It replaces nothing, and Folium never removes one.

## What Dave can do after this step

1. Ask for an export while the drive is away. Folium keeps the order, finishes the picture from the original when that is back, and makes the file, also after a restart.
2. Export in the installed Folium, which until now writes nothing that another program can see.

## Part one: an order that waits

1. **When.** If the original is away, the dialog offers *Export when the original is back* beside *Cancel*. Everything else about the dialog stays as in ADR 026.
2. **What is kept.** The order names one saved version, which never changes, and the place where the file goes. Later work on the photo makes other versions and leaves the order as it is. It is in the catalog (`export_orders`), because it cannot be made again.
3. **When it is carried out.** While Folium runs, or after its next start: one at a time, when Edit is closed, before versions that only the Catalog waits for. The original has to have the content that the edit belongs to. Another file under its name is not enough, and the order goes on waiting.
4. **Exactly one file, also after a crash.** The name is stored with the order before the file is made. After a restart a file of that name is read and compared with what it should be. If it is equal, the order is done. If it is not, that file stays as it is, and the next one gets another name. Nothing that is there is ever replaced.
5. **What the person sees.** Under *Versions*, the row of the version says *Waiting to export*, and its menu has *Don't export*. When the file is there, a message says so. Without an open window nothing says so, and the row then says *Exported* with the name until the next start.
6. **When it cannot be done** (the folder is gone, the disk is full, the picture cannot be made), the order stays, the row says why, and Folium tries again at the next start or when somebody asks. It never changes to another folder by itself.

## Part two: the installed app

7. **The app itself keeps its three rights and can write nowhere else.** A service of its own makes the files, with two rights: the sandbox and the folder Downloads (`com.apple.security.files.downloads.read-write`). macOS then stops it from writing anywhere else, whatever Folium does wrong. It has no network and no right to open what the person picks.
8. **The service is the one that exists for developing, a second time**: it starts one small program and hands over its two pipes. The program holds `folium-export`, which is kept by its checksum already, and nothing else. It is told a name and the bytes of a JPEG and answers with the name and the checksum that it has read back. It cannot be asked to open, list, replace, rename or remove anything.
9. **The place** is `Downloads/Folium`, which the program makes if it is not there. If a file or a link of that name is there, nothing is written and the page says so.
10. **The photos.** If the folder that Folium shows is Downloads or lies around it or in it, the export is off and says why. Otherwise an export would appear among the photos as a new one, and the service could write beside them.
11. **Which builds.** The entitlements of each program are compared by the guard, as now. The guard learns the two rights of the new service and the source of the program, and nothing that exists gets more.

## Not in this step

A folder of the person's own choice in the installed app, which would need a right to write to whatever is picked. Smaller sizes, other formats, several photos at once, and an export to another drive.

## To try first, on a Mac, with made up pictures

- Whether a program that the service starts inherits the right to Downloads, and whether macOS asks the person the first time.
- What the service sees of Downloads besides its own folder. It is read as well, so the program must never list it.

## Asked of Dave

*Let the installed Folium save exports as new files: try first, or from now on?* (2 January 2027, on a card). Recommended: try it with made up photos first.
