# ADR 040 · The correction of the lens

**2 January 2027** · Under ADR 003, 023, 031, 035, 036 and 038
**Status** · A design, before any code. Another Claude challenged the first version and found twelve faults. This is the second version

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. A correction is a value of an edit. The file is only read.

## What Dave can do after this step

Open a RAW file of a Sony or a Fujifilm camera whose lens bends straight lines or darkens the corners, and have that corrected with the numbers that the camera wrote into the file.

## Where the numbers come from

1. **From the file itself.** Sony and Fujifilm write into each RAW file how far the lens bends at 9 to 16 distances from the middle and how dark it gets there. Nothing has to be fetched, nobody has to recognise the lens, and a new lens works on its first day. A DNG says it in its own way, and the engine applies that already.
2. **Colored edges stay with the engine.** It measures and corrects them in every RAW file by itself. The numbers of the camera on top would correct them twice.
3. **Nikon is left out.** Its newer cameras write such numbers too, but no confirmed way to read them is public. Older ones write none.
4. **Not from a collection, in this step.** The engine can read Lensfun, a free collection that volunteers measured. It is the only way for a file that says nothing. It would have to be fetched, kept up to date and named in the app (CC BY-SA 3.0), and it can take one lens for another. It can follow as a second source behind the same switch.
5. **A JPEG, HEIC or TIFF** was corrected by its camera and gets no switch.

## How

6. **One switch**, *Correct lens*, first in the group *Detail*, and off at first. If the file has no such numbers the group says so. If the page shows a smaller copy that was made before this step, it says *Known when the drive is back*.
7. **Three states are stored apart**: never decided, off and on. Otherwise a later wish of Dave's that new edits start corrected could not tell an edit in which the switch was turned off from one in which nobody looked.
8. **What is stored is the numbers, not a yes**: the maker, the version of Folium's reader, the whole numbers as the camera wrote them, and the curve that Folium fitted. Drawing uses the fitted curve only, so a stored edit looks the same for good. The camera's numbers are there so that a fault of the reader can be found and repaired later with Dave's word, and never by itself.
9. **The curve is defined without the engine**: the distance is 1 at the corner, it leads from the corrected picture to the file, and how much the picture is made larger is a stored number too. An edit gets format 5 only if the switch was touched.
10. **One model each**: `acm` with its three radial terms for the bending and `pa` for the corners. Measured on published numbers of two real lenses and on made up ones: up to 1 pixel off for real lenses at 61 megapixels, up to 3.5 pixels for an extreme made up one. Accepted are 2 pixels at 24 megapixels, in proportion for others, and 3 percent of the light in the corners. The two parts are judged apart, so a file may get one of them. A tighter limit would only pretend: how the camera draws the line between its points is not known, and that alone is up to 0.8 pixels.
11. **Fujifilm's numbers run the other way**, from the file to the corrected picture. They are turned around before the fit.
12. **Where**: Folium puts the correction into the engine's list of steps at the place where the engine corrects a lens, before the color, the masks and the crop, for the page and for the finished picture. A test holds the place, because an update of the engine may move it.
13. **The smaller copy (ADR 038)** is made without the correction and gets the camera's numbers as an extra that may be missing, so that copies of today stay good. Its guide for *Highlights* and *Shadows* is made again after the correction, and the corrected picture is kept while sliders move.
14. **Masks and a crop stay where they are in the frame.** What they lie on moves, for most lenses by less than 1 percent of the width and for an extreme one by up to 5. The page says so beside the switch if there is a mask or a crop.
15. **Presets** never carry it and never change it, like sharpness and noise.
16. **Before** shows the photo without the correction, like all else that an edit does.
17. **Reading** happens only after the engine has opened the file, in the helper that is closed off, and only for these two kinds of files. Exact types and counts, rising distances, no fold in the picture and a limited gain are asked for, of stored values too. Anything else gives no switch. So do crop modes of a camera for which the distances are not proven, such as the APS-C mode of a Sony.

## The order of work

Nothing is stored before the reader has been right on real files, because a wrong guess would stay in stored edits.

1. The reader and the fit, with made up files and published numbers.
2. A try on real files. Where the camera's own switch says that its JPEG was corrected, the corrected picture is laid over the JPEG inside the same file and has to fit better than without. Cameras also write the numbers if that switch is off, and then the JPEG proves nothing.
3. Only then format 5, the switch and the window.

## What is open for Dave

- **The try on real files.** It needs free sample files from the web, or a trial that Dave starts on photos of their own.
- **Whether a RAW file starts corrected.** Most programs do that without a word. It would make every RAW file count as edited from the first look, unless Folium learns to tell the two apart, so it is a step of its own. Off until Dave has asked for it.

## To check

- A made up grid gets straight, with the truth computed in another way than Folium does, for both makers, at each size, on the smaller copy and in the finished picture, and the three agree.
- Files of both makers in both byte orders, with too few, too many and absurd numbers, give no switch and no stop.
- A stored edit of today gives the same picture, byte for byte.
- An edit with the numbers opens the same in a helper that cannot read them from the file.
- A preset leaves the switch as it is, in each of its three states.

## Sources

The tags: [ExifTool, EXIF](https://exiftool.org/TagNames/EXIF.html) and [Fujifilm](https://exiftool.org/TagNames/FujiFilm.html). The formulas are known from free programs and not from the makers: [darktable](https://raw.githubusercontent.com/darktable-org/darktable/master/src/iop/lens.cc), [RawTherapee](https://raw.githubusercontent.com/Beep6581/RawTherapee/dev/rtengine/lensmetadata.cc) and [a discussion with numbers of real lenses](https://discuss.pixls.us/t/sony-raw-chromatic-aberration-correction-model/21153).

| Maker | Tags | Meaning |
|---|---|---|
| Sony | 0x7037 | Count, then the bending at distance (i + 0.5) / (count - 1): 1 + v / 2^14, from the corrected picture to the file |
| Sony | 0x7032 | Count, then the corners at the same distances: brightness 2^(0.5 - 2^(v / 2^13 - 1)) |
| Sony | 0x7031, 0x7036 | Whether the camera corrected its own JPEG |
| Fujifilm | 0xf00b | One value of unknown meaning, 9 or 11 distances, as many values: 1 + v / 100, from the file to the corrected picture |
| Fujifilm | 0xf010 | The same for the corners: brightness v / 100 |
