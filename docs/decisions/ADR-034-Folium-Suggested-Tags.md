# ADR 034 · Suggested tags

**1 January 2027** · Under ADR 001, 005, 007, 011, 022 and 028
**Status** · Proposed. Dave chose the feature on 31 December 2026, and on 1 January 2027, after seeing two ways on photos, the careful one: Apple's language model on the Mac instead of a fixed list of words. Two questions are with Dave: whether the guard lets one part of Folium use it, and whether all photos get tags by themselves or only selected ones. What stands below assumes *all, in the background* and says what changes otherwise.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. Nothing here opens an original: the words come from the small pictures that Folium has made already.

## What it is for

Somebody finds the photos with a dog without ever having tagged one (ADR 005), and turns a good suggestion into a keyword with one click.

## What was measured

On Dave's Mac (M5, macOS 27.4), with 18 drawn pictures of 1024 points, in the sandbox and without network: 0.6 to 0.9 s a picture, one after the other, so about 2 hours for 10,000. The same words each time with greedy sampling. It named the main thing in every picture that had one. It refused a black picture, and once a page of text, as "sensitive". It likes colours and plurals, and took words that were written in the picture for things in it. The other way, Vision's list of 1,303 words, took 5 ms and called a cat a dog.

It needs macOS 27 and Apple Intelligence switched on. Folium itself runs from macOS 26.

## What it does

1. **Folium looks at every photo in the library by itself, the latest first.** The photo on the screen goes before all others. It works only while Folium is open, the Mac is plugged in, low power mode is off and the Mac is not hot. One picture at a time. Settings says how far it is and why it waits, and has one switch for all of it.
2. **Up to 8 words for each photo** for what is clearly visible: things, animals, the kind of place, the activity. No colours, no words that are written in the picture, and nothing about how a person looks, where they come from, what they believe or how healthy they are: only *person*, *child*, *people*, *crowd*.
3. **They stand below the keywords in the inspector**, under *Suggested*, with a broken outline. A click keeps a word: it becomes a keyword. The menu of a word also has *Not This One* and *Find*. *Keep all* stands beside the title. Each can be undone.
4. **For several selected photos** it shows the words that most of them have, with how many. A click keeps the word for those photos that it was suggested for, and for no other.
5. **A search finds suggested words too**, with the photos that have them as a keyword. The inspector of a found photo shows the word as suggested.
6. **Nothing else counts them.** Smart Albums, *Subjects*, exports, shared albums and guests know only keywords. Nobody outside the Mac ever sees a suggestion.

## Chosen without Dave

| When | Folium | Why | To change |
| --- | --- | --- | --- |
| You say *Not This One* | Never suggests that word for that photo again, also after an update of macOS | ADR 005: corrections survive | Shapes stored data |
| You take a keyword off | Does not suggest it again for that photo either | It is the same word from the same person | Shapes stored data |
| A suggestion differs from a keyword of yours only in capitals or in a plural | Takes your way of writing it | *Tree*, *tree* and *trees* would be three subjects | Easy |
| A RAW and its JPEG are one photo | Looks at the picture that the grid shows, once | They show the same | Easy |
| The pair is separated | The words stay with the file whose picture was looked at. The other one is looked at later | Each can show something else | Easy |
| A video | Uses its still picture | A video is no black box then. The rest of it is not looked at | Easy |
| A photo was edited in Folium | Keeps the words of the original picture | An edit rarely changes what is in it | Easy |
| The drive is away | Goes on, because it needs only the pictures that are kept | | Easy |
| A photo has no picture yet | Comes later | | Easy |
| macOS gives no answer for a picture | Notes that, suggests nothing and does not ask again by itself | Asking again costs time and ends the same | Easy |
| macOS gets a better model | Keeps the words. Settings offers to look again | It would take hours without anybody asking | Easy |
| The switch is turned off | Stops after the picture at hand, hides the suggestions and finds them no more. They are kept and come back with the switch | ADR 007 | Easy |
| The Mac cannot do it | Settings says what is missing. Nothing else mentions it | No advertisement for a setting of macOS | Easy |
| Captions, people by name | Not built | Later, with Dave | |

## How

- **One file, `Suggesting.swift`, may import FoundationModels.** It gets a picture and gives back words or the reason why not. The guard keeps it by checksum, as it does the files that go online, and refuses the import in every other file. The class that sends to Apple's servers, `PrivateCloudComputeLanguageModel`, is refused by name everywhere. Folium's missing right to use the network would not stop that one, because macOS would do the sending. A process of its own would add nothing: the model already runs in one of macOS.
- **The answer is a list of short texts** by the framework's own form (`@Generable`), from the instructions, one fixed question and the picture. Nothing of the photo's name, place, date or keywords is given to it.
- **The engine in Rust tidies the words**, so that it can be tested without a Mac: trims, drops what is longer than 3 words or 30 letters or has other signs than letters, spaces and hyphens, drops colours that stand alone and a list of words about persons, and puts together what differs in capitals or plural from a keyword or from a word it has already.
- **Stored in the catalog**, in a new migration. `suggestion_looks`: capture, the file whose picture it was, the name of the model and of our instructions, when, and how it ended (*words*, *nothing*, *refused*). `suggested_words`: capture, word. What Dave said about a word is not written there but where his word about keywords is already: `capture_keywords` with *present* 1 or 0. So a suggestion shows as long as that table has no row for the word, the recovery points hold it, and a new version of a photo takes it over (ADR 022).
- **The window checks use a stand-in** that gives fixed words for the made up photos, because GitHub's Macs have no Apple Intelligence. The real model is tried with drawn pictures on Dave's Mac, by a script, whenever `Suggesting.swift` changes. Without that run it says NOT VERIFIED.
- **Whether the Mac is plugged in** comes from IOKit, which the guard does not allow yet.

## If Dave chooses *only selected photos*

Point 1 becomes a button, *Suggest tags*, in the inspector, for one or many photos. It works on battery too, because somebody asked. Everything else stays.

## Known risks

- Words can be wrong or hurtful, also without a word from the list. They stay suggestions, on this Mac only.
- An update of macOS can change what the model says, refuses or needs.
- The catalog holds the words in plain text, like everything in it.
