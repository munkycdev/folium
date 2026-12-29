# ADR 018 · What Folium may believe about the drive, and when a photo appears

**26 December 2026** · Parts 1 and 2 are built and repair faults against rules that Dave has already set. Dave chose part 3 on 26 December. A separate agent challenged each design before it was built.

An inventory of choices that nobody asked for found three places where Folium breaks AGENTS.md, ADR 002 or ADR 006.

| Today | The rule |
| --- | --- |
| A file counts as archived because the catalog says so. Nobody looks at the drive | Reconcile with the current contents when the drive returns. Inventory before a backfill |
| A verified copy that disappears is marked missing, and stays that way | Queue missing files automatically |
| A photo exists in Folium only after its bytes were read for the copy, so not while the drive is away | A browsable catalog as soon as metadata arrives |

## 1. Look before believing

**Folium keeps one record of what the drive showed**: path, size, date, and the content once it was read. *Archived* and *needs a copy* are questions to that record. They are no longer states that somebody has to remember to change.

- **When the drive returns, Folium lists it.** Names, sizes and dates only. No copy starts before the list is complete.
- **A list is good for one connection.** If the drive leaves in between, the next list starts from the top. The drive may have changed on another Mac. If Folium notices that a file went while the drive stayed, the list is worth nothing any more and Folium makes a new one.
- **Hidden files and folders are never a copy.** That covers the Trash of the drive, the `._` files of macOS and Folium's own snapshots. *Archive status* says how many files were left out for that reason or because their type is unknown. `lost+found` is not left out, because a repair of the drive puts photos there.
- **A folder that cannot be opened** is named to Dave. Copies known to be inside it are neither lost nor confirmed: they do not count as verified until the folder can be opened again, and no source is asked for them. Folders that belong to macOS do not hold anything up. Any other makes copying wait for Dave's answer, because an identical file may be inside.
- **Names** are compared as the drive gives them, from the top of the volume, with the drive's own rules for capitals and accents.

**A date can only ask for a second look.** A copy whose size or date differs from the record is read again. Same content: it counts, and the new date is noted. Other content: it no longer counts, and the photo needs a copy. Folium also records size and date of each file right after writing it, which it does not do today.

**Before a copy is made**, Folium compares the photo with unread files of exactly the same size. Files with different sizes cannot be the same. It compares the first megabyte, and reads only those in full that match. The whole drive never has to be read first. A file that cannot be read is no copy, so the photo gets a new one.

**Before Folium says that a photo from a card or a source is already archived**, it reads the copy on the drive back once in this connection, and makes sure that the file is still there at that moment. ADR 012 says that name, size and date never decide this. Somebody may erase the card because of that sentence.

While the drive is away, *archived* means as of the last look, and Folium shows its date.

## 2. Bring back what disappeared

**A photo needs a copy when no copy counts, a connected source has it, and nothing is under way for it.** Folium asks this when the drive returns, and again when a source does. A source that was away at the time of the loss is therefore not forgotten. Each loss gets one attempt for each version of the source file, so a failure cannot repeat without end.

- A file that was only moved is found among the unread files first. Its new place is recorded, and nothing is copied.
- A card is never read for this. That takes a new decision (ADR 006). Folium says which card had the photo.
- A photo that nobody has any more stays in the catalog, with its marks and its small picture, and is shown as lost from the drive.
- **If one look loses more than 20 known copies, Folium writes nothing and asks.** The drive may be damaged, and writing to it could destroy what can still be rescued. Copies that cannot be read or hold something else count as lost too. Those that are found under another name do not. A file that is being written at that moment is finished. If only reading can tell, because size and date are as before, up to 20 new copies may be written before Folium knows that it has to ask.
- **A drive that shows nothing is never written to.** It leads to no conclusion either. The only answer is to look again. AGENTS.md forbids writing to an empty mount folder, and that is what it may be.
- The new copy gets the free name back if nothing is there now. A RAW and its JPEG keep the same name.

## 3. Show a photo before it is archived

Dave chose "Yes, read the card right away" on 26 December 2026: approve the import as today, rate at once, each photo says *Not archived yet, keep the card*, and the card is read again for the copy.

### Reading ahead

