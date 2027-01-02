# ADR 034 · Suggested tags

**1 January 2027** · Under ADR 001, 005, 007, 011, 022 and 028
**Status** · Dave chose the feature on 31 December 2026. On 1 January 2027, after seeing two ways on photos, Dave chose the careful one, Apple's language model on the Mac, and on a card *All, quietly in the background*: "About 2 hours for 10,000 photos, only while the Mac is plugged in. Searching for a dog finds dogs you never tagged." On another card Dave answered *From now on*: one closed part of Folium may use the AI on the Mac, never Apple's cloud, also with the photos in folders that Dave picks, without another question. Dave was told that Folium will also ask macOS whether the Mac is plugged in. A separate Claude challenged the first version of this record. What it found is repaired below.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. Nothing here opens an original: the words come from the small pictures that Folium has made already.

## What it is for

Somebody finds the photos with a dog without ever having tagged one (ADR 005), and turns a good suggestion into a keyword with one click.

## What was measured

On Dave's Mac (M5, macOS 27.4), with 18 drawn pictures of 1024 points, in the sandbox and without network: 0.6 to 0.9 s a picture, one after the other, so about 2 hours for 10,000. The same words each time with greedy sampling. It named the main thing in every picture that had one. It refused a black picture, and once a page of text, as "sensitive". It likes colours and plurals, and took words that were written in the picture for things in it. The other way, Vision's list of 1,303 words, took 5 ms and called a cat a dog.

It needs macOS 27 and Apple Intelligence switched on. Folium itself runs from macOS 26.

## What it does

1. **Folium looks at every photo in the library by itself, the latest first.** The photo on the screen goes before all others. It works only while Folium is open, the Mac is awake and plugged in, low power mode is off and the Mac is not hot. One picture at a time. Settings says how far it is and why it waits, and has one switch for all of it. The five levels of ADR 007 come when there is more than tags to choose.
2. **Up to 8 words for each photo** for what is clearly visible: things, animals, the kind of place, the activity. No colours, and nothing about how a person looks, where they come from, what they believe or how healthy they are: only *person*, *child*, *people*, *crowd*. The model is told so. A list of words catches much of what it says all the same, and not everything. Words that are written in a picture may be suggested as if the thing were there: asking the model to leave them out changed nothing and gave other pictures longer, odder lists.
3. **They stand below the keywords in the inspector**, under *Suggested*, with a broken outline. A click keeps a word: it becomes a keyword, written as the chip says. The menu of a word also has *Not This One* and *Find*. *Keep all* stands beside the title. Each can be undone.
4. **For several selected photos** it shows the words that most of them have, with how many. A click keeps the word for those photos that it was suggested for, and for no other.
5. **A search finds suggested words too.** If a suggestion has the word whole, only those count: *cat* finds *cat* and *cats* and not *cattle*. Otherwise the beginning of a word is enough, as while somebody types: *ca* finds all three. *ant* never finds *plant*. The inspector of a found photo shows the word as suggested. While photos wait to be looked at, the line above the results says how many. A pinned search does the same as the search.
6. **Nothing else counts them.** Smart Albums, *Subjects*, exports, shared albums and guests know only keywords. Nobody outside the Mac ever sees a suggestion. Whoever saves a search as a Smart Album is told how many of its photos have the word only as a suggestion and which words that is about, and can keep those words first. Otherwise these photos join the album once their word is kept, and the word keeps the spelling that the album waits for.

## Chosen without Dave

