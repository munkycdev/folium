# ADR 043 · Finding a photo by describing it

**2 January 2027** · Under ADR 001, 005, 007, 011, 016, 022, 028 and 034
**Status** · Dave asked for all features that version 1 still lacks, and *search by describing a scene* was on the list. A separate Claude challenged the first version and found 12 weak points. It wanted a sentence for every photo from the model of macOS, and a list of the closest photos. This is the second version, much smaller. The same Claude read it again and found 6 more, which are corrected below. Dave allowed the list of word meanings on a card on 2 January 2027, 9:08 AM Pacific: *From now on*.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. Nothing here opens, makes or changes a file, and nothing new is stored.

## What it is for

Somebody remembers a photo and not its name or its tags: *the puppy by the ocean*. Today that finds nothing, for two reasons. Every word has to be found as it stands, also *the* and *by*. And the photo has the tags *dog* and *sea*, because that is how the model said it.

## What was measured

On Dave's Mac (M5, macOS 27.4), in the closed sandbox without network, with drawn pictures and single words only.

- **Words of nearly the same meaning find pictures that equal words do not.** 40 scenes, 14 questions in other words than the scene's. The right one was among the first three 12 times with macOS's own list of word meanings, 2 times with equal words, and 2 times with other words that the model gives for a search, which also took 1 to 2 s.
- **How far is near?** 130 words that somebody may search against 314 that photos may have. Most good pairs lie below 0.93 and within 0.08 of the nearest one: *kitten* cat, *yacht* sailboat and boat, *couch* sofa, *highway* road, *supper* dinner and meal, *shore* lake and sea, *snowfall* snow. No limit is right for all. *Puppy* brings *cat* along with *dog*, *crocodile* brings *snake*, and *camping* does not reach *tent*. So Folium has to say which words it took.
- 6,280 distances took 3 ms. *Christmas*, *selfie* and names of people and places are not in the list.
- A sentence for every photo took the right one among the first three from 9 to 11 of 12 in the first, smaller trial. That is not worth 2 to 3 hours for 10,000 photos, a second look at all of them, and sentences about people that nobody can correct. It stays an idea for later, with Dave.

## What it does

1. **Little words count for nothing** if there are others: *a, an, the, of, in, on, at, by, to, from, with, and, or, near, under, over, behind, between, my, our, his, her, their, it, its, is, are, was, were, some, this, that, these, those, there*. So every search finds what it found before, and perhaps more. *May* stays a month. A search with *no*, *not* or *without* is taken as it stands, and none of what follows happens for it.
2. **Folium knows which words of the library are near a word of the search**: the single words of keywords and suggested tags, no farther than 0.93, no more than 0.08 behind the nearest, and at most four. The word itself and its plural are not near words, and neither is another word of the same search: *dog cat* asks for both. For the same reason a word can stand for one of them only, the one it is nearest to: *puppy and kitten* asks for a dog and a cat.
3. **Dates, places, cameras, lenses and kinds of files never give way.** For this it must be one of them whole: photos in *Ocean Shores* make no place of *ocean*, and those in Carson none of *car*.
4. **If nothing has the words as they stand, Folium takes near words, as few as it can**: first for the words that nothing in the library has, then for one other word at a time, then for all. It shows the first step that finds photos and says above them which words it took: a chip *dog, cat for puppy* and beside it *Nothing here had all of these words*. Every word must still be found, as itself or as one near to it.
5. **If something has them**, a small button beside the search adds the near words of all: *Also sea, water*.
6. **What was added is a chip like every filter**, and its cross takes it off.
7. **If there is still nothing**, the empty page offers the search without the words that nothing has and nothing is near to, or else without all that nothing has: *Search for “dog” only*, with the number of photos. Whoever looks for a *happy dog* gets their dogs with one click and is not told that they are happy.
8. **Everything else works as with any search**: the order by date, the timeline, selecting all, filters, albums. A Smart Album made from it has the near words in its rule, and says as before which of them are only suggested. A pin keeps whether near words were added, taken off or left to Folium, and looks for them anew.

Near words are looked for when the search, a filter or the place changes. If only the photos change, they stay, so that nothing disappears while somebody gives the keyword *puppy* to the first dog. An empty page looks anew with every change, because nothing can disappear from it.

## Chosen without Dave

| When | Folium | Why | To change |
| --- | --- | --- | --- |
| A search finds nothing | Takes the near words by itself and says which | An empty page helps nobody, and the line keeps it honest | Easy |
| The near words are a bad guess, as *snake* for *crocodile* | Shows them all the same, with the line | Folium cannot tell good guesses from bad ones, and one click takes them off | Easy |
| A word has no near one, as a name of a person | Finds nothing with it, and offers the search without it | Otherwise every beach would look as if *Anna* were there | Easy |
| A word is a place, a date, a camera or a lens as well as a thing | Takes no near words for it | Who types *Paris* or *2019* means it | Easy |
| You said *Not This One* to *dog* | The near word does not find that photo either | ADR 005: corrections survive | Easy |
| The switch for suggested tags is off | Near words come from your own keywords only | The same rule as for every search | Easy |
| You write in another language than English | There are no near words | macOS's list for English is the one that was tried | Later |
| Photos in *Deleted at source* have the words as they stand | The line says how many, and leads there | They are a better answer than a near word | Easy |

## How

- **The list of word meanings is macOS's own**, `NLEmbedding` of the framework NaturalLanguage: 57,000 English words, part of macOS, used on the Mac without network. One small file, `WordMeanings.swift`, may use it: words in, distances out. Nothing else of a photo or a search goes there, and it keeps nothing. The guard knows the file by its checksum and looks through it like every other. It refuses the import everywhere else, and in every file by name what the same framework has for loading or writing models: `NLContextualEmbedding`, `NLModel`, `NLGazetteer`, `NLTagger` and `requestAssets`. Writing a list changes the file, and with it the checksum. Each has a test of the guard. `tools/meanings.py` tries the real list on a Mac.
- **Nobody may use the framework's own list of neighbours.** It never gives more than 50 and leaves near ones out (*snow* for *snowy*). The distance to each word of the library is right, and fast.
- **The filter of a search carries the near words**: for each word of the search, others that count as well. The engine adds them to the condition that the word has anyway, as whole words of keywords and suggested tags. So counting, pages, places and the timeline need nothing new. The rule for an album, *only suggested* and *keep them first* get the same words, split by the same function.
- **The engine says what the words of a search are** (certain or a thing, and whether anything has it) and which words the library has. The app asks the list and decides on reach, in a part that is tested without a Mac and with a stand-in for the list.
- **The view remembers the near words. A pin keeps only the choice**, in a field that old pins do not have.

## Known risks

- Everything was tried with single words and drawings. How good it is with Dave's photos is **NOT VERIFIED**.
- Photos without a suggested tag or a keyword are found by nothing of this. The line that says how many were not looked at stays.
- An update of macOS can change the list.
- A rule can have 100 parts, and every keyword and tag with one of the words is one. A Smart Album of a search whose near words are in very many tags is refused with *there are too many conditions*.
