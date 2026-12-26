# ADR 021 · Edit builds on Greycard

**26 December 2026** · Dave prefers Greycard over an engine of our own, and chose GPL-3.0 for Folium so that it can be used. How it is used is a proposal until its first step is measured. Builds on ADR 001, 003 and 004.

Dave's request: use parts of [Greycard](https://github.com/jessolmstead/greycard), an open source RAW editor, rather than reinvent them, in such a way that new features and repairs of its author can be taken over.

## What was read and tried

Release 0.15.0 and the code of 26 December, with synthetic RAW files only.

| Question | Answer |
| --- | --- |
| Can its engine be used without its window? | Yes. The engine is a set of Rust crates that know no window. A test program outside this repository developed a RAW from memory with a changed exposure |
| Does it cover ADR 003? | Nearly all of it: RAW, geometry, curves, colour, lens corrections, detail, masks, presets. It lists the X-T5 as supported |
| Can macOS keep it from writing? | Yes. In a sandbox without a network and with one folder for output it developed and exported. A write beside the photo was refused |
| Can it be linked into Folium's engine? | No. Both bundle SQLite, in versions that one Cargo graph refuses |
| How fast is it? | About 6 seconds for a full X-T5 size on a Mac's processor alone, with a peak of 3.1 GB. Its code for the graphics chip was not tried |
| Do updates change pictures? | Yes. The same edit gave different values in 0.14.0 and in the current code. Before 1.0 its author keeps no old rendering |

**Not proven:** real RAF files, a smooth slider in a SwiftUI window, the lens database and the learned models.

## Proposal

1. **A helper process of its own**, in a Cargo workspace of its own. Folium opens the photo, read-only, and hands over its bytes. The helper returns pixels. macOS denies it every write and the network. So functions that Greycard has for deleting, renaming and saving beside a photo cannot reach one, whatever an update brings, and a damaged file cannot take Folium down with it.
2. **Used:** `greycard-core`, `-edit`, `-render`, `-engine`, `-lens`, `-gpu`, `-film` and `-match`, and `-viewport` if it proves itself. **Not used:** its window, library index, import, files beside photos, and downloads. Folium's catalog holds every edit.
3. **One adapter** between the two. Folium names adjustments in its own terms and stores the instructions as Greycard wrote them, word for word, so that nothing unknown is lost.
4. **A pinned release, no copy of our own.** What Folium needs changed goes to its author as a proposal.
5. **Each edit records the release that made it.** Folium keeps the finished picture of every named, preferred and approved version. It develops one again with a newer release only when Dave asks.

## Taking over an update

1. A new release is tried on a branch. It must build, and the guard's cases for the sandbox must pass.
2. A fixed set of synthetic files and edits is developed with both releases, and the pixels are compared.
3. If they are the same, the update is taken. If not, Dave learns in one or two sentences what looks different. Finished versions stay as they are in both cases.

No release is taken on trust: 0.15.0 broke the files of one camera.

## The licence

**Decided by Dave on 26 December 2026: Folium is under GPL-3.0.** Greycard is GPL-3.0-or-later. For Dave's own use that makes no difference. Whoever gives Folium to others has to offer its source code under the same licence, and it cannot be sold as a closed app. `Cargo.toml` says `GPL-3.0-only`, which is what Dave was asked. Later versions of the GPL can still be allowed, while that could not be taken back.

## Before any more of Edit is built

**The first step decides whether the rest holds**: `greycard-viewport` in a small SwiftUI window with a synthetic file of X-T5 size, and the time from moving a slider to the new picture measured. If it cannot follow a slider, this proposal comes back to Dave.

The project is a few months old, moves fast and depends mostly on one person. A pinned release keeps working if it stops.
