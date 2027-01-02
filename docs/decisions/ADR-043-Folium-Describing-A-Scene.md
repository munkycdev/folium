# ADR 043 · Finding a photo by describing it

**2 January 2027** · Under ADR 001, 005, 007, 011, 022, 028 and 034
**Status** · Dave asked for all features that version 1 still lacks, and *search by describing a scene* was on the list. Proposed, not yet challenged by another Claude.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. Nothing here opens an original. What is made can be made again and lies beside the catalog.

## What it is for

Somebody remembers a photo and not its name, its place or its tags: *the puppy by the ocean*, *camping below snowy peaks*. They type that and see it among the first photos. Today such a search finds nothing, because every word has to be found as it stands, also *the* and *by*.

## What was measured

On Dave's Mac (M5, macOS 27.4), in the closed sandbox without network, with drawn pictures only.

- **The model that suggests tags can also say one sentence**, in the same answer: "A dog walks on a beach near a palm tree and an umbrella." Tags alone took 0.7 s a picture, tags with the sentence 0.8 s, and 1.1 s where there is more to see. So 2 to 3 hours for 10,000 photos in place of 2.
- **How to find a picture by other words.** 40 scenes, eight things at each of five places, so that every question has near misses. 14 questions in other words than the scene's. How often the right one was among the first three: 2 with the same words only, 2 with other words that the model gives for the search (and 1 to 2 s of waiting), 12 with macOS's own list of word meanings. Earlier, with 21 scenes, whole sentences compared with each other did worse than words (8 against 11 of 12).

Real photos and a library of thousands: **NOT VERIFIED**. The measurements say which way is better, and not how good it is.

## What it does

1. **The search stays as it is.** All words must be found in names, keywords, places, suggested tags and so on. What it finds today it finds tomorrow, in the same order.
2. **If it finds nothing, Folium shows what comes closest**, the best first, at most 60 photos. The line above says so: *Nothing has all of these words. These come closest.* Nothing close enough: *No matches here*, as today.
3. **If it finds something**, *Close matches too* in the same line adds the others behind them.
4. **Close is what has a word of nearly the same meaning.** *Puppy* is near *dog*, *ocean* near *beach*. For every word of the search the nearest word of the photo counts, and a photo has the mean of them. A word that the ordinary search finds for the photo counts as the same, so *dog in Portland 2024* uses the place and the year. Little words such as *the* and *by* count for nothing. The filters and the place that is open hold as always.
5. **The inspector shows the sentence** under *Suggested*, as what Folium sees. It cannot be changed or kept yet. Keeping it as a caption would be a new thing that Folium stores, which is for Dave.
6. **Nobody else gets it.** Smart Albums, exports, shared albums and guests know nothing of sentences. A search that shows what comes closest cannot become a Smart Album. It can be pinned, and does the same again then.
7. **Photos that have tags already are looked at once more**, after all others, for the sentence. Until then they are found by their tags and keywords alone, and the line says how many wait.

## What a sentence may say about people

The rule of ADR 034 holds: that somebody is there, and nothing else about them. The model is told so. The engine reads each sentence before it is kept. *Man*, *woman* and *lady* become *person*, *boy* and *girl* become *child*. A sentence that says anything about looks, origin, belief or health beside a word for people is not kept at all, and neither are its words. A list catches much and not everything.

## Chosen without Dave

| When | Folium | Why | To change |
| --- | --- | --- | --- |
| A search finds nothing | Shows the closest photos by itself and says so | An empty page helps nobody, and the line keeps it honest | Easy |
| The closest photos are shown | Has them in their own order. The choice of order and the timeline are off meanwhile | By date the best ones would be lost among the others | Easy |
| A search is a file name or has a number that nothing has | Shows nothing close | *DSCF1234* has no meaning | Easy |
| A word is unknown, as a name of a person | It counts as not found, so that fewer photos come close enough | Otherwise *Anna on the beach* would show every beach as if Anna were there | Easy |
| You said *Not This One* to *dog* | The word does not count for that photo here either, and a sentence with it is not shown | ADR 005: corrections survive | Easy |
| A photo is looked at once more | Its suggested tags come from the new answer. What you kept or refused stays | One question is simpler than two, and the answers hardly differ | Easy |
| The switch *Suggested tags* is off | No sentences, none shown, none searched | It is the same look at the same picture | Easy |
| You search in another language | Finds nothing close | The sentences are English, as the tags are | Later |
| Apple Intelligence is off or macOS is older than 27 | The closest photos come from keywords and places alone | It still helps with *puppy* and the keyword *Dog* | Easy |

## How

- **`Suggesting.swift` asks for the sentence too.** It stays the only file that may use the model. Its checksum changes, and a Claude that did not write it looks at it. No new right is needed.
- **The list of word meanings is macOS's own** (`NLEmbedding` of the framework NaturalLanguage): 57,000 English words, each with 300 numbers, part of macOS, used on the Mac, without network. One small file, `WordMeanings.swift`, may use it: words in, distances out. **The guard forbids that framework today, so this waits for Dave's yes.** Nothing of a photo goes there but single words. Until then, and where macOS has no such list, only equal words count.
- **Beside the catalog**, in the file of the small pictures, each look gets one more text, `sentence`. Empty means that there is none or that it was not kept, and nothing at all means that it was never asked for.
- **The engine orders the words** of all sentences, suggested tags and keywords in memory, as it does with tags, and tells the app which words there are. The app returns for each word of the search those within reach and how far they are. The engine ranks the photos. So the ranking is tested without a Mac.
- **The window checks use the stand-ins**: fixed sentences and a short list of meanings.

## Known risks

- The distances were tried with simple pictures. Where *close enough* ends may have to move once Dave has used it.
- Words alone cannot tell *a dog chasing a child* from *a child chasing a dog*.
- A sentence can be wrong or hurtful without a word from the list. It stays on this Mac.
