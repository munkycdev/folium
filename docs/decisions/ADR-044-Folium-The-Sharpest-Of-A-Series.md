# ADR 044 · The sharpest of a series

**2 January 2027** · Under ADR 005, 007, 011, 017, 034 and 042
**Status** · Put off on 2 January 2027, before any code. A separate Claude tried it with made up series and found that it helps only where the scene stands still. What follows *Why it was put off* is the design as it was proposed

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. A suggestion marks, rates, rejects, hides and moves nothing. Nothing new is stored, and no file is written.

## Why it was put off

- **A small thing that is sharp loses against a sharp background.** A bird, a face or a surfer of 5 to 12 percent of the height of the picture: the frame to keep was called softer in 12 of 12 tries. Somebody could reject it for that.
- **Where things move it is a coin toss.** With a surfer before waves, 62 of 108 times *softer* hit a frame whose surfer was as sharp or sharper. The example below, six frames of one wave, is the worst one for it.
- With stricter rules nothing false was said in 54 series. But then it said nothing in all 36 series with movement and in 8 of 9 portraits. What is left are shaken frames of things that stand still, and one sees those.
- It would also have to tell apart the camera's JPEG, Folium's own development of a RAW (ADR 031) and exports, which are sharpened differently.

**What would do it better.** macOS can compare how well the same face was caught in several pictures, and it finds people and animals, which says where sharpness matters. That is the framework Vision, which the guard forbids today. People and pets need it as well, so both belong into one design and one question for Dave. The comparison of fields can come back there, for the place that matters. Its rules are then: one origin and one size of picture, only fields that show the same thing, no field with clipped light, and silence when anything is unclear.

## What it is for

Six frames of one wave. Two are shaken, one is out of focus. Finding that out takes six looks at full size. Folium can say it at once: *Sharpest: 2 and 5*. Which of the two is the better photo stays with the photographer.

This is the step *Light* of *Review* in ADR 007: technical qualities, no opinion about taste. What *Balanced* and above want, a reason why a photo is beautiful, is not part of it.

## What was measured

With made up scenes of edges, fine texture and sky, each taken again with another exposure, more noise, a small move, less focus and a shake. Each picture was cut into 20 by 30 fields. In each field the finest detail was held against the coarser detail, which makes the exposure and the contrast drop out. Fields without detail, such as sky, were left out.

| Against a good frame | Fields in which the good one is clearly sharper | less sharp |
| --- | --- | --- |
| The same again, one stop brighter, one and a half darker | 0 to 4% | 0 to 1% |
| Four times the noise | 0% | 1 to 4% |
| Moved by nine pixels | 7 to 12% | 7% |
| A little out of focus, as far as anybody sees it on a screen (1.2 pixels of the original) | 99 to 100% | 0% |
| Hardly out of focus (0.9 pixels), shaken by 3 pixels | 2 to 31% | 0% |
| Shaken by 7 pixels | 90% | 0% |
| Only the thing in the middle is soft | 14% | 0% |

- **These are the numbers for a picture of screen size, the large one that Folium keeps anyway.** With the pixels of the original, noise counted as sharpness: a noisy frame that was out of focus seemed as sharp as the good one. So the large picture is the better witness, needs no drive, and takes a fraction of the time.
- It does not see the last bit of focus. Folium must not claim that it does.

## What it does

1. **When a photo of a series is selected**, the inspector says below *3 of 6 in a series* which frames are the sharpest: *Sharpest: 2 and 5*. If there is no clear difference it says *All about as sharp*. If it cannot tell, it says so: *Can't tell which is sharpest*.
2. **A frame is softer than another** if the other is clearly sharper in at least 8 of 100 fields with detail, and it is itself sharper in no more than 2. So two frames with the focus on different things are both kept: that is taste. **The sharpest are all that are softer than no other.**
3. **Compare says it too**, in small letters under a photo that is softer than the one beside it: *Softer*. Not more, and nothing under the other one.
4. **A click on the line selects those frames.** Then C compares them, and P, X and stars work as always. Folium itself picks nothing.
5. **The help text says what was looked at**: *As far as the large pictures show. Look at actual size for the last bit of focus.*
6. **Only what is there is measured**: the large picture of the original, never a small one and never an edit, because sharpening and blur would count. Frames without one are named: *2 of 6 not looked at*. Nothing opens the drive for this.
7. **Nothing is stored.** It is measured when somebody stands on a photo of a series, off the main thread, and kept in memory while Folium runs. A series of more than 40 shots is not measured, and the line says nothing.
8. **A switch** among the view options turns it off: *Point out the sharpest of a series*. It is on at first.

## Chosen without Dave

| When | Folium | Why | To change |
| --- | --- | --- | --- |
| You select a photo of a series | Says which frames are sharpest without being asked | It is what one wants to know there, and one line | Easy, the switch |
| A blur was meant, as in flowing water | Calls the frame softer all the same | It measures and has no taste. That is why it says *sharpest* and not *best* | Easy |
| Somebody blinks or looks away | Says nothing about it | That needs to find faces, which is a question of its own for Dave | Later |
| A RAW and its JPEG are two photos | Each has its own line, because they are rendered differently | Comparing them would say which program sharpens more | Easy |
| The one Assistance slider of ADR 007 | Is not there yet. This has a switch of its own, as suggested tags have | A slider with five steps of which three do nothing would promise too much | With the first thing that has more than two steps |

## Known risks

- Everything was tried with made up pictures. Real lenses, skin, hair, grain and the sharpening of cameras are **NOT VERIFIED**.
- A photo that moves through the frame, as a surfer that the camera follows, puts other things into the same field. Then frames differ both ways, and Folium says nothing.
