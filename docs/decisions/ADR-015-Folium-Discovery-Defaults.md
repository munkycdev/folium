# ADR 015 · Album, rule and discovery defaults

**25 December 2026** · Chosen during M4 under ADR 011
**Status** · Working defaults. Dave has not reviewed them. None blocks further work.

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy.

## Albums

- **Albums never touch a file.** An album is a list of photos in the catalog. Taking a photo out changes the list only.
- **An album is put away, never deleted.** It leaves the sidebar and can come back as it was. Earlier versions of a rule stay in the catalog too.
- **The photographer's word outranks the rule.** Always Include and Keep Out survive a changed rule and a restart. Following the rule again is a third choice, and each change can be undone.
- **A photo that was joined with another keeps one answer.** If both had one, the latest counts.

## Rules

- **There are three answers: yes, no and not known.** A scan that names no camera is neither a Fuji photo nor "not a Fuji photo". It is left out of the album and shown apart, with a count. ADR 005 asks for this for people. It holds for every condition here.
- **Conditions side by side are about one file.** "RAW" and "not on the archive" finds a photo whose RAW is not archived, even when its JPEG is. "None of these" is about every file of the photo.
- **Times are the camera's own clock.** A time of year may run over New Year, and a time of day over midnight.
- **A rule that cannot be read is refused whole.** Folium says so and does not show an album with a condition missing.
- **A rule has at most 100 parts in six levels.**

## Suggestions

Explore suggests only what the catalog already knows, so nothing is analysed and nothing leaves the Mac.

| Suggestion | When |
| --- | --- |
| Around today | Photos within three days of today's date in more than one year |
| A full day | At least 10 photos and twice as many as on a usual day, up to three days |
| A lens over the years | Used in more than one year, but not for most photos, up to two lenses |
| Long exposures | One second or more |

- Each needs at least five photos and shows the rule behind it. Saving keeps exactly that rule.
- A dismissed suggestion stays away until half as many photos again fit it.

The three-day window, the five photos and the other limits are guesses. They need a real library to be judged.

## Known cost

ADR 010 wants 200 ms for a count. At one million photos, counting a rule about files that covers a third of them takes about two seconds, and working out Explore takes about five. The catalog finds the first page of the same rule in a few milliseconds, but the grid waits for the count before it shows anything. The engine answers one question at a time, so other parts of the window can stall meanwhile.

Two steps would help. Showing the first page before the count is small. Keeping the members of each Smart Album up to date in the catalog removes the wait, at the price of more to keep right. I would do the second only once a real library shows that it matters.