- **Only when nothing can be copied**: the drive is away, another drive is there, it is full, or a question about it is open. With the drive there, the import works as today, and one opening of a file serves for looking and copying.
- **First all approved cards are listed, and connected sources too.** Then Folium reads the approved files in full, one by one, learns their content and facts, and enters each photo. It stops there. It neither looks for a copy on the drive nor writes one, even if a smaller file would still fit.
- A file that was read and is still pending is *read, not copied yet*. That can be asked from what is stored, so there is no new state that could contradict it.
- **Permission does not change.** Import new, Import selected or a confirmed Resume cover it, for the approved files and this insertion. Before that nothing is read. Stop and removal end it. Photos that were already read stay.
- **The copy reads the file again in full before it writes**, as ADR 012 says. If the same import read other content the first time, Folium stops with *the file on the card is not the one you approved* and enters no second photo. *Import new* is the way out: it takes the file as it is then.
- **A file with the same size and another date** is read again, and its content decides, if this import or an earlier one has read it before. A card that stores local times shifts all its dates on a journey.
- **A later import of the same card** does not read ahead what an earlier one has read at the same path, size and date. That is a hint and is stored as one. It decides nothing else, neither whether a file is archived nor whether it changed.

### Pictures

- The small picture and the large one are made from the card while its import is approved, with those on the screen first. The actual size can be looked at too. Each piece asks the desk for permission again, so Stop works in between, and each opening checks size and date.
- They go into the same file as all pictures, beside the catalog. No code removes or replaces that file. **It is not part of the recovery copies of the catalog.** Folium makes such a copy only when the format of the catalog changes, so it would not protect the pictures of a trip.
- Import says how many pictures are still to be made from the card. A picture that cannot be made, or that has no room, does not count.

### What it says about safety

- A photo whose file **never had a counted copy** on the drive, and is at no source that Folium follows, says **Not archived yet. Keep X-T5 card A.** All cards that have it are named. This belongs to the photo and does not depend on an import, so another import cannot make it disappear. A photo that lost its copy says what part 2 says, not this.
- **If such a card was later listed as a whole and does not have the file any more**, Folium says **Not archived. It was not on X-T5 card A when that was last read.** Its open transfer stops and needs attention. Photos with a counted copy are left out of this: an emptied card is no news for them. A card that lists nothing leads to no conclusion.
- Import names each card with photos that are not archived, over all imports, and *A or B* where two cards have the same ones, and says so after the card was taken out too. *Review shoot* is there from the first photo on.
- Nothing about a photo that was only read counts as verified, copied or archived in any number.

### Choosing items from pictures

Dave's list of 25 December: card items as pictures by day instead of file names. It is built after reading ahead, as its own change.

- *Choose items…* shows one picture for each photo, under its day, the latest day first. RAW and JPEG or HEIF with the same name in one folder are one picture that names both, and are chosen together. The button says how many photos and files that makes. Everything else on the card stays below as a list with names, because choosing it there is the only way to import a file of an unknown type.
- **It reads the beginning of every photo and video for its date**, where the list has none, and says how far it is. It reads the picture inside a file only for the rows on the screen. Of a RAW file it reads only where that picture is, and then the picture. ADR 006 allows a picker to read what the selection needs. The permission ends when it closes. Nothing goes into the catalog or into the file of the pictures.
- A file without a known date stands under *No date*. The date of the file on the card is not taken for a capture date.
- What the picker listed belongs to its card. Another card that comes or goes does not touch it.
- The guard knows no reading for a picker and refuses it. It gets that permission first, by itself, and it ends when the picker closes.

**Cloud sources.** Reading a whole library to show it would download everything. There a photo needs a place in the catalog before its content is known. When the content arrives and turns out to be a photo that Folium already has, the two have to become one. This needs its own design before a real OneDrive account.

## 4. Read the rest of the drive by itself

Dave, 26 December 2026: "Let's change 1 to scan the archive drive when it's plugged in - but this happens in a separate thread, behind the scenes." Part 1 already lists the drive each time it comes. Until now *Scan* had to be pressed before Folium read the files on it that it did not know.

