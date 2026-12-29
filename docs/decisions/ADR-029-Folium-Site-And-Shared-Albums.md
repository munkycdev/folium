# ADR 029 · The site, and the way to shared albums

**28 December 2026** · Under ADR 001, 008 and 011. It starts M6
**Status** · Dave asked for "a landing page for folium at folium.munkyc.dev which is also the kick-off for shared albums", and chose **the landing page only** for the launch (card, 9:33 PM Pacific). The page says that shared albums are coming. The rest are defaults, listed at the end

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. The site can only show what was published. Taking an album or a code back changes who sees it, never what is stored.

## What there is now

`web/` holds an ASP.NET Core app with one page. It has no form, no script, no cookie and no way to an album. It shows made-up landscapes that `web/art/landscapes.py` draws, and windows of the app from its nightly checks, with made-up photos. No photograph by anybody is on it, neither Dave's nor those of `design/`.

**Why not a static page**, as munkyc.dev is. ADR 008 asks for a check of the invitation on every request of a guest, thumbnails included. A static host cannot do that, so the page would have to move as soon as the first album exists. ADR 001 had chosen ASP.NET Core on Azure for sharing.

**Why it can live in this repository.** It shares no code with the app. Its checks are in a workflow of their own (`web.yml`), a change of `web/` starts no Mac, and nothing in `web/` can reach a catalog, a drive or a source. The guard's rules for the app do not change.

**How it ends.** With the bar that every app of munkyc.dev has, below the page's own footer: a link to munkyc.dev that says "this app has siblings". It is copied from Bibliotaph, and looks the same in light and dark. Its two fonts hold only the letters of these words, so a check pins the words.

**Where it runs.** One container in the Container Apps environment that Bibliotaph uses, with images in GitHub's registry. `web/infra/setup.ps1` makes the place, and a new version goes live when the workflow `web` is started by hand on `main`. Whether each merge may do that is a question for Dave. GitHub signs in without a secret and may change this one app only.

## What comes next

Each of these is a change of its own. The store keeps data, so it gets a challenge to its design before any code, and two reviewers (ADR 011).

| Step | Result |
| --- | --- |
| 1 | This page |
| 2 | Guests open an album with an invite code. Tried with made-up pictures |
| 3 | A private store for editions and invitations on the host. An edition goes live as a whole or not at all. Nothing in the store ever expires by itself |
| 4 | The page Shared in the app: choose from an album, see it as a guest does, publish. First to a made-up host inside of the checks |
| 5 | Changes to a live album, for review before they go out. Codes that end or are taken back |
| 6 | Story, Timeline and videos |
| 7 | Favourites, comments and downloads, each off until it is turned on for an album |

**Step 2 is built already and was taken out** when Dave chose the page only. It is in the history at commit `2bce7a4`, with its 36 checks of what guests may and may not see and two reviews. Take it from there rather than write it again. What the reviews taught:

- Look the invitation up on each request, also for a picture, so that taking a code back works at once.
- Count only wrong codes, ten a minute for each connection. A family opens an album together from one address, and one connection has a whole /64 of IPv6.
- A link to a picture asks for the code and then leads to that picture. Back leads to the album, not through every picture.
- The code goes in the body of a request, never in an address or a log. A closed album looks like one that never existed.
- The mockup's codes, a word and three digits, are too short for real albums: about a million tries find one.
- Restarting the site signs guests out until the key of the cookies lies in the store.

**Dave decides before step 3:** how the site knows that it is Dave's Mac that publishes, and that real photos may leave the Mac at all.

## Defaults that Dave did not specify

1. There is exactly one instance, always on, so that nobody waits for a start.
2. The page does not count visitors.
3. Repairs of .NET reach the site only with a new version, because nothing goes live by itself.
4. The page says that there is no download, and lists what works, what is being built and what is planned. It has to be kept true.

## Not proven

Safari, a real iPhone, VoiceOver and the real Azure are **NOT VERIFIED**. The browser checks use Chromium at three sizes. The setup script ran against a pretend Azure only.
