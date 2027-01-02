# ADR 028 · The app that reads Dave's photos

**28 December 2026** · Under ADR 001, 002, 006, 009, 011, 012 and 024
**Status** · Dave chose on 28 December 2026, 7:54 PM Pacific, that the app to double-click opens "My own photos, read only", over one that shows made up photos first. Corrected after a trial and a challenge, and built on made up files. **Dave said yes to real photos** on 28 December, 9:42 PM Pacific: "From now on", for every folder or disk that Dave picks, for reading only. The yes covers what the guard newly allows.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy.

## What it is for

Folium has a window, an engine and Edit, but started normally it shows a made up Mac and forgets everything. A first look (ADR 024) opens at most 500 copies and starts new each time. This is the first Folium that somebody can use: it opens from the Dock, shows the photos of a folder or drive that Dave picks, and keeps stars, flags, keywords, albums and edits for good. It copies and moves nothing.

## Defaults

**Reading only**

1. **macOS lets the app read and nothing else.** It runs in Apple's App Sandbox with three rights: the sandbox itself, files that the person picked *read-only*, and to remember that pick. No fault in Folium can then change, move or remove a photo, also not through a library that it uses. It has no right to the network. Only the services for the map (*The online map*, below) and for shared albums (ADR 030) have one, and they cannot see a file. The guard compares the rights with these three.
2. **A folder comes in through macOS' own dialog only.** A folder that is handed to the app from outside (`open -a`, a drop on the icon) would come with the right to write, as a trial showed. So the app declares no type of document and takes no drops. If macOS hands it something all the same, it quits without looking at it. The pick is remembered with `securityScopeAllowOnlyReadAccess`.
3. **Folium asks before it reads.** It checks its own signature for the sandbox and for these rights and no others, and asks macOS whether the folder could be written to. If one answer is wrong, it opens nothing and says so. A build without its sandbox therefore opens no real photo.
4. **Developing runs in a service of its own** (XPC) that has the sandbox and no other right. It starts `folium-develop` and hands its two pipes to the app, so the protocol stays. Neither can see the folder, the catalog or the network. The helper also gives up starting programs and writing files (`RLIMIT_NPROC` and `RLIMIT_FSIZE` at zero).
5. **Nothing is downloaded.** The process turns off the fetching of files whose content is only in a cloud (`setiopolicy_np`). Such a file is listed as *only in the cloud* and never counts as gone. Network volumes are refused.

**The folder**

6. **One folder**, on this Mac or on a drive. Each pick gets an identity of its own in the catalog. It is found again by the bookmark, the volume and its file number. If these do not agree, Folium asks and does not guess. Another folder has another catalog. So nothing is ever called gone because somebody picked its parent.
7. **It plays the archive drive with its lock on**, as the image of a first look does. The reader gets a second way in beside the image, which lists folder by folder in the order of the bytes of the whole path, and never holds all of it in memory. The limit of 500 files stays for the image.
8. **Left out, and counted where the person can see it:** hidden files, by name and by flag, links, other volumes inside, packages such as a Photos library, and Folium's own folders. A file that changed within the last two minutes waits, because somebody may still be writing it.
9. **A folder that cannot be opened says nothing about its photos.** That is true for the top as well. Only a complete look concludes that something is gone.
10. **Each file is read in full once**, the smallest first, and it goes on after a restart. 1 TB takes about two hours on a fast disk and up to a day on a slow one. Pictures are compared with size and date before and after they are read. If these differ, nothing is kept and Folium looks again.

**What was done in Folium**

11. **Deleted in the folder is deleted at its source.** Dave decided on 26 December that such a photo leaves the view and stays in the catalog. Its stars stay with it, and it comes back with the file. No number of such photos stops the reading. The question about many lost files (ADR 018) guards an archive that Folium writes to, and this folder is none.
12. **A file with other content under the same name is a new photo, and starts without stars.** Dave decided this on 28 December, 8:50 PM Pacific ("No, start fresh"), over handing the stars on. The old entry keeps its stars, flag, keywords and albums, and is found under *Deleted at source*. A pair of RAW and JPEG stays a pair.
13. **An edit stays with the photo it was made for**, with its finished picture, also when another program has changed only the words in the file. This follows from default 12.
14. **The catalog lives in the app's own place** (`~/Library/Containers/…/Application Support/Folium`), with the finished edits beside it. Folium makes recovery points, and before an update changes the form of the catalog. It never removes one. If the catalog is missing and there are recovery points, it says so and does not start with an empty one. A catalog of a newer Folium, and a second Folium that is running, are said in words.