- **After the list, a thread of its own reads every photo and video on the drive whose content is not known**, one after the other, and enters it. It uses the list of part 1 and makes none of its own. It starts whenever the engine has come to rest: after the drive was connected, after an import, after an answer and after *Scan*. Apart from it, only an import and the search for a lost copy read such files, if they have the right size.
- **It is always last.** While Folium lists, copies, checks, reads a card, makes a picture or shows an original, it waits, in the middle of a file if need be, and then goes on at that place. It never holds the catalog while it reads the drive.
- **The smallest files come first**, so a long video does not keep photos waiting. A file that takes longer to read than the drive is ever connected is never finished, and stays among those to be read.
- **It only reads**, with the two requests of the guard that exist. **What it has read proves nothing for an import.** Before Folium says that a photo of a card is archived already, it reads the copy again, as in part 1: hours may have passed, and somebody may erase the card because of that sentence. For the same reason a copy whose size or date has changed since it was proven is not proven any more.
- **A file counts only if it had the same size and date before and after it was read.** If it was moved or changed, nothing is recorded and Folium lists the drive again, once in each connection. After that it stands among the files that could not be read, until the next list. A known copy that is gone then is *to check*, not lost: only a list can tell that it is nowhere else.
- **Nothing without a place on the drive enters the catalog**, because nothing in the catalog is ever removed.
- **It ends with the connection**, and with the list it works on. What was read stays known, so the next connection goes on with the rest. A file that could not be read is tried again after the next list.
- **It waits while Folium asks about many lost files.** The drive may be damaged, and hours of reading could cost what can still be rescued. A folder that cannot be opened does not stop it.
- **What it found appears in the Catalog after 2 seconds, then 4, up to once a minute**, because the whole catalog is counted each time. If photos come in above those on the screen, the grid follows the photo at the top. At the very top, the newest come in. Orders by rating and by archive status do not follow, because a mark moves photos there.
- **The library of another photo program is left out** as a whole, by the ending of its folder: `photoslibrary`, `photolibrary`, `migratedphotolibrary`, `aplibrary`. It holds small and edited versions next to the originals, and what enters the catalog stays for ever. *Archive status* names each of them and says that photos that are only in there are not in Folium. Once everything is read, the line under the counts says that there is one. A copy that Folium knows already is followed there, too. A library that cannot be opened is named among what could not be read, and raises no question. The folders in which Lightroom keeps its small pictures, `lrdata` and `lrcat-data`, count as other files.
- **A photo that is only inside such a library counts as not on the drive.** If it also comes from a card or a source, Folium writes a second copy beside the library. That departs from the rule to link a copy that is there already, on purpose: another program may change or remove what is in its library.
- *Archive status* says how many files are still to be read, and that Folium is reading them. No message appears when it ends. *Scan the archive* stays, and means *look at the drive again now*: for files that another program has just put there. It only lists the drive. What is new is then read like everything else, behind a card and not while the question about many lost files is open.
- **"Verified" says how many of the files are known only from the drive**, and were never seen on a card or in a source. They were read in full, and there was nothing to compare them with.
- **An adapter for a real drive has to let go of the drive** when macOS asks to eject it. Otherwise an open file would keep the drive from being ejected for hours.

## What this means for Dave

