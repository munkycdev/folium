# ADR 039 · Exports that wait, and the export in the installed app

**2 January 2027** · Under ADR 001, 003, 004, 023, 026, 028 and 038
**Status** · Part one is being built, with synthetic folders. Part two was **decided by Dave** on a card on 2 January 2027, 9:08 AM Pacific: *From now on, one file at a time*. They choose the place in macOS's window for saving, and Folium writes that one new file and never replaces one. It is built, and its real window is not seen yet.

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

So the window for a file is the narrow way, and the one that is proposed.

**A name that is taken** was tried too. macOS asks *Replace?*, and a yes opens the way to the old file. Nobody opened it in the trial, and still it was changed: its content, size and date stayed, and macOS hung its own mark on it (`com.apple.quarantine`). So Folium must never let macOS ask that. If the service refuses the name first, macOS does not ask, the window stays open and the old file is exactly as before.

### How

A separate Claude read the first version of this list and found 11 faults. This is the corrected one.

1. **Export** in the installed app opens macOS's window *Save*, with the name that Folium proposes. The person picks the place and may change the name, and sees the whole name with its `.jpg`. There is one window for each file. The field for Finder's tags is hidden, because Folium sets none.
2. **The service `FoliumSave`** shows the window and writes the file. It is a small sealed file in Swift. It has no network, starts nothing, knows no catalog, keeps no right for later and ends after every save. macOS gives rights to a running program, so a new one begins with none.
3. **What this guards against, and what not.** Without a click in that window the service can reach nothing. What is named there it can reach, and if that is a folder that looks like one file, such as a photo library, all that is in it. So the service refuses each name that is taken, by whatever, before macOS can ask *Replace?*, and says in the window *There is something of that name already. Folium never replaces anything.* It offers JPEG only. It only makes files (`O_CREAT`, `O_EXCL`, `O_NOFOLLOW_ANY`), and it has no code that opens one for changing, shortens, renames or removes one. The guard checks that the sealed file stays as it was read.
4. **One request from the window to the result.** Folium hands over the length, the checksum and all bytes, and the service compares them before it shows anything. Once a place is picked it asks Folium, and goes on only after the answer. Each request has a number that is used once. If the service stops in the middle, Folium never sends it again by itself. It says that the file may be there, and where.
5. **Rust decides about the place, as today.** The rules of ADR 026: the Mac's own disk only, not in Library, not inside something that shows as one file, not in a folder with photos that Folium was ever given, nor below it. Above it is fine, because a new file there changes nothing in that folder, and otherwise somebody with photos in a folder of Pictures could save nothing into Pictures. In the installed app the home folder has to be that of the person, which macOS's list of users says. What the app is told as its home is its own container, and with that OneDrive and iCloud Drive in Library would have been accepted. Folders are compared by disk and number and not by name, before the file is made and once more afterwards.
6. **First everything, then the file.** The service makes the file, writes, makes macOS put it on the disk for good (`F_FULLFSYNC`), reads it back and compares. Folium says *Saved* only after that. It may not open the folder, so it cannot make sure that the name of the file is on the disk as well. If the power fails in that second, the file can be gone although Folium said *Saved*. The edit is still there then.
7. **The window is of another program**, and has to behave as if it were not. Folium hands the keys over and gets them back. The version to export is fixed when the window opens. Until it closes there is no second export. *Cancel* in Folium closes it, and so does quitting Folium. Nothing was made then. Only while the file itself is written does Folium wait before it quits. To try before it is finished: Escape, VoiceOver, a window in full screen, pasting a name.
8. **What can go wrong.** If the disk gets full, an incomplete file stays under the new name. Folium says so and never removes it. If the Mac stops or Folium is killed in that second, only an export that waited says so at the next start. Of any other Folium keeps no note, as in ADR 026.
9. **An order that waits** has no folder in the installed app, because macOS keeps no right for a file that does not exist yet. When the picture is ready, Folium says so, once, and *File, Exports That Wait* opens its dialog, where the place is picked. The dialog says that before the person orders it. If Folium stopped while it was saving, the dialog says that the file may be there already.
10. **Folium itself keeps reading only.** The guard gets one new sealed file and one new right, for this service alone. The build with made up photos keeps its window for a folder, because the checks need a place in memory. The real window is tried in the signed rehearsal (`tools/bundle.py --try`).

11. **A name has to be one that every system takes**, and end in `.jpg`. Folium says so and writes nothing otherwise. ADR 026 makes such names itself.

ADR 028, default 16, said that nothing in the installed app can change a photo because macOS would refuse it. With this service that is no longer true for a file that a person names in the window. There only points 2 and 3 protect it. ADR 028 says so now.

### What Dave has allowed

A part of the installed Folium may make new files where Dave points to in macOS's *Save* window, from now on, one file at a time. That changed what the guard allows, and it is the first time that the installed app writes anything outside its own container.

### What the two reviews of the code changed

No way was found to change an old file. Repaired were: Folium did not hand the keys to the window, a quick *Cancel* opened the window all the same and then lost the export without a word, a later try erased the warning about an earlier file, the dialog said *ready* too early, and a folder with photos that macOS could not find any more was no longer refused. The guard now allows no second file in the part that saves, because one there could give the sealed file's words another meaning.

## What Dave did not specify

| In the terms of a user | Chosen |
|---|---|
| Installed app: exporting a version again | Folium proposes the same name, says that it is taken, and the person types another one. It adds no number by itself |
| Installed app: where the window begins | In the folder of the last export, or in Pictures, Desktop or Documents, whichever holds no folder that Folium shows |
| Installed app: a folder that Folium refuses, such as OneDrive or one with photos | It says so in its own dialog after the window has closed, and what was typed is lost |
| Installed app: an export that is ready | A message says so once after each start, and *File, Exports That Wait* keeps it. That menu is grey while Edit is open |
| Installed app: a file that takes longer than two minutes | Folium says that it doesn't know whether it was finished, and where to look |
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
