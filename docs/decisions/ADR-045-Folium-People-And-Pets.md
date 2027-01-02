# ADR 045 · People by name, and pets

**2 January 2027** · Under ADR 005, 007, 009, 011, 022, 030, 034 and 044
**Status** · Agreed by Dave on 2 January 2027, 9:07 AM Pacific, on a card: *From now on, off until I turn it on*. "I build it. A second small closed program looks for faces, only on your Mac. Names you give are in your own backups." A minute later Dave wrote: "Please enable the feature by default". So it is **on** from the start. Nothing is built yet. This is the second version: a separate Claude challenged the first one and found 12 weak points, which are taken over here

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. Nothing here opens an original or changes a file. Faces are looked for in the pictures that Folium has made already.

## What it is for

*Show me Anna at the sea.* Folium finds the faces, puts those of one person together, and Dave says once who it is. ADR 005 asks for it: suggest groups, allow names and corrections, merge and split, and leave what is uncertain unconfirmed.

## What macOS offers, as documented

- **Since macOS 27 there is `FaceGroupAnalyzer` in the framework MediaIntelligence.** It finds faces in pictures and puts those of one person into a group, on the Mac and without network. Its data lies in a folder that the app chooses. It gives a number for each face and each group, and where the face is. It gives no name, and no measure of how sure it is. It cannot be told that it was wrong.
- **Developers report faults**, none of them answered by Apple: two of them at once end the program, one picture that cannot be read makes a whole batch fail, and half a file counts as a picture without faces ([1](https://developer.apple.com/forums/thread/840889), [2](https://developer.apple.com/forums/thread/840890), [3](https://developer.apple.com/forums/thread/840870)).
- Nothing says that a group keeps its number when more photos come. Folium must not rely on it.
- **For pets there is nothing like it.** macOS says *dog* or *cat* and where, and not which one. Models that tell animals apart are made for wild animals or are small projects, and would have to be downloaded.
- macOS can say how well a face was caught, which helps to choose in a series (ADR 044).

## What it does

1. **It is on from the start.** The page *People & pets* has the switch, and says what Folium does: it looks for faces in all photos, on this Mac only, also of people who were never asked, and Dave's own backups contain the names that Dave gives.
2. **Then it works like suggested tags** (ADR 034): in the background, while the Mac is plugged in, the latest photos first, one picture at a time.
3. **The page shows groups with photos of at least three moments**, the largest first. A burst is one moment, so that a stranger in ten frames is no group. *Who is this?* shows up to twelve faces. **Only those that are left ticked are confirmed**, each at its own face.
4. **A group has no name. It suggests one, as long as it holds confirmed faces of one person**: its other photos say *Anna?*. If it holds faces of two people, it suggests nobody and says *Anna and Tom are mixed here*. So nothing goes wrong when macOS groups anew: what Dave said lies at the faces, and the rest follows from it each time.
5. **The page of a person** has the confirmed photos and, apart from them, *Is this Anna too?* with the faces to see, twelve at a time. A search for *Anna* finds both, and says how many were found through a face that nobody confirmed.
6. **In the inspector** a photo has its people: *Anna*, *Tom?*. The menu of each has *This is Anna*, *Not Anna*, *Somebody else…* and *Leave out*. Each can be undone. Other faces are not mentioned. If nothing was found it says *No faces found*, never *No people*.
7. **A no stays at the face**, whatever macOS groups later. Several in one group stop its suggestions, and the page offers the refused faces as a question of their own. So a sister gets her name.
8. **Two people can have one name.** Folium asks *The same Anna?* and takes a word to tell them apart. Two that are one can be joined, and that can be undone, because no answer is rewritten.
9. **Nobody else gets names.** Exports, guests and shared albums don't have them, and a shared album whose rule or name contains a person starts without a title. A person never becomes a keyword by itself.
10. **Turning it off stops the looking and hides suggestions.** Confirmed people stay and are found, also on a Mac without macOS 27. A button throws away what macOS keeps to compare faces.
11. **A name can be taken off**, with undo, **or erased for good.** Older backups keep it, and Folium says so.

**Left out of the first version:** pets, because tags find dogs and cats and no part of macOS tells which one, people in the rules of Smart Albums, and confirming many faces without seeing them.

## What is stored

| What | Where | If it is lost |
| --- | --- | --- |
| People, each with a number of its own and a name, which two can share | The catalog, and so in its recovery points, in plain text | It is gone. That is why it is there |
| What Dave said about a face: the file, the upright rectangle in whole numbers, the shape and kind of the picture that was seen, which person, yes or no, and whether it was said alone or with others | The same | The same |
| Where faces are and how they are grouped, with the size of the picture that was looked at | The file of small pictures | Folium looks again |
| What macOS needs to compare faces | A folder that only macOS writes to, which nothing else uses, kept out of backups | macOS looks again |

**How a face is found again.** Only in a picture of the same shape, one to one, and only if the rectangles cover each other for at least a half. Never the nearest one. If there is none, the answer stays as *Anna is in this photo*, without a place. A new version of a file (ADR 022) that doesn't match shows *Anna?* and that it was confirmed on the earlier one. If a RAW and its JPEG are separated, the other file gets the answer without a place. If they are joined and disagree, the later word counts.

**Each picture has a number for macOS that is made from its checksum and kind**, not from its number in the catalog, which can mean another file after a restore. If a clearly larger picture comes, Folium looks again.

## How

- **The small program is a service in the bundle** like the one for the map, `FoliumFaces`, with the right to nothing but its own place. macOS starts it, so Folium still starts only one program itself. It takes bytes and gives numbers and rectangles. Folium started from its source has no such service, and uses the stand-in.
- **It runs in a small closed program of its own**, as developing does (ADR 021), because the framework is new, two of it at once end the program, and that must not end Folium. After two failures in a row it stays off and says so. That makes it a second program that Folium starts, which Dave has limited to one. It is part of the question to Dave.
- **macOS takes only files.** The small program writes one temporary picture at a time into a folder of its own and takes it away again. It gets each picture alone, checked first that it can be read whole, which avoids the other two faults.
- **The guard** has to allow the framework MediaIntelligence, the temporary picture, leaving one folder out of backups, and `purge` for that folder, each in that one file and nowhere else. `deleteAssets` and `deleteAllAssets` stay refused. None of it touches a photo.
- A person's name takes no near words (ADR 043), and if it is also a place or a keyword, as *Rose* or *Florence*, the search shows which is which.
- A stand-in with made up faces serves the checks.

## What Dave decided, and what is a default

1. Folium may look for faces in all photos, on from the start, with a second small closed program and the names in Dave's own backups. **Decided by Dave.** It covers the changes of the guard that are listed above, and nothing that goes online.
2. Only faces that were seen and ticked count as confirmed. **A default**, told to Dave the same day.
3. A name can be erased for good. **A default**, told to Dave the same day.

## To try before building

This was asked before the trial, on Dave's Mac, without Dave and without a real person: does it run closed off and without network, how long and how large is it for 1,000 pictures, does it survive being stopped, do groups keep their number, how far does a rectangle move between 480, 1024 and 2560 points. Whether macOS finds drawn faces at all is not known.

### What the trial showed

On 2 January 2027 on Dave's Mac with macOS 27.4, in the closed sandbox, without network, with drawn heads only:

| Question | Found |
| --- | --- |
| Are drawn faces found | Flat ones not, shaded ones and modelled heads all. A head 153 points high in a picture of 1024 was found, one of 92 was not, although macOS's older search for faces found it. So Folium gives it the largest picture it has |
| How long, how large | 0.03 s for a picture, 4.4 MB for 30 pictures and 7.9 MB for 240. 1,000 were not tried |
| After a stop in the middle | All faces that were answered are there. Groups come with the next complete grouping. A picture given twice makes no double |
| Do faces and groups keep their numbers | After more pictures, a new start and a stop, yes. **A picture given again gets new numbers for its faces.** Whether groups are ever joined or renumbered is not known, it never happened |
| How far does a rectangle move between 480, 1024 and 2560 points | They cover each other for 0.96 at least. The limit of a half is safe |
| Half a file, text, a black picture | Half a file counts as a picture without faces, and for text there is no answer at all. So Folium checks first that a picture is whole, and counts the answers |
| Which pictures had no face | It does not say so later. Folium has to keep that itself |
| `purge` | **Empties the whole folder, also of files that others put there.** So nothing else ever lies in it |
| What it prints | Its own lines go to the output of the program, with the numbers of the pictures. So the answers go another way |
| **Does it tell people apart** | **Not known.** It put eleven drawn heads, a child and somebody with a beard among them, into one group |

Because of the last line the page must work well when a group holds several people: *These are not all Anna* is an ordinary answer, and every face can be given to somebody else.

**How well it tells people apart, only real photos can show**: siblings, and children who grow up. Photos in the public domain could answer a part, if Dave allows a download. The rest is a trial window on a folder that Dave picks, which Dave can decline. No session looks at it, and its face data is thrown away afterwards.

## Known risks

- It is biometric data about people who did not ask for it. It stays on this Mac, and a switch turns it off.
- It can confuse siblings, and do worse for some people than for others. That is why a group is a question, not a fact.
- The framework is new. If the trial shows that it can't be relied on, this waits.
