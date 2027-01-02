# ADR 038 · Editing while the drive is away

**2 January 2027** · Under ADR 003, 004, 013, 021, 023, 035 and 036. Everything in those stands unless this says otherwise.
**Status** · Designed, challenged by a separate Claude and corrected. In work.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. What this keeps on the Mac is a smaller copy for editing. It is no original, it never counts as a copy of one, and Folium never says that a photo is safe because of it.

## What Dave can do after this step

Open a photo in Edit while the drive is away, and go on working: light and color, curves, crop, masks, presets and named versions. The page shows a smaller copy. The work belongs to the original, and the finished picture is made from that when the drive is back.

## What is kept

1. **One small original for each file**, of every type: the photo right before its light and color, as the quick pictures of the page have it, at most 2048 pixels long. White balance, the repair of bright parts and everything else that needs all pixels is done by then. Parts that are brighter than white stay as bright as they are, so *Highlights* and a darker exposure bring them back.
2. It holds square roots of light in 12 bits without loss after that, and what the engine has found out about the file: its starting values, full size, camera crop, light, and the camera's colors. Measured with made up noise it takes 6 to 9 MB, against 25 to 55 MB for a RAW file.
3. It lies in the file of the small pictures (ADR 013), not in the catalog, with the checksum of the original it was made from. It can be made again at any time. Small originals may take 5 GB of the 20 GB of that file, and the other small pictures leave that room to them. When it is used up no more are made, and none is removed for another.
4. A file with a tone map of its own (an iPhone's ProRAW) gets none. Without the drive Edit says that this photo needs its original.
5. **Which photos get one:** each that is opened in Edit, once the page rests. After that, in the background, those in the Lightbox, then those with the pick flag, then those with four or five stars, the latest first. One at a time, only with the original there and the Mac plugged in, and after all small pictures.

## The page without the drive

6. Edit opens as always. A line above the photo says *The drive is away. You are editing a smaller copy.*
7. **Same instructions.** What is stored is, letter for letter, what the original would have given.
8. **Sharpening, noise and actual size are off** and say that they need the original. Values that were set before stay and are not shown in the picture.
9. A version can be saved, named and chosen. Its finished picture waits for the original, as it does for a version whose drive was unplugged. The helper refuses to finish a small original, so no small picture can ever pass for a finished one.
10. Which of the two the page shows is decided when a photo opens. When the original can be read again, the line says *The original is here* with the button *Use the original*. Nothing changes under the hand.
11. If only the JPEG of a pair can be opened, the page says that the RAW file is away and offers the JPEG by its name. It never takes it silently.
12. If the file on the drive has other content by then, the work stays with the old content, as in ADR 023.

## Not in this step

- *Make available offline* for an album, with its count of what is ready (ADR 004).
- An export that waits for the original. It belongs to the export in the installed app.
- Lens correction, which does not exist yet. If it comes, it has to be done before a small original is made or kept out of it.

## What the helper does

*Shrink* returns the small original of the photo that is open. The steps before it are there already, and the rest happens beside the sliders. *Restore* opens one in place of a photo. Each has a mark, a form, a checksum and the release of the engine. One that is damaged, of another form or of another release is refused and made again with the drive.

## What was tried first

- A small RAW file without white balance and development. The challenge found that bright parts, hot pixels and mixed light come out differently, because those steps need every pixel.
- The preview of 2560 pixels for JPEG files. It has lost what is brighter than white and has other colors than the file.

## How it is checked

- `develop/tests/small.rs`: the same text for 30 settings with eight kinds of camera and a picture, among them X-Trans, all ways to hold a camera, strong gains, and parts above white. The pictures differ by 0.02 of 255 steps on average, by 0.5 in a crop that shows half the photo, and 99 of 100 pixels by at most 4. With the light above white cut off, the test fails.
- A damaged, cut or exchanged one never opens.
- The catalog: another content, another release and a full share of the room, and which photo comes next. The page without a window (`SmallOriginalTests`): a version made without the drive waits and is finished from the original, an export changes to the original by itself if that is back, a damaged small original is as if there were none and is made anew, and a pick that was never opened gets one.
- `docs/acceptance/away.json`: six window checks, written before the page.

## What Dave did not specify

| In use | Why |
|---|---|
| Folium decides which photos get a smaller copy: what was open in Edit, the Lightbox, picks, four and five stars, and what was edited before | Each takes 6 to 9 MB, so not every photo of a large library can have one. Choosing an album for this comes later |
| At most 5 GB, about 600 to 800 photos. Then no more are made, and none gives its place to another | Nothing is removed by itself, not even what can be made again |
| They are made in the background only while the Mac is plugged in | The same as for suggested tags |
| When the drive is back, the page stays with the smaller copy until the button is pressed | The picture would change under the hand |
| *Export*, or the pictures for a shared album, change the page to the original by themselves if it is there. An open crop or mask is closed by that, and by the button | They need the original at once, and what was set goes with it |
| Sharpening, noise and the actual size cannot be used | The smaller copy has too few pixels to judge them |