| When | Folium | Consequence | To change it later |
| --- | --- | --- | --- |
| The drive returns | Lists it before copying | A wait before the first copy. Folium's own share is about 11 seconds for 500,000 files. How long a real drive takes to list them is **not measured** | Easy |
| You delete a photo from the drive yourself | Copies it again if a source still has it, and *Archive status* says so for 30 days | The drive cannot be thinned out by hand. That follows from the rule never to mirror a deletion | Easy |
| More than 20 files are gone or changed at once | Asks before it copies anything. *Needs you* stands beside the drive in the sidebar | Nothing is archived until you answer | Easy |
| Another program writes into many photos on the drive, such as keywords | Asks, because the originals are no longer there. *Go on* fetches them again from a source that has them, beside the edited files | Both are kept, so the drive holds more files than before | **The extra files stay**, because nothing is ever deleted |
| All dates on the drive shift, for example with the time zone | Reads every copy again, in the background. Until then it says *to check*, not *verified* | For a drive of several terabytes this takes many hours. Cards still go first | Easy |
| You import a card whose photos are all archived | Reads every copy on the drive once, unless it has read or written it since the drive was connected | That import takes about as long as a first one | Easy |
| You import a card on a trip | Reads the card then. When the drive is back it reads each file twice, as today | Its photos can be rated at once. Each file is read three times in all, and a JPEG twice more for its pictures. That takes more time and battery than the size of the card suggests | Easy |
| You take the card out before the drive returns | Keeps the photos and says which card to keep. For the copy you put it in again and choose *Resume import* | One more step at home. The rule that a card is asked about at each insertion stays | Easy |
| You erase that card before the drive returns | Has a picture and your ratings, and no original | Folium says *Not archived yet, keep the card* until the copy is verified, and says so when the card no longer has the file | **Cannot be undone.** The original is gone |
| You press *Stop* during the import | Keeps the photos that it has read, marked as not archived | They stay in the catalog, because nothing in it is ever removed | **Stored data.** An entry stays |
| You empty the card by formatting it | Probably takes it for a new card, and goes on asking to keep the old one. **Not verified** for the X-T5 | The sentence stays at those photos. There is no answer yet that ends it | Easy |
| You delete photos in the camera that were never archived | Says at the next *Import new* that they were not on the card | Folium does not ask for them again. Their pictures and marks stay | Easy |
| The drive is away and you approve a large card | Reads all of it at once, up to 60 GB, also on battery | *Stop* ends it. What was read stays | Easy |
| You restore the catalog from a recovery copy | Shows no pictures until the drive or a card can give them | For an erased card that is never | Moderate |
| The same photo comes from a source and from a card that is away | May go on counting the file of the card as waiting | Import then asks for a card that is not needed. *Not archived yet* is not said | Easy |
| You choose items from a card | Takes the RAW and the JPEG of a photo together | You cannot import only one of them there any more | Easy |
| You choose a photo that has a settings file, a voice note or a video of the same name | Takes only the RAW and the JPEG or HEIF, and offers the rest as *Add 1 matching file* | Without that click they stay on the card. *Import new* takes those that it knows. The two parts of a Live Photo are two pictures there | Easy |
| You press *Import new* while a file of an unknown type, which you chose by name, still waits for the drive | Keeps your choice, and copies it with the rest | Otherwise *Import new* leaves such files on the card | Easy |
| The clock of the card shifts after a trip | Compares by content what it has read before. New pictures of such files wait for the drive | Some photos can stay without a picture until the drive is back | Easy |
| You used several cards on a trip and the drive is back | Names every card to keep. It explains *Resume import* only for the last one | You have to know that the others go in again, one by one | Easy |

## What part 4 means for Dave

| When | Folium | Consequence | To change it later |
| --- | --- | --- | --- |
| You connect the archive drive for the first time | Reads all of it, for hours, also on battery. At an assumed 150 MB a second, 4 TB take about 7.5 hours. **Not measured** | The drive is busy and warm. It goes on the next time. Whether you can eject it at any time depends on the part for real drives, which is not written yet | Easy |
| The same drive has been read | Reads the pictures once more, to make the small and the large previews | More hours with the drive, and up to 20 GB on this Mac (ADR 013). Before, this began when you pressed *Scan* | Easy |
| You sort by *Date added* | Keeps together what one look at the drive found, in the order of the folders, the last one first. The order in which Folium read the files does not matter | What a later look finds stands above it. If you unplug the drive before all is read, the rest counts as a later look | Easy |
| You connect any other drive | Reads nothing on it | Only the archive drive is read by itself | Easy |
| The drive holds pictures that are no photos of yours, such as graphics or the folders of others | Enters all of them, except in libraries of other programs | **Stored data.** Entries stay. You can reject or filter them | Hard |
| The drive holds an Apple Photos library | Leaves it out and names it | Photos that are only in there are not in Folium until you decide about it | Easy |
| You import a card whose photos are on the drive already | Reads each copy once more, even if it was read an hour ago | The import takes about as long as a first one | Easy |
| Another program puts files on the drive while it stays connected | Does not see them | *Scan the archive*, or connecting it again, finds them | Easy |
| You move files on the drive while Folium reads it | Lists it once more. After a second time some files say *it was moved or changed* until the next list | Nothing is lost. A photo may be copied a second time, if a card or a source brings it before Folium has seen its new place | **The extra file stays.** Folium can move it to *Duplicates* later |

## Chosen while building, not asked for

