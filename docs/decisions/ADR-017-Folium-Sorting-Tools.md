# ADR 017 · Tools for sorting a shoot

**26 December 2026** · Under ADR 007 and ADR 011
**Status** · Dave chose the tools and their place before new screens on 25 December 2026. On 26 December Dave confirmed one verdict per photo. The other details are working defaults that Dave has not reviewed.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy.

## Decided by Dave

"Sorting tools first, then the rest": Compare that picks winners, zoom, a reject mark, an optional step
to the next photo and several undo steps come before new screens. They go beyond the mockup.

"One verdict per photo" (26 December 2026): a photo carries a flag or a rejection, never both. Setting one
takes the other off.

## Defaults

They are built in this order, one at a time, each with its checks first.

### 1. A reject mark

- X rejects the selected photos, and takes the mark back if all of them have it.
- **It is a word about a photo, and nothing follows from it.** The files, their copies, the queue of
  the archive and the state of a backup stay as they are. A rejected photo is still archived like any
  other. There is no command that acts on all rejected photos, and none may be added that removes
  something.
- Flag and rejection exclude each other. Setting one takes the other off, and one step takes both
  back. Not having a flag is no rejection (ADR 007).
- A rejected photo stays in every view, dimmed and with a cross. The filter Rating has "Leave out
  rejected". The sidebar has a place "Rejected" while there are some, so that they are easy to find
  and to take back.
- If a RAW file and its JPEG are one photo, a flag on either counts more than a rejection of the
  other, and a rejection of either is shown. A mark that is given to the pair counts for both files.
  Taking it back returns to each file what it had, also after they were separated.
- If a mark takes the place of flags or rejections, the message says how many.
- A Smart Album can ask for it. Albums that do not ask are not affected.

### 2. A step to the next photo after a rating

- "Next photo after a rating" in the More menu, off at first. Stars, a flag or a rejection on the one
  selected photo then go on to the next one. The message names the photo that got the mark.
- Taking a mark off is a correction and stays. Several selected photos, stars on a tile and Compare
  stay too.
- If the photo leaves the view because of the mark, the photo that takes its place is the next one, so
  none is skipped. Otherwise the next one is the photo that followed before, also when a rating or an
  import has moved it. At the end the message says that this was the last photo.
- A key that is held marks one photo. Only the arrows repeat.

### 3. Several steps back

- Photos and albums share one list of the last 100 changes. Command-Z goes through it, and the
  message after a change has a button Undo. The list lasts until Folium quits. The message says what was
  taken back.
- Taking a mark back returns to its photo if that is in the view.
- A new album can be taken back. It is put away, and can still be brought back.
- A change that cannot be taken back, such as an answer about a pair, ends the list, so that an older
  one is never taken back in its place.

### 4. Compare that picks winners

- The photo on the left is kept, and the one on the right challenges it. The arrow keys bring in the
  next or the previous challenger. Return keeps the challenger, and the next photo comes that has not
  lost yet. Command-Z takes a pick back like any other change.
- With several photos selected, only these take part. With one, all photos around it do, at most 500
  in each direction.
- Keys mark the side with the copper frame, at first the right one. Tab changes it, and each side has
  buttons of its own. After the last photo the frame is on the winner, and Return changes nothing more.
- Closing Compare after a pick leaves only the winner selected. Without a pick the selection stays.
- **Nothing is marked by itself.** Losing a comparison is no rejection.

### 5. Zoom

- Z changes between the whole photo and its actual size, one pixel of the photo for one pixel of the
  screen. A drag moves it, and so do Shift and the arrows. The place stays for the next photo, and both sides of Compare share it.
- Actual size needs the original. The verified copy on the archive is read while the drive is
  connected, and nothing of it is written or kept. Of a RAW file without a JPEG beside it, the JPEG that
  the camera has put inside is shown. The window calls it that and says how many pixels it has, and
  does not call it the actual size, because it can be smaller than the photo.
- Whatever has fewer pixels than it says, such as a RAW file that macOS shows only as a preview, is
  called a preview. A photo that is passed quickly is not read.
- Without the drive the window says that this is a preview, and what to connect. A preview never
  passes for the original (ADR 007).

## What Folium does that Dave did not specify

Dave asked on 25 December 2026 for a log of such choices, because functional decisions surprise more
than faults do. The first ones here are the most likely to surprise, or the hardest to change later.

| When | Folium | Because | To change it later |
| --- | --- | --- | --- |
| You reject a photo | Shows it dimmed everywhere, and hides it nowhere | Hiding looks like losing. A filter and a place in the sidebar find them | Easy, a rule about views |
| You reject a photo | Keeps archiving it like any other | A mark must never decide about a copy | Hard to change safely, touches the preservation rule |
| You reject a flagged photo, or flag a rejected one | Takes the other mark off | A photo that is both means nothing | **Hard, stored data.** Photos marked until then have lost one |
| A RAW is flagged and its JPEG is rejected, and they become one photo | Shows it as flagged | The kinder mark wins, as with stars | Easy to show differently |
| You mark a RAW and JPEG pair | Gives both files the mark | It is one photo. Separated later, both have it | **Hard, stored data** |
| Albums and Smart Albums meet rejected photos | Keeps them in, unless the rule asks | An album is not a verdict | Easy at first, harder once albums rely on it |
| A photo loses in Compare | Marks nothing | Losing to one photo is no verdict | Easy |
| You close Compare after a pick | Leaves only the winner selected | The next key is meant for the winner | Easy |
| You press the same star again | Takes it off, also while going through a shoot | As the stars in the mockup do. On a second pass, confirming a rating therefore clears it | Easy |
| You sort in Unrated and reject a photo | Leaves it there | A rejection is no rating. The pile of undecided photos does not get smaller by rejecting | Easy |
| "Next photo after a rating" is on | Also goes on after a flag or a rejection, also after a click in the inspector, and stays on when Folium starts again | One switch for one habit | Easy |
| You take back one step too many | Has no way forward again | Not built | Moderate |
| You answer whether two files are one photo | Ends the list of steps back | The answer has no way back yet, and an older step must not pass for it | Moderate |
| You compare one photo | Lets up to 500 photos on each side take part | A burst has no borders that Folium knows yet | Easy |
| You take a mark off, with "Next photo after a rating" on | Stays on that photo | It is a correction | Easy |
| You take a change back | Jumps to the photo it was about | You should see what changed | Easy |
| You take back a new album | Puts it away instead of deleting it | Nothing in the catalog is deleted | Easy |
| You quit Folium | Forgets the steps back | Old steps would surprise after a pause | Moderate, needs the catalog to keep them |
| You look at a RAW in its actual size | Shows the camera's JPEG inside the file, and says so with its pixels | Folium has no RAW rendering of its own yet | Changes with the Edit module |

## Reviewed before it merges

On 26 December 2026 two separate agents reviewed it, one the code and one the choices and the use.
[Working-method.md](../reviews/Working-method.md) has the count. What could mark the wrong photo, lose
a mark or claim too much is repaired, each with a test. The rest is listed here:

- A place "Undecided", for photos without a star, a flag or a rejection.
- With going on switched on, the same star again confirms and goes on, and 0 clears.
- Z opens at the pointer instead of the middle.
- Keep the last originals in memory, and read the next one early.
- One key that keeps the right photo and rejects the left one.
- A way forward again after a step back, and a way back for the answer about a pair.
