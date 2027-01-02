# ADR 045 · People by name, and pets

**2 January 2027** · Under ADR 005, 007, 009, 011, 022, 030, 034 and 044
**Status** · A proposal. Nothing is built or tried. A separate Claude has to challenge it, and Dave has to agree, because it recognises people and stores their names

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

1. **Nothing happens until Dave turns it on**, on the page *People & pets*. It says what Folium will do: look for faces in all photos, on this Mac only, and keep what it needs to compare them.
2. **Then it works like suggested tags** (ADR 034): in the background, while the Mac is plugged in, the latest photos first, one picture at a time.
3. **The page shows groups of at least three photos**, the largest first, each with its clearest face and *Who is this?* A name makes a person of it. Two groups with one name are one person. *Not a person* and *Leave out* put a group away.
4. **A photo that the computer put into a named group is a suggestion**: *Anna?* A search for *Anna* finds it, and the line above says how many are not confirmed. The page of a person has *Anna in these 12 as well?*, with a click for all or for each.
5. **In the inspector** a photo has its people: *Anna*, *Tom?*, and *Somebody*. The menu of each has *This is Anna*, *Not Anna*, *Somebody else…* and *Leave out*. Each can be undone.
6. **What Dave said wins for good**, also if macOS groups anew. It is stored at the face: this file, this place in the picture, this person or not this person.
7. **Pets**: the page shows *Dogs*, *Cats* and *Birds* from the tags (ADR 034). A pet gets its name as a keyword by hand. Folium doesn't claim to know which dog it is.
8. **Names never leave the Mac by themselves.** Exports, shared albums and guests do not get them. A Smart Album can use a person and then counts only what is confirmed.

## What is stored

| What | Where | If it is lost |
| --- | --- | --- |
| People and their names, and what Dave said about each face | The catalog, and so in its recovery points (ADR 009), in plain text like everything in it | It is gone. That is why it is there |
| Where faces are and which group macOS put them in | The file of small pictures, as with tags | Folium looks again |
| What macOS needs to compare faces | A folder of its own beside it, which only macOS writes and reads. Never in recovery points, never copied | macOS looks again |

Turning it off hides people, and asks whether to throw away what macOS keeps to compare faces. Names and answers stay unless Dave removes a person. None of it is a photo.

## Chosen without Dave

| When | Folium | Why | To change |
| --- | --- | --- | --- |
| At first | Is off | It recognises people, which is more than a tag | Easy |
| A child grows up | Is probably several groups. Giving them the same name joins them | Nobody knows how well macOS does this | |
| Two people are in one group | You take the wrong photos out one by one, or select several | macOS cannot be told. Your answers stay | Later: better tools |
| A stranger in the background | Is a group only with three photos | Otherwise there are hundreds | Easy |
| You search for *Anna* | Finds confirmed and suggested ones, and says how many are not confirmed | The same rule as for tags | Easy |
| You take a name off a person | The photos stay as they are, and the faces are nobody again. One undo brings all back | | Easy |
| A photo is edited or cropped | Keeps the people of the original | | Easy |
| A video | Only its still picture is looked at | | Later |
| The Mac has macOS 26 | The page says that it needs macOS 27. Names can't be given | | |

## How

- One file, `Faces.swift`, may import MediaIntelligence, with its checksum in the guard and looked through like every other. It gets small pictures and gives back faces and groups. The guard forbids this framework today, so this needs Dave's yes. What the framework can do to its own folder (`deleteAssets`, `deleteAllAssets`, `purge`) takes away no photo. Only that file may name it, and only for that folder.
- One at a time, and each picture alone, checked first that it can be read whole. That avoids the three known faults.
- A stand-in with made up faces serves the checks.

## To try before building

1. Does it run in the closed sandbox without network, how long does it take for 1,000 pictures, and how large is its folder?
2. Does it find a face in pictures of 1024 points, and a small one in a group of ten?
3. Do groups keep their number when photos are added?
4. How often does it put two people together, or one person apart? **Only real photos of people can answer this.** Drawn faces can't, and no session may look at Dave's. So Dave would run a small trial window on a folder of their choice, as for suggested tags, and say whether the groups are right.

## Known risks

- It is biometric data about people who did not ask for it. It stays on this Mac, and off until turned on.
- It can confuse siblings, and do worse for some people than for others. That is why a group is a question, not a fact.
- The framework is new, and its faults may end Folium. If the trial shows that, it has to run apart from the window or wait.
