# ADR 041 · Trips and colours

**2 January 2027** · Under ADR 005, 007, 010, 015, 025 and 034
**Status** · A design. A separate Claude tried the first version on made up libraries and found 16 faults. This is the corrected one. Trips and colours are built (2 January)

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. Nothing here opens an original. It works from the catalog and the small pictures that are there already.

## What Dave can do after this step

Explore gets two of the four pages that still say *Coming later*.

1. **Events & trips**: a card for each trip, with its picture, its name, its days and the number of photos.
2. **Colours**: a card for each colour that Dave's photos have a lot of, with a picture and a stripe in that colour.

Both work like every other page of Explore: a click narrows the photos to them, other filters go on working, and the result can be saved as an album.

## Trips

3. **A trip is a stretch of days away from home.** It is worked out from the days and places that the catalog knows. Nothing about it is stored, so better rules or better places give better trips, and nothing has to be taken back.
4. **Home** is an area of 60 km around a place. For each month Folium looks at the half year before and after it, and takes the area with photos in the most different months, and among equal ones that with the most days. It has to be at least four months. Its middle is the spot of 15 km with the most days in it. **A second home**, such as a cottage, is such a spot more than 60 km away, to which somebody comes back from the first in at least four different months of that time, and either stays overnight at least four times or comes in as many months, or on as many days, as there are photos at home. So day trips to the same mountain do not make it a home, and nor do three months in one foreign city. If a year has no home, that of the whole library counts, and if there is none at all, every stretch of two days or more with places is a trip. The page says where home is, as *Away from Seattle*, so that a wrong guess can be seen.
5. **A day is away** if at least a quarter of its photos with a place are more than 75 km from every home. So photos that somebody else took at home on the same days do not cut a trip up.
6. **What ends a trip**: a day with photos at home and not enough away, or more than two days without any photo that has a place. Four such days if the trip goes on within 100 km.
7. **A trip has at least 10 photos**, rejected ones not counted, and can be one day long. At least 3 of them say that they were taken away from home. One alone can be a picture that somebody sent.
8. **The rule behind it is its days**: taken from the first to the last. So photos of a camera without GPS belong to it. An album saved from it keeps these days for good.
9. **Its name** comes from the photos that are away: *Seabrook*, or *Forks & Lake Crescent* if the first has less than half. If these two have less than half together, it is the state or region with at least half, else the country, else the two places. The days stand below it. Two trips can have the same name, so the page and the filter above the photos tell them apart by their days.
10. **By year**, the latest first, as in the timeline. All of them, not only the latest. Beside the year stands *Away from Seattle*, so that a wrong home can be seen.
11. **One question to the engine** for all cards, whose work does not grow with the number of trips.
12. *Events* in the title stays, because the mockup has it, but what is not a journey is not found yet. A full day at home is suggested in *For you*, as before. Until that changes the page is called *Trips*.

## Colours, after the trips

13. **Seven colours**: the six of the mockup, *Amber*, *Terracotta*, *Moss*, *Teal*, *Blue* and *Slate*, and *Violet*, because otherwise a field of lavender would have none. Red counts as *Terracotta*.
14. **Measured on the small picture** of the original, never on that of an edit, as ADR 034 has it for tags. On the Mac, by arithmetic and not by a model. The picture is brought to sRGB first and measured in OKLab.
15. **Stored in the catalog as seven shares** for each file, with the version of the measure. Not as a yes or no, so the line that decides can move without measuring again, and not beside the catalog, because an album can depend on it and would be empty after a restore.
16. **A photo has a colour** if that covers at least a fifth of it. The first guess was a quarter, and a made up sunset had none.
17. **A condition for albums**, *Colour is Teal*. A photo that was not measured yet is *not known*, as everywhere (ADR 015).
18. **An index for each colour, and one question** that counts all seven. With 200,000 photos it takes a third of a second.
19. **The dots among the filters**, as the mockup has them, with *Violet* before *Slate*. A dot and a card of the page are the same choice. They were left out so far because they were taken for colour labels.
20. **Measured in the background**, as soon as a small picture is there, also while the drive is away. The window hears of it after ten seconds, and then less and less often, up to once a minute, because every time it asks for everything again. The page says how many photos are not measured yet. A picture that cannot be opened is not tried again.
21. **The card shows the best photo of its colour**: not rejected, with the most stars, and then with the most of the colour.

