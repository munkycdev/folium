# ADR 031 · Sharp pictures of RAW files

**29 December 2026** · Under ADR 001, 007, 021 and 023
**Status** · Dave chose this as the next feature on a card, 29 December 2026, 6:31 PM Pacific: "Sharp view of the soft RAW files". The card said that Folium develops its own picture in 4 to 5 seconds each, and that the colours then shift from the camera's look to Folium's. Everything else below is a default.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. A RAW file is only read.

## Why

The large view shows the picture that a camera has put inside its RAW file. In some of Dave's, from Sony, it is only 1616 pixels long, and macOS cannot open these files itself. On a screen that looks soft. The second look at Dave's photos showed it (ADR 024).

## What it does

1. **The picture of the camera comes at once**, in Quick Look, with the lights out and in Compare. If its longer side has fewer than 2000 pixels, Folium develops the file without any changes as soon as somebody rests on the photo for a third of a second, and puts the sharp picture in its place. A line on the picture says so meanwhile.
2. **It is kept** as the preview of the photo, up to 2560 pixels long, and comes at once the next time, also without the drive. A preview is no photo: it can be made again at any time (ADR 001).
3. **Actual size** shows every pixel that Folium develops from such a file, and says that it is Folium's picture and not the camera's. These pixels are not kept. They stay as long as Quick Look is open and are gone with it.
4. **Whoever goes on stops it.** Nothing waits for a photo that nobody looks at any more. A mark does not begin it again.

## Chosen without Dave

| When | Folium | Why | To change |
| --- | --- | --- | --- |
| Nobody has looked at a photo large yet | Develops nothing in advance | 5,000 such files would keep a Mac busy for about 6 hours | Easy |
| The grid | Keeps the small picture of the camera, so its colours can differ from those of the large view | It is sharp enough for its size, and developing each one takes seconds | Easy |
| The photo has a JPEG beside its RAW file | Shows the JPEG, as before, however small it is | It is the picture that the photographer knows. ⇧C shows both | Easy |
| A version of the photo was chosen and is finished | Shows the version, as before | It was developed already | Easy |
| Folium does not know the camera, or the file stops the helper | Keeps the picture of the camera and says nothing. It tries again after a restart | Nobody can do anything about it | Easy |
| No picture could be made of a file at all | Develops it in the same way | It is better than an empty frame | Easy |
| The drive is away | Shows what is kept and does not say that a sharper picture is possible | The large view needs no drive | Easy |
| There is no room for more previews | The picture of the camera stays | It would take seconds each time | Easy |
| Lights out, or Z again before the pixels are there | Develops them once more | Each view keeps its own, and keeping them longer takes up to 180 MB a photo | Easy |
| Z while the sharp picture for Quick Look is made | Leaves that one and develops every pixel. Back from the actual size, it makes the other one | What somebody waits for goes first | Easy |
| The drive comes back while the photo is on the screen | Does nothing until somebody comes back to the photo | It would begin without anybody asking | Easy |
| The camera itself makes fewer than 2000 pixels | Develops the file once after each start | Folium does not store that it has tried | Easy |
| Two photos in Compare | Develops one after the other | Two helpers would share the memory | Easy |

## How

The engine says which photo shows a RAW file with a small preview (`soft_picture`). It measures the preview that is kept, so nothing new is stored in the catalog, and a sharp preview takes the place of the small one in the file of the previews. The program that develops for Edit does it, in its own closed sandbox and one file at a time. Edit's own page and the finishing of versions go first: a photo waits until chosen versions are finished, and nothing is taken from them. A version that was chosen meanwhile waits for one photo at most.

The limit of 2000 pixels is a guess: above the 1616 of these files, and below what an ordinary screen shows of a photo.

**NOT VERIFIED:** a RAW file of a real camera in this view, and whether its colours please. Dave's own files show that.
