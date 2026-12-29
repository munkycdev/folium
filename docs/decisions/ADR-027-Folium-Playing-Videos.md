# ADR 027 · Playing videos and Live Photos

**28 December 2026** · Under ADR 001, 006, 007 and 017
**Status** · Dave found in the first look that videos do not play, and was told that this comes next. Everything below is a default.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. A video is only read.

## What it does

1. **A video plays in Quick Look**, also with the lights out. The still comes first, with a button in its middle. The button, a click on the picture and Return play it, and the same pauses it. *Play video* in the inspector opens Quick Look and plays at once.
2. **Nothing plays by itself.** Whoever goes through photos with the arrows would otherwise start sound with each video. Finder does it the other way.
3. **Space still closes Quick Look**, as it does for a photo, and does not pause. The arrows still go to the next photo.
4. **The bar** has the time, a line to drag, the length and a button for the sound. The sound stays off until it is turned on again or Folium is quit, also for Live Photos, which have no button for it. At its end a video goes back to its still.
5. **A Live Photo keeps its picture.** *Live* on the picture, or Return, plays the motion once with its sound, and then the picture is back. It has no bar. An edited Live Photo plays the motion as it was taken, without the edit.
6. **A mark does not stop a video**, so it can be rated while it plays. Another photo, the actual size and closing do, and so does a mark that takes the video out of the view that is shown.
7. **It is read from the archive drive, or from the card during its import.** Without the drive Folium says to connect it. When an import ends while its video plays from the card, it goes on from the drive at the same second. Nothing of a video is kept on the Mac but its still.
8. **What macOS cannot play, Folium cannot play.** That is WebM, and some AVI and older types. The window says so.

A video plays neither in Compare, in the grid, nor in the picker of a card. Trimming, speed and full screen are not built.

## For Dave

The guard refused every player of macOS, because one can also open web addresses. It now has to know the names of the player in one file, `Playing.swift`, and still refuses to give it an address there. Dave answered on 28 December 2026, 5:37 PM Pacific: "One try first". Dave played real videos in a first look (ADR 024) from the branch, and answered the second question at 7:17 PM: "Yes, from now on". The player is in `main` since then.

## How

`AVPlayer` gets the content in parts through the engine, as the still of a video already does. So the one place that reads the drive stays the only one. A video that names other files or web addresses to take its pictures from gets none of them, and AirPlay is off. Folium gives AVFoundation no address of a file, and a card is read only with its permission (ADR 006). Each request is read on a thread of its own, because whoever drags the line asks for another place before the last one has come.

On Dave's Mac a made up video of 1.7 GB took about 110 MB of memory while it played, and no more for being long. AVFoundation asks for about three times as much as it plays and drops the rest. A slow disk could stutter for that. If one does, the parts have to be handed over more slowly.