**The rest**

15. **No word says that a photo is safe.** The words of the first look stay, without *copies* and *trial*. A line says *Folium only reads this folder. It is no backup.*
16. **Not in this version:** import, cards, sources, the archive with its moves, and, until 2 January 2027, export. Export has a service of its own since then (ADR 039, part two), because the right to write where somebody picks would otherwise hold for the folder of the photos too. Folium itself still can only read. But a file that somebody names in the window for saving is within reach of that service, and macOS would not stop it from changing one. There only Folium's own sealed code protects it: it refuses each name that is taken, and it cannot open a file for changing.
17. **One command makes the app and puts it into `~/Applications`:** `python3 -B tools/app.py --install`. It is signed for this Mac only (*ad hoc*), and is given to nobody. An app of another maker with that name is not replaced. If macOS no longer accepts the remembered folder after an update, the app asks for it again and finds its catalog.

## Chosen while it was built

Each of these is a default of Claude's, in the terms of somebody who uses Folium.

- **The first page** says what Folium will do and not do, and has one button, *Choose a folder*. Nothing is read before it is pressed.
- **A card in the sidebar** shows the folder, whether it is here, and how far the reading is. A click on it opens a page with what was found, what was left out and why, when Folium last looked, and *Choose another folder*.
- **Another folder opens at the next start.** Folium keeps the first one open until then and says so. A folder and the folder around it are two folders with two catalogs, so stars from one are not in the other.
- **A folder that moved** is asked about: *Is this the same folder?* That is only so if the folder came to another disk or was copied. One that moves on its disk is followed. Folium asks about the last one it used that is absent, and *No* makes a new catalog. A wrong answer can be taken back: pick the folder once more, and Folium asks again. Both catalogs are kept. It knows a folder by the volume's identity and the folder's file number, not by its name.
- **It looks again** every ten minutes, when Folium comes to the front after more than a minute, and when the folder comes back. It waits until everything that it found has been read, because a look ends the reading, and a long video would begin again each time. Ejecting a disk lets go of the folder for ten seconds, so that macOS can eject it.
- **An empty folder** where there were photos loses nothing. The card says that it looks empty, and Folium looks again.
- **A folder that cannot be read** is refused when it is picked, and does not take the place of the one that is open. The start of a disk with macOS on it is refused as well, because the photos are on a second volume behind it.
- **Recovery points** are made once a day, and once a week as soon as one is larger than 20 MB, because Folium never removes one. It tries each hour while it runs, also while it reads, and makes none if the disk has too little room. After a damage up to a week of stars and edits can be missing.
- **A lost or damaged catalog** is only begun anew by a click. Folium first offers the newest whole recovery point. What is restored or begun gets a file of its own, `catalog-2.sqlite`, and the damaged one stays.
- **Closing the window ends Folium** and with it the reading, which goes on at the next start. The first reading of a large disk can take a day. The page of the folder says so.
- **Previews** of up to 2560 pixels are kept on the Mac, at most 20 GB or a quarter of the free space, also of photos that are gone (ADR 013).
- **Stars of other programs** are not taken over, neither from the files nor from settings files beside them. The page of the folder says so, and that a photo which another program changes starts without stars.
- **Export** is still in its places and says that this Folium only reads, before anybody edits a photo for it. *Add date* and the condition *Card or source* are left out.
- **What the pages say** changes with the place: where a sentence spoke of an archive, it now names the folder.
- **A rehearsal** (`tools/bundle.py --try`) runs the same app under another identifier, with its own container, so that it never meets the catalog of the real one. It runs on a Mac of GitHub with Apple's processor. Their Macs with an Intel processor hang for minutes when a program of any kind asks for the icon of a folder, and macOS then drops its folder dialog after 60 seconds.
- **If macOS never shows its folder dialog**, Folium says so instead of waiting for ever.

## The online map

Dave said *yes* on 29 December 2026, 1:27 PM Pacific, to the question whether the installed app gets the online map: "It would then be allowed to contact MapTiler, which would see your key and the area you're viewing, but not your photos." What ADR 025 says of the map holds here too. This is added:

