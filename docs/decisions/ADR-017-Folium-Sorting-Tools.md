# ADR 017 · Tools for sorting a shoot

**26 December 2026** · Under ADR 007 and ADR 011
**Status** · Dave chose the tools and their place before new screens on 25 December 2026. The details are working defaults that Dave has not reviewed.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy.

## Decided by Dave

"Sorting tools first, then the rest": Compare that picks winners, zoom, a reject mark, an optional step
to the next photo and several undo steps come before new screens. They go beyond the mockup.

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
  other, and a rejection of either is shown. Separating them gives each its own mark back.
- A Smart Album can ask for it. Albums that do not ask are not affected.

### 2. A step to the next photo after a rating

An option, off at first. Stars, a flag and a rejection by key or in Quick Look then move on to the
next photo if one photo is selected. If the photo leaves the view because of the mark, the photo that
takes its place is the next one.

### 3. Several steps back

Photos and albums share one list of the last 100 changes. Command-Z goes through it, and the message
after a change has a button Undo. A change that cannot be taken back ends the list, so that an older
one is never taken back past it.

### 4. Compare that picks winners

The photo on the left is kept, the one on the right challenges it. The arrow keys bring in the next
or the previous challenger among the photos compared, or around the photo if only one was selected.
Return makes the challenger the kept one. Stars, flag and rejection work for either side.

### 5. Zoom

Z changes between the whole picture and its actual size, in Quick Look and in Compare, where both
sides move together. Actual size needs the original. It is opened for reading only, while the drive is
connected. Otherwise the window says that only a preview can be shown, and never passes one off as
the original (ADR 007).