| Colour | Hue in OKLab | Least chroma | Lightness |
|---|---|---|---|
| Terracotta | 350 to 52 | 0.105 | 0.25 to 0.90 |
| Amber | 52 to 110 | 0.105 below 68, else 0.08 | 0.35 to 0.95 |
| Moss | 110 to 165 | 0.035 | 0.22 to 0.95 |
| Teal | 165 to 232 | 0.04 | 0.22 to 0.95 |
| Blue | 232 to 285 | 0.04 | 0.20 to 0.95 |
| Violet | 285 to 350 | 0.05 | 0.20 to 0.95 |
| Slate | any | below 0.03 | 0.35 to 0.78 |

Tried on 18 made up scenes: skin, sand and snow have none of these, a forest is *Moss*, a clear sky *Blue*. A golden skin tone still counts as *Amber*.

## What Dave did not specify

| In the terms of a user | Chosen |
|---|---|
| How far away a trip begins | 75 km from home |
| A day trip | Counts, from 10 photos on |
| A cottage or a family with many nights there | Is a home from four stays over night within a year, so going there is no trip |
| The same mountain for a day, many times | A trip each time, unless it is in every month with photos at home. Then it counts as a home |
| Two outings in different directions, with two days without photos between them | One trip |
| The first months after moving | The new home can look like a trip for a few months |
| Photos without GPS | Belong to the trip whose days they share |
| Photos that somebody else took at home on those days | Belong to it too, because the rule is the days. They do not give it its name |
| A day at home in the middle of a journey | Ends the trip, and a second one begins |
| A camera that stayed on the time of home | Its first photos can fall on the day before the trip |
| Correcting a trip | Save it as an album and change that. The page itself cannot be changed |
| When does a photo have a colour | If it covers a fifth of it |
| A RAW and its JPEG with different colours | Each colour finds the photo. A rule for two colours at once wants them in the same file |
| An edit that changes the colours | The photo keeps the colours of its original, so a black and white version can stand under *Teal* |
| Skin and sand | Have no colour, but a golden skin tone counts as *Amber*, and a very pale face that fills the picture as *Slate* |
| Black and white photos, and white walls that came out grey | Count as *Slate* |
| Pink | Has no colour of its own. Strong pink is *Terracotta* |
| Snow in the shade, dry grass | Count as *Blue* and as *Amber* |
| Two dots | The second takes the place of the first. Two colours at once are a rule for a Smart Album |
| A dot of a colour that no photo has | Leads to no photos. The page has no card for it |
| Before all photos are measured | A dot finds only those that are. The page Colours says how many are not, the Catalog does not |
| Rejected photos | Count, as on every page of Explore |
| A video | Counts by its first picture |

## Not in this step

People and pets, *Recently rediscovered*, similar shots. Trips in *For you*: they need a memory of which were dismissed, which stays right if a late card adds a day. Naming a trip by hand. Events found by what is in the pictures.

## To check

- Made up lives: eleven days at home a year and two holidays; a village whose photos have five place names; 86 days in one foreign city; a cottage at most weekends; a move; a partner who takes photos at home meanwhile; a camera without GPS between two day trips; a journey across New Year; nobody's home at all.
- No trip is called after a place where nobody was.
- A large library. Measured with 200,000 photos scattered over 3,000 places of one area, far worse than a real one: 1.6 seconds for all trips, of which a third is reading the days. The page shows that it is looking meanwhile.
- In the running app: the page against the mockup, a card chosen and taken back, two trips with one name told apart, and an album saved from one.
