# ADR 040 · The correction of the lens

**2 January 2027** · Under ADR 003, 023, 031, 035, 036 and 038
**Status** · A design, before any code

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. A correction is a value of an edit. The file is only read.

## What Dave can do after this step

Open a RAW file whose lens bends straight lines, darkens the corners or leaves colored edges, and have that corrected in the way the camera does it for its own JPEG.

## Where the numbers come from

1. **From the file itself.** Sony and Fujifilm write into each RAW file what their own JPEG corrects: how far the lens bends at some distances from the middle, how dark it gets there, and how far red and blue are off. A DNG says it in its own way, and the engine applies that already. Nothing has to be fetched, nobody has to recognise the lens, and a new lens works on its first day.
2. **Not from a collection, in this step.** The engine can read Lensfun, a free collection that volunteers measured. It is the only way for a file that says nothing, such as one of a Nikon SLR. It would have to be fetched, kept up to date and named in the app (CC BY-SA 3.0), and it can take one lens for another. It can follow as a second source behind the same switch.
3. **A JPEG, HEIC or TIFF** was corrected by its camera and gets no switch.

## How

4. **One switch**, *Correct lens*, as the first thing in the group *Detail*. It is there only if the file has the numbers or if the edit has them stored. Otherwise the group says *This file has no lens data*.
5. **What is stored is the numbers, not a yes.** The adjustments get `lens` with the values of the engine's own models: bending, colored edges, corners. So a stored edit looks the same for good, also if Folium reads the file better later, and also on a smaller copy of the photo. It gets format 5 only if it is used. An older Folium then says that a newer one made the edit, as before.
6. **The engine's own models.** The camera gives about ten points of a curve. Folium finds the curve of the engine that fits them best, and takes it only if it is nowhere further off than half a pixel of the full picture, or 1 percent for the corners. If not, there is no switch for this file, and the log of a check says why. So the engine goes on drawing, and masks, crop and the actual size go on fitting together.
7. **At the place where the engine corrects a lens**: after the pixels have become a picture and before every mask, crop and color. The corners of the corrected picture are filled by making it a little larger, as the engine does by itself.
8. **The smaller copy (ADR 038)** is made without the correction. It is corrected when it is opened, by the same function and the same numbers, which do not depend on the size.
9. **Masks and a crop stay where they are in the frame** when the switch changes. What they lie on moves by some pixels, at most about 2 percent at the edge. The page says so beside the switch if there is a mask or a crop.
10. **Presets** never carry it. It belongs to the lens, and not to the look.
11. **Before** shows the photo without the correction, like all else that an edit does.

## What is open for Dave

**Whether a RAW file starts corrected.** The camera's JPEG and most programs do that without a word. Folium's Edit has shown RAW files uncorrected until now. Stored edits never change by themselves in any case. Proposed: new edits of a RAW file start with the switch on, because then it looks like the JPEG beside it. Until Dave has answered, the switch starts off.

## What cannot be known without real files

The places and the units of these numbers are not documented by Sony or Fujifilm. They are known from free programs. Made up files show that Folium reads what it expects, and not that a camera writes that. So before this counts as finished it is tried on real files: the corrected picture is laid over the camera's own JPEG of the same moment inside the same file, and both have to fit better than without the correction. That needs either free sample files from the web or a trial that Dave starts on photos of their own. Both need Dave's yes.

## To check

- A made up RAW file with known numbers gets a grid straight, at each size, on the smaller copy and in the finished picture, and the three agree.
- Files of both makers in both byte orders, with too few, too many and absurd numbers, give no switch and no stop.
- A stored edit of today gives the same picture, byte for byte.
- An edit with the numbers opens the same in a helper that cannot read them from the file.
