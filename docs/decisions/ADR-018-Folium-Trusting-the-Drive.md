# ADR 018 · What Folium may believe about the drive, and when a photo appears

**26 December 2026** · Parts 1 and 2 are built and repair faults against rules that Dave has already set. Part 3 adds stored data and waits for Dave: a design, not built. A separate agent challenged the first draft and found twelve weak points. This version settles them.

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

This part waits for Dave.

**Cards.** Without the drive, Folium reads the approved files once from the card, learns their content and facts, and makes the small picture. The photo is then complete in every way except that it has no copy.

- A new state, *Read, not copied yet*, is stored for it.
- The copy reads the card again. If the content differs from the first time, Folium stops, says so, and keeps the first entry as not archived. It never makes a second photo out of it.
- *Keep the card* belongs to the photo, not to the import. Using the card for the next shoot cannot make the sentence disappear.
- The small picture may be the only one left if the card is erased too early. It is then no longer something that can be made again, so it joins the recovery copies of the catalog, at the larger size.

**Cloud sources.** Reading a whole library to show it would download everything. There a photo needs a place in the catalog before its content is known. When the content arrives and turns out to be a photo that Folium already has, the two have to become one. This needs its own design before a real OneDrive account.

## What this means for Dave

| When | Folium | Consequence | To change it later |
| --- | --- | --- | --- |
| The drive returns | Lists it before copying | A wait before the first copy. Folium's own share is about 11 seconds for 500,000 files. How long a real drive takes to list them is **not measured** | Easy |
| You delete a photo from the drive yourself | Copies it again if a source still has it, and *Archive status* says so for 30 days | The drive cannot be thinned out by hand. That follows from the rule never to mirror a deletion | Easy |
| More than 20 files are gone or changed at once | Asks before it copies anything. *Needs you* stands beside the drive in the sidebar | Nothing is archived until you answer | Easy |
| Another program writes into many photos on the drive, such as keywords | Asks, because the originals are no longer there. *Go on* fetches them again from a source that has them, beside the edited files | Both are kept, so the drive holds more files than before | **The extra files stay**, because nothing is ever deleted |
| All dates on the drive shift, for example with the time zone | Reads every copy again, in the background. Until then it says *to check*, not *verified* | For a drive of several terabytes this takes many hours. Cards still go first | Easy |
| You import a card whose photos are all archived | Reads every copy on the drive once, unless it has read or written it since the drive was connected | That import takes about as long as a first one | Easy |
| Part 3: you import a card on a trip | Reads the card then, and again for the copy | The card is read twice, and its photos can be rated at once | Moderate |
| Part 3: you erase that card before the drive returns | Has a picture and your ratings, and no original | Folium has to say *Not archived yet, keep the card* until the copy is verified | **Cannot be undone.** The original is gone |

## Chosen while building, not asked for

| What you see | Why | To change it later |
| --- | --- | --- |
| Folium looks at the drive when it starts, not only when you press *Scan* | Otherwise an import begins with an old picture of the drive | Easy |
| The question about many missing files, or folders that cannot be opened, has one button, *Go on*. *Stop* leaves everything as it is | The other answer is to do nothing | Easy |
| Your *Go on* for folders that cannot be opened is good until the drive is disconnected or Folium quits | You can change your mind without looking for a list of old answers | Easy |
| A drive that cannot be listed although it is connected says so, and offers *Look again* | Before, Folium asked to connect a drive that was there | Easy |
| *Check now* and *Try again* at a source do not list the drive again | It would delay the answer by the length of a list | Easy |
| *Archive status* says how many files on the drive nobody has read yet. *Scan* reads them | A list alone does not show what is in them | Easy |
| The finished import in the list still says how many files were verified that day, although copies may have been lost since | It is a record of that day. The count under *Archive* is the current one | Easy |
| A lost photo keeps its page. *File locations* there names the card it was read from | Folium does not ask for the card by itself | Easy |

## Not decided here

- Whether photos that are only on the drive are read and shown without pressing *Scan*. Until then the button stays, and Folium says how many files it has not read.
- What joins when two cloud entries are one photo: ratings that differ, a rejection, or an earlier answer to keep them apart.

## How it is proven

The guard has no request for listing a drive or reading from one, and it refuses what it does not know. So a change to the guard comes first, by itself and for Dave to review: two requests that can only read, `archive-list` and `archive-read`, recorded like all others. Without it the guard could not judge the new code, and the engine must not get a way around it.

Scenarios with synthetic files, each seen to fail first:

1. A drive that was never scanned holds the photo under another name, in the Trash, and as a `._` file.
2. A copy is moved, removed, cut short, or edited with the same size and date.
3. The drive leaves in the middle of the list, and a file moves meanwhile.
4. A folder cannot be opened. The mount folder is empty. All but one file is gone.
5. Copies are gone while the source is connected, away and later back, and on a card.
6. Every date on the drive shifts by an hour.
7. Folium stops between any two steps.

The figure for 500,000 files comes from `cargo run --release -p folium-catalog --features synthetic --example scale -- 260000` in the cloud: 11.2 seconds to record 493,735 files, of which 0.9 seconds compare them with the catalog.

The scenarios passed while two separate reviewers found more than 20 further faults. `crates/folium-headless/tests/drive.rs` holds a test for each one in the engine: a file that goes while the drive stays connected, a scan in the middle of an import, a large file edited in place, a folder that was renamed, unreadable files, a shifted clock.

Each asserts the exact number of new files, that a second run writes nothing, and that no file was moved, replaced or removed.
