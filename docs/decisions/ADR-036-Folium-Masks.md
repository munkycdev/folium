# ADR 036 · Masks in Edit

**2 January 2027** · Under ADR 003, 021, 023 and 035. Everything in those stands unless this says otherwise.
**Status** · Challenged by a separate Claude before its code, and corrected (*Challenged*, below). Built. The window checks are in `docs/acceptance/masks.json`.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. No edit writes into a photo, beside it or onto the archive drive.

## What Dave can do after this step

Change a part of a photo by itself: darken a sky with a **gradient**, lift a face with an **oval**, or **paint** over what should change. Each of these is a mask with sliders of its own. It can be moved, turned, made larger, painted on and off, inverted, switched off, copied and taken away, in this photo and at any time later. That is *Selective adjustments* of ADR 003. Masks that find a sky or a person by themselves are for after version 1, as ADR 003 says.

## What is stored

1. **Format 4 adds one name, `masks`**, a list. It follows the rules of ADR 035: written only if there is one, and a state without any is stored as today. Masks only add up, so their order is that of the list on the page and changes no picture.

| In a mask | Values | Left out when |
| --- | --- | --- |
| `id` | a random number from 1 to 2^53, so that none comes back after *Undo* and no other program is likely to have it | never |
| `name` | as the photographer calls it, or what Folium gives it (*Gradient 1*), so that it keeps its name when another one goes | never |
| `line` or `oval` | a line has from and to. An oval has its middle, half its width, half its height, an angle in tenths of a degree, and how much of it is soft, 0 to 100 | it is only painted |
| `strokes` | the numbers of its strokes, in order | there are none |
| `off`, `inverted` | | false |
| `amount` | 0 to 100, how much of the sliders counts | 100 |
| `set` | the sliders of this mask | they are all 0 |

2. **Places are counted in hundred-thousandths of the width of the photo as it is held**, both across and down, before the quarter turns, the angle and the crop of ADR 035. This is how the engine has them. So a mask stays on the face that it was drawn on when those change, and means the same at every size (ADR 004).
3. **Each stroke is stored once**, in a table of its own: its file, its radius, softness, strength, whether it takes away, and its points. A state names the strokes that it has. Each step of *Undo* stores a whole state for good (ADR 023), so strokes inside of it would grow with their square: 300 of them come to about 100 MB, and each step of a slider after that to 0.7 MB more. A stroke is never changed or removed, also if no state names it. It is stored in the same transaction as the first state that does. Recovery points contain the table (ADR 009).
4. **A stroke is thinned when it is let go.** Points are left out as long as the line stays within a twentieth of the radius of where it was. If more than 500 are left, it is thinned more coarsely. It is never split, because both parts would paint the place where they meet. A photo has at most 20,000 points, and the page says so before a stroke is lost.
5. **The instructions of the engine do not repeat Folium's masks.** They are stored without them, and the helper adds them from Folium's values each time. So it is never in question which masks in them are Folium's: none. Masks that are there came from somewhere else. They go on unchanged, as raw text, also what the engine does not know in them, and the page says that the photo has such masks. The engine counts 16 in all, with those that are off, so Folium offers 16 less theirs.
6. An older Folium says of format 4 that a newer one has made it, and changes nothing.

## What the sliders of a mask do

7. They are exposure, contrast, highlights, shadows, whites, blacks, temperature, tint and saturation, with the names, ranges and steps of the page, and *Amount*. They add to those of the whole photo, **and the sum has the ends of the engine**: highlights and shadows end at two stops either way, whites at two stops above, temperature at 12,000 K. Where the whole photo is at +100 already, a mask can take back and add nothing. Saturation multiplies: -100 in a mask leaves half of the color if the photo is at +50, and +100 brings color back into a part of *Silver print*. Tests hold these sums.

## The helper

