# ADR 039 · Exports that wait, and the export in the installed app

**2 January 2027** · Under ADR 001, 003, 004, 023, 026, 028 and 038
**Status** · Part one is being built, with synthetic folders. Part two is a design: the way to do it has been tried, and **the right to write belongs to Dave**.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. An export is a new file. It replaces nothing, and Folium never removes one.

## What Dave can do after this step

1. Ask for an export while the drive is away. Folium keeps the order, finishes the picture from the original when that is back, and makes the file, also after a restart.
2. Export in the installed Folium, which until now writes nothing that another program can see.

## Part one: an order that waits

ADR 004 asks for this under *From an offline edit to a full-resolution export*. It replaces the sentence in ADR 026 that Folium keeps no list of exports: it keeps one of those that wait.

1. **When.** If the original is away, the button of the dialog is *Export when it is back…*. It asks for the folder as always.
2. **What is kept.** One saved version, which never changes, the folder, and the number that the disk gave the folder. Later work on the photo makes other versions and leaves the order as it is. It is in the catalog, because it cannot be made again. A version has one order at most.
3. **When it is carried out.** The pictures of versions are finished already whenever the original is back, Edit is closed and the original has the content that the edit belongs to. As soon as the picture of an order is there, its file is made, while Folium runs or after its next start. So an order never holds up anything else, and another file under the name of the original is not enough.
4. **One file, also after a crash.** The name and the checksum of the whole new file are stored before it is made. After a crash a file of that name is read. If it has that checksum, the order is done. If not, it stays as it is, and the next one gets a number. Nothing that is there is replaced. If somebody moves or changes the new file in the moment of the crash, there is a second one.
5. **The same folder.** If the path leads to another folder now, or to none, nothing is written. Folium makes no folder and looks for no other one.
6. **When it cannot be done** because the folder is gone or the disk is full, the order stays. A message says so once, and Folium tries again at its next start. After a file that came out wrong it tries again only when somebody asks, or such files would pile up.
7. **What the person sees.** The dialog of a version that waits says where it will go and has *Don't export*. A version that waits cannot be put away before that. *File* lists the exports that wait, so nobody has to open each photo to find them.
8. **After a recovery point** is restored every order that waits pauses, because it may have been carried out since then. The dialog says so, and *Export* begins it again.

## Part two: the installed app

The first design gave a service the right to the folder Downloads. A separate Claude read it and found what it did not say: macOS gives that right for everything in Downloads, for reading, changing and deleting, and photos lie there. Then only Folium's own code would protect them, and ADR 028, default 16, would no longer hold.

### What was tried

On 2 January 2027 on a Mac of GitHub with macOS 26 and made up bytes: a service of its own that shows macOS's window for saving a file and has the right to what the person picks there (`com.apple.security.files.user-selected.read-write`). Folium itself kept the right to read only.

| What the service tried after *Save* | Window for a file | Window for a folder |
|---|---|---|
| Make the file, only if nothing of that name is there | Allowed | Allowed |
| Read it back | Allowed | Allowed |
| Read another file beside it, or open it for writing | Refused by macOS | **Allowed** |
| Make another file beside it, or list the folder | Refused by macOS | **Allowed** |
| A file in another folder | Refused by macOS | Refused by macOS |
| Folium itself: change the new file, or make one there | Refused by macOS | Refused by macOS |

So the window for a file is the narrow way, and the one that is proposed. Nothing in the service can reach a photo that the person did not name in that window, whatever mistake is in it.

### How

1. **Export** in the installed app opens macOS's window *Save*, with the name that Folium proposes. The person picks the place and may change the name. There is one window for each file.
2. **The service `FoliumSave`** shows the window and writes the file. It is a small sealed file in Swift. It knows two requests: *ask for a place*, and *write these bytes there*. It has no network, starts nothing, and knows no catalog.
3. **The one dangerous case is an old file.** If the person picks a name that is taken, macOS asks *Replace?* and, after a yes, opens the way to the old file. Folium never uses it: the service only makes files (`O_CREAT`, `O_EXCL`, `O_NOFOLLOW`), and it has no code that opens one for changing, shortens, renames or removes one. Folium says *There is a file of that name already. Folium never replaces one* and shows the window again with a free name.
4. **Rust decides about the place, as today.** The service tells Folium the path. The engine applies the rules of ADR 026: the Mac's own disk only, not in Library, not inside something that shows as one file, and not in the folder with the photos or below it. It compares the folders themselves by their numbers and not their names. If the place is fine, Folium answers with the number of the folder, and the service compares it once more right before it makes the file.
5. **First everything, then the file.** The service gets the length, the checksum and all of the bytes, and compares them. Only then does it make the file, writes, makes macOS put it on the disk, reads it back and compares again. Folium says *Saved* only after that. While it writes, macOS may not stop it.
6. **What can go wrong.** If the disk gets full or the Mac stops, an incomplete file stays under the new name. Folium says so and never removes it.
7. **An order that waits does not write by itself in the installed app.** macOS keeps no right for a file that does not exist yet. When the picture is ready, Folium says so, and *File, Exports That Wait* has *Save…* for each. The dialog says that before the person orders it.
8. **Folium itself keeps reading only.** The guard gets one new sealed file and one new right, for this service alone. Both builds use the same window then, so that the checks try what Dave uses.

### What Dave has to allow

Whether a part of the installed Folium may make new files where they point to in macOS's *Save* window. That changes what the guard allows, and it is the first time that the installed app writes anything outside its own container.

## What Dave did not specify

| In the terms of a user | Chosen |
|---|---|
| A waiting export can make its file days or weeks later, without asking again | Yes, and a message says so if Folium is open |
| How many exports of one version can wait | One |
| The file gets the name that the version has when the file is made | Yes, the same as on the screen then |
| Putting away a version that waits | Not before the export is taken back |
| If the folder is gone | The export waits. Folium does not make the folder again |
| A waiting export goes out while Edit is open | No, when Edit is closed. The message says so |
| Another folder for a waiting export | Take it back and export again |
| After something went wrong | One message. Folium tries again at its next start, or when somebody asks. After an incomplete file only when somebody asks |
| An incomplete file after a crash | It stays in the folder under its name, and the whole one gets a number. Nothing says so |
| What is remembered | Folder, file name, checksum and time of each export that waited, also after it is over. Ordinary exports leave no trace, as before |
| After moving to another Mac | The export waits and says that the folder is not there, even if one of that name is. Take it back and export again |
| After restoring an older catalog | Waiting exports pause until somebody begins them again |

## Not in this step

Smaller sizes, other formats, several photos at once, and an export to another drive.
