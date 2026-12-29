# ADR 029 · The site, and the first shared album

**28 December 2026** · Under ADR 001, 008 and 011. It starts M6
**Status** · Dave asked for "a landing page for folium at folium.munkyc.dev which is also the kick-off for shared albums". What the first version offers guests is on a card for Dave. The rest are defaults, listed at the end

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. The site can only read what was published. Taking an album or a code back changes who sees it, never what is stored.

## One site for both

`web/` holds one ASP.NET Core app. It shows the landing page and it opens shared albums, both at folium.munkyc.dev. ADR 001 had chosen ASP.NET Core on Azure for sharing.

**Why not a static page**, as munkyc.dev is: ADR 008 asks for a check of the invitation on every request, thumbnails included. A static host cannot do that, so the page would have to move as soon as the first real album exists.

**Why it can live in this repository.** It shares no code with the app. Its checks are in a workflow of their own (`web.yml`), a change of `web/` starts no Mac, and nothing in `web/` can reach a catalog, a drive or a source. The guard's rules for the app do not change.

**Where it runs.** One container in the Container Apps environment that Bibliotaph uses, with images in GitHub's registry. `web/infra/setup.ps1` makes the place, and a new version goes live when the workflow `web` is started by hand on `main`. Whether each merge may do that is a question for Dave. GitHub signs in without a secret and may change this one app only.

## How a guest gets in

1. The guest types a code on the first page. It is sent in the body of the request, so it is in no address and no log. Spaces, hyphens and case do not matter.
2. The site keeps only a hash of each code. If the code belongs to an invitation that is good, the browser gets a sealed cookie that names the invitation. It holds up to 20, so a guest can have several albums open.
3. **Each request, also for a picture, looks the invitation up again.** Is it still there, not taken back, not over, for this album? Is the album live? Is this picture in it? One no is enough. Taking a code back therefore works at the next request, and guests with another code of the same album notice nothing.
4. A closed album looks the same as one that never existed. A wrong code, one that has ended and one that was taken back get the same answer.
5. Ten wrong codes a minute for each connection. After that the answer is to wait a minute. Good codes do not count, so that a family can open an album together. Of an IPv6 address only the first half counts, because one connection has all of the rest.
6. Pages and pictures of albums say `no-store` and `noindex`. Pictures lie outside of the public folder, and their ids say nothing about the files they came from.

## What the first version is

The landing page, and one sample album with ten made-up landscapes that `web/art/landscapes.py` draws. Its code is on the landing page for everybody. The windows on the page are pictures of the app from its nightly checks, with made-up photos. No photograph by anybody is on the site, neither Dave's nor those of `design/`.

`IPublications` is the only thing between the pages and what is published. The sample is one implementation. The store of real albums will be the other.

## What comes next

Each of these is a change of its own. The second one stores data, so it gets a challenge to its design before any code, and two reviewers (ADR 011).

| Step | Result |
| --- | --- |
| 1 | This site, with the sample |
| 2 | A private store for editions and invitations on the host. An edition goes live as a whole or not at all. Nothing in the store ever expires by itself |
| 3 | The page Shared in the app: choose from an album, see it as a guest does, publish. First to a made-up host inside of the checks |
| 4 | Changes to a live album, for review before they go out. Codes that end or are taken back |
| 5 | Story, Timeline and videos |
| 6 | Favourites, comments and downloads, each off until it is turned on for an album |

**Dave decides before step 2:** how the site knows that it is Dave's Mac that publishes, and that real photos may leave the Mac at all.

## Defaults that Dave did not specify

1. A guest stays signed in for 30 days, unless the code is taken back or ends first.
2. Restarting the site, so also each new version, signs all guests out. They type the code again. Real albums need the key of the cookies in the store of step 2.
3. There is exactly one instance, always on, because of that key and so that nobody waits for a start.
4. Codes look like those of the mockup, a word and three digits. **That is too short for real albums**: about a million tries find one. Real codes need more, and Folium will make them.
5. The page does not count visitors and sets no cookie before a code opens an album.
6. A link to a picture asks for the code and then leads to that picture. In the pictures Back leads to the album, not through all that were seen.
7. Repairs of .NET reach the site only with a new version, because nothing goes live by itself.
8. The page says that there is no download, and lists what works, what is being built and what is planned. It has to be kept true.

## Known and left

After a wrong code and then the right one, Back can show the browser's question whether to send a form again. The page *Too many tries* has no field, and the guest opens the link once more.

## Not proven

That Container Apps puts the address of the visitor last in `X-Forwarded-For`, which the limit of tries needs. To be checked once the site is live. The browser checks use Chromium at three sizes. Safari on an iPhone and VoiceOver are **NOT VERIFIED**.