| What you see | Why | To change it later |
| --- | --- | --- |
| Folium looks at the drive when it starts, not only when you press *Scan* | Otherwise an import begins with an old picture of the drive | Easy |
| The question about many missing files, or folders that cannot be opened, has one button, *Go on*. *Stop* leaves everything as it is | The other answer is to do nothing | Easy |
| Your *Go on* for folders that cannot be opened is good until the drive is disconnected or Folium quits | You can change your mind without looking for a list of old answers | Easy |
| A drive that cannot be listed although it is connected says so, and offers *Look again* | Before, Folium asked to connect a drive that was there | Easy |
| *Check now* and *Try again* at a source do not list the drive again | It would delay the answer by the length of a list | Easy |
| The finished import in the list still says how many files were verified that day, although copies may have been lost since | It is a record of that day. The count under *Archive* is the current one | Easy |
| A lost photo keeps its page. *File locations* there names the card it was read from | Folium does not ask for the card by itself | Easy |
| In *Choose items* each click adds or takes back one photo. Shift takes everything in between. The arrows only move, and the space bar chooses. Command-A chooses all photos | Before, a click replaced the choice. With pictures that would lose a choice too easily | Easy |
| Within a day the latest photo comes first, as in the Catalog | One order everywhere | Easy |
| *Select all* waits until every date is read | Otherwise photos would be missing from it without a word | Easy |
| Closing *Choose items* forgets the choice | Nothing about a card is stored before an import | Easy |
| A file on the card that cannot be read stands under *No date*, without a picture | It can still be chosen, and the import says what is wrong | Easy |
| A file location can name the same card twice after its clock has shifted | Each date is an entry of its own | Easy |

## Not decided here

- Whether you can tell Folium that photos you deleted in the camera are gone on purpose. Until then the sentence about them, and the count beside the archive, stay.

- What happens to the library of another photo program on the drive. Until then it is left out and named, and a photo that is only in there may be copied a second time.
- The inspector says *Checksum matched* for a file that was on the drive before Folium, too, as the mockup does. Only *Archive status* tells the two apart.
- What joins when two cloud entries are one photo: ratings that differ, a rejection, or an earlier answer to keep them apart.

## How it is proven

The guard has no request for listing a drive or reading from one, and it refuses what it does not know. So a change to the guard comes first, by itself: two requests that can only read, `archive-list` and `archive-read`, recorded like all others. Without it the guard could not judge the new code, and the engine must not get a way around it.

Scenarios with synthetic files, each seen to fail first:

1. A drive that was never scanned holds the photo under another name, in the Trash, and as a `._` file.
2. A copy is moved, removed, cut short, or edited with the same size and date.
3. The drive leaves in the middle of the list, and a file moves meanwhile.
4. A folder cannot be opened. The mount folder is empty. All but one file is gone.
5. Copies are gone while the source is connected, away and later back, and on a card.
6. Every date on the drive shifts by an hour.
7. Folium stops between any two steps.
8. For part 3: the drive is away, full, wrong, or waits for an answer. The content changes between the two readings. All dates on the card shift. The card comes back with fewer files, with none, or beside a second card. A picture cannot be read.

The scenario *archive absent, then returns* demanded that nothing is read without the drive. Dave's decision replaces that expectation: the approved files are read, and nothing is created. These expectations changed with it:

- A waiting file that a newer list of the whole card does not have needs attention. Before, it waited for ever.
- A Catalog without the drive shows the photos of an approved card, and *Archive status* counts them.
- *Choose items* takes the JPEG with its RAW, and says *Only what you select is copied*, because it reads the others to show them. The arrow keys move there and do not choose.

The figure for 500,000 files comes from `cargo run --release -p folium-catalog --features synthetic --example scale -- 260000` in the cloud: 11.2 seconds to record 493,735 files, of which 0.9 seconds compare them with the catalog.

The scenarios passed while two separate reviewers found more than 20 further faults. `crates/folium-headless/tests/drive.rs` holds a test for each one in the engine: a file that goes while the drive stays connected, a scan in the middle of an import, a large file edited in place, a folder that was renamed, unreadable files, a shifted clock.

Each asserts the exact number of new files, that a second run writes nothing, and that no file was moved, replaced or removed.