| When | Folium | Why | To change |
| --- | --- | --- | --- |
| You say *Not This One* | Never suggests that word for that photo again, also after an update of macOS, unless you undo it | ADR 005: corrections survive | Easy: what is stored is that you said no, and when |
| You take a keyword off | Does not suggest it again for that photo either. Undoing *Keep* brings the suggestion back | Otherwise the word would come straight back below | Easy: it is stored apart from *Not This One*, so that one rule can change without the other |
| A suggestion differs from a keyword of yours only in capitals or in a plural | Takes your way of writing it | *Tree*, *tree* and *trees* would be three subjects | Easy |
| You search for *dogs* | Finds the keyword *Dog* too, and the other way round, also where you gave it yourself. *Baby* and *kid* find what was seen as a child | A search for suggestions does so, and one rule for both is easier to remember | Easy |
| A first look at a folder | Suggests nothing | It was promised to only show the photos | Easy |
| The Mac goes to sleep | Stops, and goes on when it wakes. Folium does not keep the Mac awake for this | Nobody asked for a Mac that stays on all night | Easy |
| A RAW and its JPEG are one photo | Looks at the picture that the grid shows, once | They show the same | Easy |
| The pair is separated | The words stay with the file whose picture was looked at. The other one is looked at later. A *no* goes to both | Each can show something else | Easy |
| A video | Uses its still picture | A video is no black box then. The rest of it is not looked at | Easy |
| A photo was edited in Folium | Keeps the words of the original picture | An edit rarely changes what is in it | Easy |
| The drive is away | Goes on, because it needs only the pictures that are kept | | Easy |
| A photo has no picture yet | Comes later | | Easy |
| macOS refuses a picture for what is in it | Notes that, suggests nothing and does not ask again by itself | Asking again costs time and ends the same | Easy |
| The model is busy, loading or fails in another way | Notes nothing and tries again later, each time after a longer wait. After three failures at one picture the others go first, and it has another turn after an hour. Settings says how many are left | A short trouble must not mark thousands of photos for good | Easy |
| A photo shows people | Suggests *person*, *child*, *people* or *crowd*, and a search finds them | Photos of children are what many look for. It says nothing else about anybody | Easy |
| macOS gets a better model | Keeps the words. A button to look again comes with the first such update | It would take hours without anybody asking | Easy |
| The switch is turned off | Stops after the picture at hand, hides the suggestions and finds them no more. They are kept and come back with the switch | ADR 007 | Easy |
| The Mac cannot do it | Settings says what is missing. Nothing else mentions it | No advertisement for a setting of macOS | Easy |
| Captions, people by name | Not built | Later, with Dave | |

## How

- **One file, `Suggesting.swift`, may import FoundationModels.** It gets a picture and gives back words or the reason why not, so that another model can take its place later. The guard keeps it by checksum **and** looks through it like through every other file, which it does not do with the files that go online. It refuses the import everywhere else. The class that sends to Apple's servers, `PrivateCloudComputeLanguageModel`, is refused by name in every file, and the right that macOS asks for it (`com.apple.developer.private-cloud-compute`) is not among the rights that the guard allows. Each of these has a test of the guard.
- **The answer is a list of short texts** by the framework's own form (`@Generable`), from the instructions, one fixed question and the picture. Nothing of the photo's name, place, date or keywords is given to it.
- **What the model said is no decision of anybody, so it stays out of the catalog.** It goes into the file of the small pictures, which can be made again at any time, with its rules: for each file whose picture was looked at, the checksum, the size of the picture, the model, the version of macOS and of our instructions, when, how it ended, and the words as they came, without those about persons. Recovery points do not grow. If that file is lost, Folium looks again.
- **The engine in Rust tidies the words when they are read**, so that a better rule repairs old words too, and can be tested without a Mac. Only what is about a person goes before they are kept: *old man* becomes *person*, *blond hair* goes, *baby elephant* becomes *elephant*, and *American flag* stays. When they are read, it trims, drops what is longer than 3 words or 30 letters or has other signs than letters, spaces and hyphens, drops colours that stand alone, and puts together what differs in capitals or in a plural from a keyword in use or from a word it has already. A list of tidied words, made from the others and made anew when the rules change, serves the search.
- **What Dave said about a suggestion is in the catalog**, in a new table, `tag_answers`: capture, word, *no*, *off* (a keyword that was taken off) or *none*, when. *None* is what an undo leaves, as with the exceptions in Smart Albums. `capture_keywords` cannot carry it: a keyword that was typed and undone leaves the same row as one that was refused. Every file of a photo gets the answer, and a new version of a photo takes it over (ADR 022).
- **Only the picture of the original counts**: the preview, made smaller to 1024, or the small picture of the grid if there is no preview. Never the picture of an edit.
- **It has a loop of its own** beside the one for the pictures, asks only for photos in view, and lets the window reload at most once a minute, because each change of the catalog's file makes it read its numbers again.
- **The window checks use a stand-in** that gives fixed words for the made up photos, because GitHub's Macs have no Apple Intelligence. The real model is tried with drawn pictures on Dave's Mac, by a script, whenever `Suggesting.swift` changes. Without that run it says NOT VERIFIED.
- **Whether the Mac is plugged in** comes from IOKit, which one file may use for this, `Plug.swift`. The guard keeps it by checksum too.

## Known risks

- Words can be wrong or hurtful, also without a word from the list. They stay suggestions, on this Mac only.
- An update of macOS can change what the model says, refuses or needs.
- The catalog holds the words in plain text, like everything in it.