- **The app that reads the photos stays offline.** It keeps its three rights. A second service, `FoliumMap`, has the sandbox and the right to go online, and nothing else. It is built from the one file that asks MapTiler, the one that keeps the key, and what it and Folium say to each other. It has no part of Folium that knows a photo.
- **What Folium can say to it** is the name of a piece of the map (ADR 033), and the key. There is no way to say an address. The service makes the address and Folium checks the key before it hands it over. Each connection stays with its first key, and what is under way ends with it. If macOS has stopped the service, Folium asks once more. After 40 seconds without an answer it gives up. What concerns the key is asked once and without a limit, because macOS may be waiting for somebody's password.
- **What comes back is not trusted.** Folium takes at most 8 MB for a piece and hands it to the part that draws the map without reading it. That part is a program of its own, which has neither a photo nor the key (ADR 033).
- **The service keeps the key** in the Keychain, as *Folium app MapTiler key*, because its program hardly ever changes. macOS asks for the password of the Mac each time a changed program wants to read what an older one stored, and Folium itself changes with every update. That question names *FoliumMap*. With *Always Allow* it comes once for each change of the service. A key that was typed in a Folium started from its source is not used, so the app never goes online without a key that was typed in it.
- **What holds this.** macOS decides that only the service and the part that draws the map can go online, and that they can read neither the photos nor the catalog. That the service asks nobody but MapTiler is held by its code alone, because the App Sandbox cannot name a host. The same is true of what Folium hands it. The guard says which program has which rights, and keeps the checksum of the file that goes online and of the list of what each program is built from. It reads the source and is a tripwire. The build compares the signed programs with the guard's list.
- **The rehearsal tries it** on a Mac of GitHub with a made up MapTiler: that Mac takes the name for itself, closes the way to the real MapTiler in its firewall and trusts a certificate made for the run, so the app is the real one, with a real connection. (The name alone was not enough. MapTiler tells its addresses in a second record, and macOS went there with a made up key, which MapTiler refused.) It checks what was asked and in what order, that no file in the places of the app and its service has the key or a square, that the map comes back after a restart, and that *Remove key* removes it. Without such a Mac it says that the map is not verified. A copy with the same rights as each program tries to connect, because the question to macOS that the rehearsal asked before (`sandbox_check`) always says no, also for a program that may.
- **Not in it:** the inspector still shows the offline map, and a first look stays offline.

## Tried on a Mac before it was built

On Dave's Mac with made up files, macOS 27.4, ad hoc signed, 28 December 2026. With reading only, all 32 ways to change a folder were refused (`errno 1`), and all worked outside the sandbox. Bytes, dates and attributes were the same afterwards. `sandbox-exec` cannot start inside the App Sandbox. A helper that is a child of the app could read the folder, so it was dropped. The service of default 4 developed a picture of 40 megapixels in 4.1 seconds, as fast as today. A bookmark opened after the app had been built anew with other content.

**Not tried yet:** the dialog itself, a folder on an external drive, in *Documents* or on the *Desktop*, where macOS may ask, and SQLite in the container.

## Challenged before it was built

A separate Claude tried to break the first draft. It found no way to write to a photo. It found fifteen weak points, among them that 21 files changed by another program would have stopped the reading for good, that a top folder without permission would have made every photo *missing*, that a file could be downloaded by its preview, that a reused file name would have handed stars to another picture, and that the catalog had no regular copy. They are repaired above.

The online map was challenged in the same way before its code. No way was found for a photo to leave the Mac. Of twelve weak points the largest: a new key and the old one would have ended each other's questions, the rehearsal would have tried painted squares and not the real way, and the app would have gone online by itself with a key that was typed elsewhere.

## What is proven first

- The built app on a Mac with a made up folder: the 32 ways fail from inside, and `codesign` gives back the rights that are written here.
- The reader with 200,000 made up files: time and memory of a look, the order at names such as `2024` and `2024-01`, and a look that is taken up again.
- The folder leaves in the middle, comes back under another path, another drive comes in its place, or its permission is withdrawn.
- 30 files are rewritten, and 30 are deleted: reading goes on, and nothing is lost but the view.
- Stars, an album and an edit are still there after quitting, after an update, after the folder was away, and with the old entry after another program has rated the photo.
- Only on made up files. A check never opens a real folder.

## What Dave decides

- Which folder. Dave picks it in the dialog of macOS, and no session opens or lists it.
- Later: whether files with the same content are one photo with one set of stars, as today, or several.