8. **Painting has to keep up with the hand.** The engine paints all strokes again for each picture: 36 ms for a sketch without a mask, 1.6 s with 50 long strokes. So the helper keeps one painted plane for each mask and adds only the new points, which takes about 2 ms each. For the picture it hands the engine these planes in place of the strokes. Only the finished picture is made from the strokes themselves, and a test holds both together to one step of 255. Masks that are off or do nothing are not handed over at all.
9. The mask that is painted also keeps its last 6 steps, up to 12 MB each, and the others only what a picture needs. The page sends a stroke once, when the photo is opened or when it is painted, and after that only its number. While one is painted it sends the new points. So no message grows with what was painted before. The helper refuses more than the limits above and goes on.
10. An answer with a picture can bring **what the open mask covers**, one byte for each pixel, for the veil on the page. It comes from the same planes.
11. An answer says how a place on the picture leads to a place on the photo, as six numbers, because a mask is drawn where the pointer is, also on a photo that leans, is turned and is cropped. If instructions of another program correct the perspective, six are not enough. Then masks can be seen and set, and not drawn.
12. In a sketch the white balance of a mask has to start from the light that the page shows, and not from that of the camera, as it would today. Otherwise its color jumps when the slider rests.

## The page

13. Below *Detail* comes one more group, *Masks*, folded at first. It has three buttons, *Gradient*, *Oval* and *Brush*, and below them the masks as rows, the last one on top. A click on a row opens it: its sliders appear below it and its handles on the photo. Another click or Escape closes it. Only one is open.
14. *Gradient* and *Oval* wait for a drag on the photo, which draws the mask, and open it. A click without a drag makes none, and Escape ends the waiting. *Brush* makes an empty mask that is ready to be painted. **A mask that does nothing does not make the photo an edited one.**
15. **On the photo**, a gradient shows its two lines and the one in the middle: the middle moves it, a line makes it softer or harder, and a handle turns it. The handle that turns stands beside it, and on the other side or inside where the window ends. An oval shows its edge: its inside moves it, its four handles change its size, and one turns it. Shift keeps the angle in steps of 15 degrees, and an oval round. **What was painted on a gradient or an oval stays where it is**, because it follows the photo: a roof is where it was.
16. **The brush** has a size, a softness and a strength, and *Paint* or *Take away*. Option switches between these two while it is held, and the brackets change the size. It works on each kind of mask, so a gradient over a sky can be taken off a roof. *Paint* always means more of the mask, also in an inverted one. The engine inverts after the strokes, so there the page stores the opposite. An inverted mask that has neither a shape nor a stroke covers nothing, and not everything.
17. **A red veil** shows what the mask covers while it is drawn or painted, as long as the mask changes nothing yet, and with the key O or a switch at any time. While a slider is held it is gone. It is never in the picture itself.
18. Each drag that is let go is one step of *Undo*, as everywhere. A slider of a mask works like the others.
19. A row has a menu: *Rename*, *Invert*, *Switch off*, *Duplicate*, *Remove*. Removing takes the mask out of the edit only, and *Undo* brings it back.
20. *Before* shows the photo without masks. A preset leaves the masks as they are, because they belong to this photo. *Reset* takes them away with everything else.
21. **Keys while a mask is open:** Escape closes the mask before it leaves the actual size or Edit, and the arrow keys move a gradient or an oval and do not go to another photo. A mask that is only painted cannot be moved, and the page says so then. At the actual size a drag paints or draws, or moves what it takes of the mask, and beside that the photo. While a mask is painted or drawn the photo moves with the space bar held or with Shift and the arrow keys. Until the exact part is there, a stroke shows on the enlarged sketch. While the crop is set no mask is open.
22. VoiceOver can choose, switch off, invert, rename and remove a mask, set its sliders, and move a gradient or an oval with the arrow keys. To draw or paint is not possible without a pointer, and the three buttons say so to VoiceOver.

## Not in this step

- Limiting a mask by brightness or color. The engine has it, ADR 003 does not ask for it, and it is the first thing to add.
- Sharpening, noise and haze in a mask, masks in presets, and copying them to another photo.
- Masks that find a sky or a person by themselves are for after version 1 (ADR 003).

## Challenged

A separate Claude tried to break the first draft against the code of Folium and of the engine, with a probe on made up RAW files. It found nine points, and all are repaired above. The largest: painting would have stood still after some dozens of strokes, and the catalog would have grown by 100 MB for one photo that was painted a lot. Two long masks could have made a message so large that the helper ends each time the photo is opened. *Paint* on an inverted mask would have taken away. Masks of another program would have lost what the engine does not know. And color in a mask would have jumped when a slider rests.
