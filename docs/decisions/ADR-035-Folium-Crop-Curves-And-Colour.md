# ADR 035 · Crop, curves and color in Edit

**1 January 2027** · Under ADR 003, 021 and 023. Everything in ADR 023 stands unless this says otherwise.
**Status** · Challenged by a separate Claude before its code, and corrected (*Challenged*, below). The crop is built first.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. No edit writes into a photo, beside it or onto the archive drive.

## What Dave can do after this step

Straighten a photo, turn it by quarters, move and resize the crop, and use what ADR 003 asks for version 1 besides masks: whites and blacks, tone curves, ranges of color, grading of shadows, midtones and highlights, sharpening and noise reduction. The engine has all of it. This step gives it names, controls and a place in the catalog.

It comes in two changes: first the crop, then the rest.

## What is stored

1. **Folium's own values get more names, and nothing else changes.** The tables of ADR 023 stay. The eight values of today are always written, as now. A new one is written only when it is something, and one that is missing is nothing. **Each addition gets the next number of the format, and a state is stored with the lowest one that can say it.** So a state without the new values is, byte for byte, what Folium stores today. An older Folium says of the others that a newer one has made them, and changes nothing. No stored row is converted.
2. All numbers are whole, as before, so none moves by being stored. What a value does at its end is part of its meaning. Changing that needs another name.

| Value | Range | Engine at the end of the range | Nothing is |
| --- | --- | --- | --- |
| **Format 2, the crop** | | | |
| `angle` | tenths of a degree, -150 to 150, above zero clockwise | 15 degrees | 0 |
| `turns` | quarter turns clockwise, 0 to 3, before the angle | | 0 |
| `crop` | `x`, `y`, `w`, `h` in hundred-thousandths of the photo as it stands after `turns` | | the largest of its shape around the middle |
| `ratio` | as today, and `free` | | `as-shot` |
| **Format 3, light and color** | | | |
| `whites` | -100 to 100 | 2 stops | 0 |
| `blacks` | -100 to 100 | 0.3, all that the engine takes | 0 |
| `curves` | for all colors, red, green and blue: 2 to 16 points from 0 to 1000, each further right than the one before | the same, from 0 to 1 | a straight line |
| `ranges` | red, orange, yellow, green, aqua, blue, purple, magenta, each with hue, saturation and brightness, -100 to 100 | 30 degrees, no or double saturation, 1 stop | 0 |
| `grading` | shadows, midtones, highlights, each with a hue of 0 to 359 and a strength of 0 to 100, and a balance of -100 to 100 | the whole range of the engine | no strength anywhere, whatever hue and balance say |
| `sharpness` | -100 to 100, and from 0 for a picture that is no RAW file | below 0 the ten steps of the engine's sharpening one after another, above 0 its sharpening of the finished picture, up to 150% | 0: as the engine starts this file |
| `noise` | 0 to 100, RAW files only | twice the engine's own strength | 0: as the engine starts this file |

3. **The crop is where the person put it.** It is stored as it was drawn and not as a distance from the edge, so it means the same at every size of the picture (ADR 004). A turned photo reaches beyond the upright one, so a good crop can begin below 0 and end above 100,000.
4. **One place decides the crop**, at the full size of the photo, for the sketch, the exact picture and the finished one. The engine refuses a crop that leaves the turned photo by a hundredth of a pixel, and then takes another one from the middle. At a smaller size that happens to good ones as well. So the helper first draws in what overlaps by rounding, which moves an edge by less than a pixel, and hands the engine a crop that is decided.
5. **Nothing means: as the engine starts this photo.** A JPEG starts without sharpening and a RAW file with it. While `sharpness` and `noise` are nothing, the stored instructions keep what they have, so that another release of the engine with other starts does not change an old edit.

## The helper

6. An answer with a picture also says which part of the photo it shows: the size of the photo as it stands, and the crop that was used. So the page can begin to move a crop that nobody set, also that of a camera that frames its RAW files, and the arithmetic of the engine exists once.
7. A request can ask for the whole turned photo, with what it does not cover in black. That is the picture behind the frame while the crop is set. It is never stored and never a finished picture. The page remembers of each picture whether it is one.
8. A request can ask for a part of the picture at its actual size. Only what can be seen is made and sent.
9. A sketch starts from the whole photo at a reduced size, however small the crop is, and gets more pixels for a small one. Otherwise the engine would develop the whole RAW file for each step of a slider. By the challenger's arithmetic it does that today for 4:5 on an X-T5.

## The page

