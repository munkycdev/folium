# ADR 041 · Trips and colours

**2 January 2027** · Under ADR 005, 007, 010, 015, 025 and 034
**Status** · A design, before any code

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. Nothing here opens an original. It works from the catalog and the small pictures that are there already.

## What Dave can do after this step

Explore gets two of the four pages that still say *Coming later*.

1. **Events & trips**: a card for each trip, with its picture, its name, its days and the number of photos.
2. **Colours**: a card for each colour that Dave's photos have a lot of, with a picture and a stripe in that colour.

Both work like every other page of Explore: a click narrows the photos to them, other filters go on working, and the result can be saved as an album.

## Trips

3. **A trip is a stretch of days away from home.** It is worked out from the days and places that the catalog knows. Nothing about it is stored, so better rules or better places give better trips, and nothing has to be taken back.
4. **Home** is the area of 60 km around the place where photos were taken on the most different days, in the 12 months around the day in question. It counts as home only if those days lie in at least four different months. So it moves with Dave, and somebody who photographs only on journeys has no home. Without a home every stretch of two days or more with places is a trip.
5. **A day is away** if most of its photos with a place are more than 75 km from home. Days without any photo that has a place belong to a trip only between two days that are away. Up to two days without photos do not end a trip. A day at home does.
6. **A trip has at least 10 photos**, and can be one day long.
7. **The rule behind it is its days**: taken from the first to the last. So photos of a camera without GPS belong to it if they are from those days. An album saved from it keeps these days for good.
8. **Its name** comes from the places with the most photos: *Seabrook*, or *Forks & Lake Crescent* if the first has less than half. If no two places have half together, it is the state or region, and if that differs, the country. The days stand below it. Two trips can have the same name.
9. **Events** are days that are full for this library and not part of a trip, by the rule that Explore has for *A full day* (ADR 015). They are called by their place, or *A full day*.
10. The latest comes first. The page shows at most 60, and says how many there are.
11. **For you** takes the latest two trips that are at least a year old or from this month into its suggestions, as the mockup has a featured trip. They can be dismissed like the others.

## Colours

12. **Seven colours**: the six of the mockup, *Amber*, *Terracotta*, *Moss*, *Teal*, *Blue* and *Slate*, and *Violet*, because otherwise a field of lavender would have none.
13. **Measured on the small picture** that the catalog has of every photo, on the Mac, by arithmetic and not by a model. Each pixel gets a colour by its hue if it has enough of it, and *Slate* if it is grey and neither near black nor near white. A photo has a colour if that covers at least a quarter of it, so it can have two or three or none.
14. **Kept beside the catalog**, with the suggested tags, because it can be measured again. A new version of the measure does all of them again, in the background.
15. **A condition for albums**, *Colour is Teal*. A photo that was not measured yet is *not known*, as everywhere (ADR 015). It is stored by its name. If a later version draws the line between two colours elsewhere, the members of such an album change.
16. An edited version in front shows the colours of its own small picture, because that is the picture on the card.
17. Measuring takes about 2 milliseconds for each photo and runs when nothing else does. Until it is through, the page says for how many photos it is not known.

## What Dave did not specify

| In the terms of a user | Chosen |
|---|---|
| How far away a trip begins | 75 km from home |
| A day trip | Counts, from 10 photos on |
| Photos without GPS | Belong to the trip whose days they share |
| A day at home in the middle of a journey | Ends the trip, and a second one begins |
| Correcting a trip | Save it as an album and change that. The page itself cannot be changed |
| When does a photo have a colour | If it covers a quarter of it |
| Black and white photos | *Slate*, if they are mostly grey |

## Not in this step

People and pets, *Recently rediscovered*, similar shots. Naming a trip by hand. Events found by what is in the pictures.

## To check

- A made up library with a home that moves, a journey across New Year, one without GPS in the middle, a day trip, and one of a person without a home.
- No trip is called after a place where nobody was.
- Each colour finds a made up picture of it, and a grey one finds only *Slate*.
- A million photos: the page of trips within a second, a colour within 200 ms.
- In the running app: both pages against the mockup, a card chosen and taken back, and an album saved from each.