10. The panel stays as the mockup has it. Under the four shapes come *Straighten*, two buttons for a quarter turn, and *Adjust crop*. Below *Crop* come four more groups, folded until somebody opens them: *Curve* with whites and blacks, *Color ranges*, *Color grading* and *Detail*.
11. **Adjust crop** shows the whole photo with the frame over it and what falls away darkened. Its corners and edges can be drawn, and inside it moves. It keeps its shape, and *Free shape* lets it go. Return or *Done* ends it, Escape takes back what was done since it began. Each drag that is let go is one step of *Undo*, as with a slider.
12. **The frame never leaves the photo.** A drag goes as far as it can and then along the edge. If the photo is straightened under a frame, the frame moves inwards by as little as it must and keeps its size. Only if it is too large for every place does it get smaller. While the same drag goes back, so does the frame.
13. A quarter turn takes the crop along. With 4:5 and 16:9, which have one direction, it starts again around the middle.
14. Choosing another shape keeps the middle of the frame that is there and its area, moved or smaller if that does not fit. While nobody has moved the frame, each shape is the largest around the middle. *As shot* takes the crop away and brings the whole photo back. Switching *Free shape* off gives the frame the shape of the photo again, in the same place.
15. *Before* has the same crop, angle and turns as *After*.
16. A preset changes light and color, also the new ones, and leaves the crop, the turns, the angle and what is under *Detail*.
17. *Reset* takes back everything.
18. Sharpening and noise can be judged only at the actual size. Z and a button in the bar show it, and a drag moves the picture. A picture that is smaller than half of the finished one leaves out the sharpening above 0, because it would show it too strong. Noise reduction exists for RAW files only, because the engine measures it on the sensor. The page says so for the others, and sharpening starts at zero for them.

## What Dave did not specify

- While the crop is set, the arrow keys move the frame by a hundredth of the photo, each press one step of *Undo*, also one that is held. They do not go to another photo. Another photo in the strip still opens with a click, and the crop stays as it is then.
- Escape takes back the frame, the shape, the turns and the angle, in one step that *Undo* brings back. A version that was opened meanwhile, *Reset*, and what *Undo* took back from before stay as they are. Light and color that were changed meanwhile stay.
- *Lights out*, *Before* and the split view end the setting of the crop and keep what was set.
- No side of the frame gets shorter than a twentieth of the shorter side of the photo.
- The new rows push *Save version* and *Export…* at the end of the panel below the edge of a window, also of one that is 1000 points high. One scrolls to them. *Save version* is also on the left, and ⇧⌘E exports from anywhere.
- The histogram leaves out the black around a whole photo that leans.
- A click in the curve makes a point there, or on the line if that is near. A double click takes a point away, and puts an end back into its corner. A point never passes its neighbour, and a curve has 16 at most. A click right above or below a point, where there is no room for another, does nothing. A curve is made straight by taking its points away or with *Undo* and *Reset*.
- The curve of all colors comes after those of red, green and blue, as in the engine.
- A hue has a slider and not a wheel. Under each slider lies the color that it leads to. A hue without strength changes nothing, and is kept until somebody gives it some. So is a point that lies on the straight line. Such a photo counts as unchanged, and an older Folium still calls it newer.
- A small dot marks a range of color that was changed. Nothing marks a folded group that was.
- At the actual size the page shows the photo with its changes only. *Before*, the split view, *Lights out*, the frame of the crop and another photo lead back to the whole photo, and so does Escape, which then does not leave Edit. Shift and the arrow keys move the part, as in Quick Look. From *Before*, the split view, *Lights out* and the frame of the crop, Z leads to the actual size of the photo with its changes. A quarter turn or another crop shows another part of the photo.
- While light or color change at the actual size, the page shows the small picture enlarged until the exact part is there. Only for sharpening and noise does the last part stay, because the small picture could not show them.

## What does not work yet

**The correction of the lens.** ADR 003 asks for it, and ADR 023 said that a RAW file starts with it. That was wrong: the engine corrects a lens only from a collection of lens data that Folium does not hand it. It needs a design of its own, because it would change the picture of every stored edit. Until then only what a DNG says about its own lens is applied.

Masks are the next change and get their own design. Perspective, a level drawn by hand, clarity and haze exist in the engine and are not asked for by ADR 003. They are not offered.

## Challenged

A separate Claude tried to break the first draft against the code of Folium and of the engine, before any code. It found ten points, and all are repaired above. The largest: the crop would have jumped to the middle while a slider moved, for about half of the tilted crops that it tried. Switching off the lens correction would have switched off nothing. Sharpening had a range and no meaning. Writing the values of a RAW file into a JPEG would have sharpened it twice. And a literal reading of *left out while it is nothing* would have made every new edit unreadable for an older Folium.
