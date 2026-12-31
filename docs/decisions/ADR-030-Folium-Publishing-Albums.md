# ADR 030 · How an album gets from the Mac to its guests

**29 December 2026** · Under ADR 001, 003, 004, 008, 009, 011, 028 and 029. Steps 2 to 5 of ADR 029
**Status** · Proposed. Dave asked on 29 December 2026: "okay, let's start working on shared albums". Challenged by a separate Claude and corrected, and the key was tried on Dave's Mac. Open answers of Dave are in *What Dave decides*. Step 1 is live since that day, and steps 2 to 4 are built. Of step 4, no album is live yet. They keep to the recommended answers, and no photo of Dave is touched. Dave let the installed app go online for this on 29 December, 11:07 PM Pacific: "From now on", to "The same part, and it may send any album that you approve in Folium. I still ask before the first album with your own photos."

The preservation rule in [`AGENTS.md`](../../AGENTS.md) governs everything here. NEVER delete photos. Preserve every copy. It holds for the host as well: taking an album or a code back changes who sees it, never what is stored.

## What it is for

Dave picks photos, sees them exactly as a guest will, and presses *Publish*. From then on everybody with the code can look at them on a phone, also while the Mac is off. Nothing else leaves the Mac, and nothing that is published ever changes by itself.

```
Folium (no network)            Publisher (network only)        folium.munkyc.dev             Private storage
picks, shows, asks Dave   -->  signs and sends            -->  checks and adds          -->  only ever grows
keeps what was approved        sees no folder, no catalog      shows it to good codes
```

## On the host

1. **The store only grows.** It is one private container in Azure Blob Storage. The site's identity gets a role with two rights: *read* and *add*. Azure's right to add makes a new file, and replacing one needs another right ([Put Blob](https://learn.microsoft.com/en-us/rest/api/storageservices/put-blob?tabs=azure-ad)). So no fault in the site, and nobody who breaks into it, can change or remove a picture. The account has no public access, no shared keys and no rule that expires anything. If somebody with more rights replaces or removes a file by mistake, the older version can be brought back, a removed one for a year, and a lock keeps the account itself from being removed. `setup.ps1` reads every right that the site's identity has there, inherited ones too, and stops if there are more than these two.
2. **There are three kinds of files:** `pictures/<checksum>.jpg`, `journal/<number>`, and `keys/<id>` for the cookies of guests, so that a new version of the site signs nobody out. Each key is a file of its own. Microsoft's ready-made package replaces one file again and again, which this store refuses, so it would break after three months. It is not used. The keys are not encrypted once more: who can read them can read the pictures beside them as well. A second reader, such as a backup, gets the pictures only.
3. **The journal says what counts.** Each entry has the next number and is one of four: *this edition of this album is live*, *this album is closed*, *this invitation is good* (with the hash of its code), *this invitation is taken back*. An edition is inside its entry as a whole: title, introduction, cover, and the pictures in order. The site reads the journal when it starts, before it takes visitors, and looks for the next number when what it knows is more than five seconds old. If the store does not answer, guests get "try again later".
4. **Taken back is final.** An invitation that was taken back never becomes good again. Closing an album ends all its invitations. Opening it again needs a new approval and new codes.
5. **An edition goes live as a whole or not at all.** Its pictures are added first. The entry is accepted only if every picture that it names is there, and its bytes are read again and match. A number can be taken only once, so two entries can never both be the next one.
6. **Every entry is signed by the Mac**, and the site checks the signature each time it reads. Somebody who can only write to the store can't publish or invite.
7. **An entry that can't be read never blocks the ones after it**, because it can't be removed either. Each entry has the same outer form from the first day: form, number, album and kind. A bad signature uses up its number and has no effect. A good signature on a kind that this version of the site does not know shuts that album until a version knows it. What an album may contain is checked when an entry comes in, and not again later.
8. **The door for publishing** has four requests: add a picture, add an entry, read the journal, read a picture. Each is signed. A repeat changes nothing, because a picture is named by its checksum and an entry has its number. Only for reading the signature also has a time. A refusal says why: *unknown key*, *wrong time*, *that number is taken, the next one is 58*.
9. **The site refuses a picture that says too much**, before it stores it, and the publisher on the Mac makes the same check before it sends. A guest picture is a JPEG of up to 8 MB with its size, its tables and the picture itself. Its colours are sRGB, which a file without a profile means, so a profile is refused as well. Anything else in the file, also behind the end of the picture, is a fault. The small picture has to have the shape of the large one.
10. **The door for guests** is the one that was built and reviewed (commit `2bce7a4`): each request looks the invitation up again, and the browser is told to keep nothing.
11. **Guests can be shut out without Folium.** `setup.ps1 -CloseGuests` closes every album at once, for a Mac that is lost or broken. `-OpenGuests` takes it back. It is one setting of the app in Azure, so the Azure page can do it as well.

## Who may publish

A key pair. The private half is made on Dave's Mac inside its security chip (Secure Enclave), and can't leave it. The site knows the public half only, as a setting that `setup.ps1 -Publisher` puts there once. So there is no password on the Mac, on the site or in GitHub that somebody could steal. A new Mac makes a new key, and the setup is run once more with `-Until` and the number of the last entry of the old one. The old key stays good for the entries it has signed up to that number, and for no new ones.

**Tried on Dave's Mac** (macOS 27.4, 29 December 2026): a closed-off service in an app that is signed for this Mac only makes such a key with CryptoKit and keeps its wrapped form in a file of its own. It was still good after a second start and after an update, and macOS asked nothing. **Not tried:** after a restart of the Mac, or while its screen is locked. Another program of the same user that can read that file could probably sign with it as well, on this Mac only.

**What the key does not protect from:** a new version of the site can show albums or change who may publish, and each merge goes live by itself (Dave, 29 December 2026). So a change to these doors or the store always gets two reviewers. After each rollout the job asks the live site for an album page and a picture without a code, with a wrong code, and to publish without a signature (`web/infra/probe.sh`). If it gets any of them, or the new version does not start, it goes back to the version that answered before and asks that one too. It asks for a test album that is always on the live site, with a code that opens it and one that was taken back. So it also notices a version that shows every album to everybody, or lets a code in that was taken back. The album has six photos of the National Park Service, which are in the public domain, so its codes may stand in the workflow. It was published on 30 December 2026 with `web/tools/test-album.cs`, under a key of its own. Before a rollout the checks in CI try both on an album that they publish.

## On the Mac

1. **Sharing begins with a selection or an album.** Two steps, as in the mockup: *Share a selection* with the photos and the title, then *Approve guest view* with the pictures as guests will get them, and who can open them. The button is *Publish*. It approves exactly this edition, and only that is sent.
2. **Guest pictures are made for the purpose.** Two of each photo: 2048 and 1024 pixels at the longer side, JPEG, in sRGB, because not every guest has a screen with Apple's colours. They come from the picture that shows the photo now: the chosen version, or the original. Nothing is taken over from the file but the picture itself.
3. **What was approved is kept on the Mac**, in a folder that is no cache, named by checksum. *Guest preview* shows these files and not another rendering of the photo. On a new Mac those of the albums that guests can see come back from the site. Closed albums and earlier editions come back with their words, and without their pictures.
4. **Shared albums belong to Folium and not to a catalog.** Each folder that Dave picks has its own catalog (ADR 028), but the site has one journal. So albums, editions, invitations and what waits to be sent are in one file beside the catalogs, and *Shared* shows and takes back every album, whichever folder is open. A catalog is only named as the place where a photo came from. Nothing in this file is changed or removed later, except words that Dave erases (default 29), and recovery points contain it. Codes and their hashes are in a third file that they do not contain (ADR 009). If that is lost, the codes still work, but Folium can't show them, and Dave makes new ones. A backup of the Mac holds the codes, readable, beside the pictures.
5. **Sending survives a restart**, a sleeping Mac and a lost network. It goes on by itself, because the approval stands. *Stop* ends it as long as the edition is not live. A newer approved edition of the same album takes the place of one that is still being sent.
6. **Taking back goes first, and takes with it what waits** for the same album or invitation, in the same step. Folium says *Guests can still get in* until the site has confirmed it and ten seconds have passed, and also warns before it quits.
7. **After a restore** Folium reads the journal of the site before anything else, and the site is right. A waiting edition needs a new yes. A waiting *taken back* is sent. The same holds for a copy of the file, such as one that Time Machine or a new Mac brings back: Folium remembers which file on the disk it was and notices another one. A copy that was written into the same file, or a disk that was set back as a whole, it can't notice this way. For those, and for every other, it holds if the site knows an entry that this file never sent. What was closed or taken back after the copy was made and did not reach the site is lost with it, so the page then asks to look through which albums should be open. Until the site was asked, Folium doesn't say of anything in such a copy that nobody gets in.
8. **The app stays without a network.** A service of its own sends. It has the sandbox and the right to the network and no other. It gets the bytes of approved guest pictures and the text of entries, holds the key, knows one address and follows no redirect. It is not the service of the online map, so that the part of Folium that asks somebody else for a map never holds a picture. The guard names both, with their exact rights.

**How it is built** (step 2). `crates/folium-catalog/src/shared.rs` keeps the albums in `shared.sqlite`, the codes in `codes.sqlite` and the pictures in *Guest pictures*, all in one folder beside those of the catalogs. Every table only grows, and SQLite refuses a change or a removal, for the codes too. The part that says what to send (`shared/line.rs`) never goes online itself. It hands out one request at a time and takes in the answer, so the service that sends needs no judgement and no file, and the tests play the site without a network.

- An entry is written down as *sent* before it goes out. If no answer comes, nobody knows whether the site has it, so the next thing is always a look at the journal, and never the same entry under another number.
- If something arrives after the site seemed not to have it, and it was taken back meanwhile, it is taken back once more. Folium notices it at its next look, so it also looks a minute after a request that was cut off, and once more after ten. It gives an entry a long time to be answered.
- If the site knows fewer entries than before, nothing is sent at all, not even a *taken back*, until somebody has looked at it.
- An answer counts only if it is one of the site. The sign-in page of a hotel can say *200* as well.
- The site hands out an entry as it is stored and does not check its signature then. So the service checks each one with the public key, and hands on one that fails in the outer form of an entry, but without its text, so that it is passed over as unreadable. The engine can't do it.
- If the file is gone and codes, pictures or recovery points are still there, Folium says so and begins nothing by itself. If a restored file is gone and the one before it is still there, that one is used, as a copy. One that was begun anew asks the site at each start until it has read everything once. **Not built:** a new Mac whose place for the albums is empty does not know that there may be some, so it does not ask the site.
- An entry that this Folium can't read as one it knows makes its album *Unknown*: guests may see it, it can be closed, and it can't be shared again before Folium is updated. **Known gap:** if that is the only entry of an album, the page does not list it.
- For each photo it is kept which file it shows, and for each edition from which catalog, by its random name and never by a path, and from which album there.
- `crates/folium-domain/src/fixtures/guests/` holds entries and a picture that the tests of both sides read, so neither can change its mind alone.

**The part that sends** (step 4). `FoliumSend` is a service in the bundle, like the one for the map (ADR 028).

- **What Folium can say to it** is one of five things: which number is next, read this entry, add this entry, read this picture, add this picture. There is no way to say an address. A picture goes out only under its own checksum. The service puts on the address, the time and the signature. It has the sandbox and the right to the network, and gets no file, no folder and no name of one. Folium may open several folders, one after the other, and all have the albums in common.
- **It says nothing about this Mac** but its key and its time, and like every connection the address that it comes from: no cookies, *Folium* as its name, and English as its language. It follows no answer to another address and keeps nothing of an answer.
- **The key is made when the site is first asked for something**, so never before somebody shares. Its wrapped form is in the settings of the service. A key is never replaced, also not one that the chip does not take. If macOS can't write it down, it is not used. **A known weakness:** if macOS loses these settings, Folium makes a new key, and the site has to learn it. A file of its own would tell *lost* from *never made*, and needs a new right in the guard.
- **What holds this.** macOS decides that only this service and the one for the map go online, and that neither can read a photo. That it asks nobody but this site is held by its code alone. The guard knows that file, the one with the five requests, and their test by their content, says which rights the service has, and what it is built from.
- **The rehearsal** (`tools/try_shares.py`) runs on a Mac of GitHub, with the program of the real site under its real name on the same Mac. The installed app shares an album before the site knows its key and after, a guest opens it with the code and gets exactly the pictures that Folium made, a code is taken back, and an album is closed while the site has a problem. Those Macs have no security chip, so a rehearsal keeps a key without one. No other app does.

## What a guest gets

An invitation is a link, `folium.munkyc.dev/open#CEDAR-7K2M-Q9X4-HT3B`, or its code typed on the page. What comes after the `#` never reaches a server or a log, and the page takes it out of the address once it has read it. The code is a word and twelve signs from `23456789ABCDEFGHJKMNPQRSTVWXYZ`, which leaves out those that look alike. If somebody types them all the same, O counts as 0, and I and L as 1, also in the word. That is part of what the site stores of a code, so it can never change. Addresses of albums and pictures are random and say nothing about title or file. The same photo in two albums has two addresses. An album shows its title, its introduction and the photos in Dave's order. For a screen reader a photo is *Photo 3 of 40*.

## Steps

Each is a change of its own and is tried with made-up or public domain pictures.

| Step | Result |
| --- | --- |
| 1 | The site has its store, the door for publishing and the door for guests, with taking back and closing. Nothing is published |
| 2 | The engine keeps shared albums, takes guest pictures and leaves everything else in them behind, and says what to send. Its tests play the site. Nothing of the app uses it yet |
| 3 | The page *Shared* in the app, after the mockup, with *Revoke code* and *Close album*, and a pretend site. The app draws the pictures for guests in sRGB |
| 4 | The service that sends, the key, and a rehearsal on a Mac. Then a first album with public domain photos goes live, sent by the real app |
| 5 | Changes to a live album: what is new, changed or withdrawn, for review. A photo that is withdrawn goes at once and alone. Several invitations, an end date. Until then an album has one edition |
| 6 | Story with a map of approved places, Timeline, captions and videos. Then favourites, comments and downloads |

## What Dave decides

1. How the site knows that it is Dave's Mac: the key in its security chip, as above, or signing in with a Microsoft account.
2. Whether Dave's own photos may leave the Mac this way. This also covers what the guard newly allows: one part of Folium that sends pictures to one address.

   **Answered on 29 December 2026, 1:47 PM Pacific:** "Ask me again before the first one". Everything is built and tried with public domain photos.
3. *Answered on 29 December 2026 with "Let me erase words on my Mac".* The title and introduction of an album that was stopped or closed can be erased from Folium's file (default 29).

## The map in albums, later

Dave wants albums to use the online map in the future, and asked for its key in Azure Key Vault, then whether it is a secret at all. It is not: a guest's browser shows it in each request, and MapTiler's [guide](https://docs.maptiler.com/guides/maps-apis/maps-platform/how-to-protect-your-map-key/) has a website lock its key to its domain. Fetching maps on the site, so that nobody sees the key, needs MapTiler's approval and costs extra ([terms, 6.1](https://www.maptiler.com/terms/cloud/)). So the site would need a key of its own that is good for `folium.munkyc.dev` only, as an ordinary setting, and no vault. The free plan has one key, and one that is locked to a website does not work on the Mac, so this takes the paid plan at $30 a month ([prices](https://www.maptiler.com/cloud/pricing/), 29 December 2026). Proposed to Dave: albums begin with Folium's own offline map, which costs nothing and tells MapTiler nothing about guests. Not decided, and not needed before step 6.

## Defaults that Dave did not specify

1. A picture that is withdrawn stays in the private store for good, as the rule asks. If somebody in a photo wants it gone from there too, only Dave can do that, by hand in Azure.
2. Anybody who gets the link or the code can open the album, also when it was forwarded. Folium can't see who did.
3. An album that Dave approved goes online when Folium is open and the Mac has a network, maybe days later, without asking again.
4. Taking back needs Folium to be open and online. It works within seconds. What a guest has seen or saved can't be recalled.
5. Everybody with a code that is good sees each new edition of the album. Folium says so before Dave approves one.
6. Guests get no captions, dates or places in the first version, unless Dave writes them into the title or the introduction.
7. Videos are left out until step 6, and the review says how many.
8. Guest pictures have 2048 pixels, enough for a phone and most screens and too few for a large print. Those on the wall have 1024, so that they are sharp on a phone. What is published keeps its size: only a new edition brings larger ones.
9. An album has at most 1,000 photos, a title of up to 200 signs and an introduction of up to 4,000. The introduction is plain text: its lines stay, and an address in it is no link.
10. A guest stays signed in for 30 days after the last code, on that device and in that browser, which remembers up to 20 invitations. There is no button to sign out. An invitation has no end unless Dave sets one (step 5).
11. Pictures and titles lie in Dave's Azure account in West US, in one data centre. Microsoft encrypts the disks, but an administrator of the account can read them.
12. Published pictures are no backup and never count as one.
13. One Mac publishes. Setting up another ends the first. `setup.ps1 -Publisher KEY -Until NUMBER` does it. If the number is too low, the albums about which the first Mac said more stay shut for guests, so nothing opens again that was closed.
14. A guest without a code sees *This album needs a code* for every album address, also for one that never existed. So nobody can find out which albums there are, and a guest whose link has a typing mistake is asked for a code too.
15. After ten wrong codes in a minute from one connection, that connection waits for the next minute, also with a good code. Albums that are open stay open. People who share a connection share it.
16. The code can be typed in small letters, with or without dashes and spaces, or pasted as the whole link. Without JavaScript the link does not open the album by itself, and the page says where the code is. A code that was mistyped, taken back, or shut out by `-CloseGuests` gets the same answer, so nobody learns which.
17. The page of an album begins with its cover, large, with title and number of photos on it, as in the mockup's *Approve guest view*. The cover is as wide as the window and at most about half as high as the screen, so an upright cover shows only a part. Then come the introduction and all photos, the cover among them, cropped to one of two shapes. On a phone they stand one below the other. A photo that is opened shows whole. The mockup's words *View only* are left out.
18. The first page of the site says since 30 December 2026 that shared albums exist, and has a field for a code at its top right, which Dave asked for. A whole link can be pasted there too. The field says *invite code*, as everywhere else, where Dave wrote *sharing key*. Its button lights up once something is typed, and on a phone the field has a line of its own. A wrong code leads to the page that says so.
19. An album does not say who shared it, and ends with *Shared with Folium* and the bar of munkyc.dev, which all of Dave's sites have.
20. Folium can't see that a photo itself shows a house number or a sign with a place. The review says so.

21. *Stop* before an album was ever live also ends the invitations that wait for it. If it was too late, the album is live, Folium says so, and nobody has a code for it.
22. A closed album can be shared again with a new approval. It keeps its address and needs new codes.
23. If the site does not take something, the album says why, everything else goes on, and Folium tries it again when it starts the next time, or when something else is asked of the site anew.
24. After the file was lost on the same Mac, all albums come back from the site, and those that guests can see with their pictures. Folium then doesn't know the codes or which of Dave's photos they show, and Dave can still take all of them back. If Dave shares the same photo there again, it is recognised by its picture and keeps its address. **Not built:** another Mac has another key, because the chip gives its own to nobody. It can neither show nor close what the old key has signed, because Folium takes nothing for true that its own key has not signed. It says that another Mac has something there. If it has a copy of the list, it shows the state of that copy, and what the old Mac did since is missing or wrong. So the albums are closed before the old Mac goes, or `-CloseGuests` shuts everybody out.
25. Folium looks at the site when it starts, if an album was ever shared, and otherwise never.
26. Pictures that were made for a preview stay in their folder, also if Dave does not approve the album. They are used again for the next one.
27. A picture whose colours are not sRGB, that has to be turned, or that is no whole JPEG is not taken. Folium makes them itself, so that would be a fault of Folium. The message says that the photo itself is fine.
28. A photo is in an album once, in the version that the Catalog shows for it. If Dave wants the RAW and an edited version side by side, they can't both be in yet.
29. Every choice and order that Dave approved stays for good, on the Mac, in its recovery points and, once sent, in Azure, also if it was stopped. The titles and introductions stay too, until Dave erases them (*Dave's decision of 29 December 2026*): only for a whole album, all its editions at once, and only when guests can't see it and nothing of it waits or may still arrive. They are overwritten in Folium's file. Photos, pictures and the list of what was sent stay, and the album shows without a title. Older recovery points, backups of the Mac and Azure keep the words, and the question before it says so. If the file is lost and begun anew from the site, words that had been sent come back, and can be erased again.
30. After a restore, or when another copy of the file is used, invitations that waited end, and new ones are needed. They say *Never sent*.
31. Stopped and closed albums stay in the list.
32. A thousand photos need about 1 GB on the Mac for their guest pictures. That is an estimate. Nothing of it is ever cleared.

The page and its dialogs (step 3):

33. *Share* takes the selected photos. In an album it offers all of it, chosen, and if several photos are selected there, only those are chosen and the others are offered. The mockup offers the whole view everywhere, which in a library of thousands is too much. *Share selection…* in the menu of a photo and *Share* in Quick Look take exactly the selection, also in an album. Of more than 1,000 photos the first are offered, and the dialog says so. Videos are left out before that. If several are selected in an album that large, only those are offered. The name of an album is filled in as the title, as in the mockup. *New share* leads to the Catalog and keeps what was selected there.
34. The photos come in the order that the Catalog shows. The first is the cover, until another one is made the cover with Control and a click.
35. The review shows each picture as guests get it as soon as it is made, and goes on only when all chosen ones are. A photo that can't be read says so and has to be left out by hand.
36. If the original is away with its drive, the picture is made from Folium's large preview, which is larger than what guests get. If there is none, the review waits for the drive. If a chosen version has no finished picture, Folium develops it at once. If that fails, the review says why and the photo is left out. Guests never get the original in its place, because it would show what was edited away.
37. The code is made when Dave presses *Publish*, not before. An album has one code at a time. After *Revoke code* the album stays, and a new code can be made. In the mockup revoking also ends the album, so *Close album* is a button of its own.
38. *Stop publishing* asks nothing, because it can be shared again. *Revoke*, *Close* and *Erase* ask first.
39. *Share again* publishes exactly what was approved last, with a new code. An album whose words were erased can only be shared as a new one.
40. If guests can still get in after something was taken back, Folium asks before it quits.
41. *Guest preview* begins with the album. The mockup's window for typing the code is left out, because the site has it.
42. *Review selection* and the number of the edition come with step 5. Until then the page doesn't have them, and neither the box *3 additional matches still private* nor the word *Edited*.
43. An album of the library that is shared twice makes two shared albums with codes of their own.
44. Whoever leaves the review and shares the same photos again finds title, introduction, choices and cover as they were, until Folium quits. Other photos begin anew.
45. An introduction can be written, which the mockup lacks. *Approve guest view* shows it in full, and a title that is too long for the cover too.
46. *Guest preview* also works for an album that is closed or was never online, so that Dave can see what *Share again* would show. The mockup turns it off.
47. Folium ends with its window, so it asks before it closes the window as well. That question takes the place of every other dialog, and *Stay* leads back to what was written there. For the window there is a menu *File* with *Close* and Command-W, which did nothing before.
48. The page says *Live* and *photos* where the mockup has *Active* and *items*. The code is smaller, because it is longer.
49. Of a RAW file with only a small picture inside, guests get the sharp one that Folium made for the large view (ADR 031), and the small one of the camera if nobody has looked at the photo large yet. Sharing develops none, because it takes seconds for each photo. The review shows which one it is.

The installed app (step 4):

50. The list of shared albums is the same for every folder. A folder that is away takes nothing from it.
51. If the site does not know this Mac yet, the page says so and has *Copy key*. The key is no secret. Everything that was approved waits, and goes online by itself once the site knows the Mac.
52. If the list is damaged or gone, the page offers its newest copy. Only without a copy it offers to begin with what the site shows. Nothing happens by itself, and until then nothing can be shared. The rest of Folium works.
53. After either, the page asks to look through the albums that are live, until somebody says *I have looked*.
54. If an entry got no answer, or one that did not come from the site itself, Folium asks again after a minute and after ten what became of it. Without an answer Folium tries again after five seconds and then less and less often, up to once a minute. *Try again* asks at once.
55. What is taken back does not wait for a picture that is on its way. That picture is sent again later.
56. *Approve guest view* names the site that the pictures go to, and says that they stay in its private store, also after the album is closed. The first page of Folium says that shared albums go online.
57. A Mac without a security chip can't publish. After a move to another Mac the old key can't be used there, and the page says so. **Not built:** a button for a new key.
58. The list is copied along with the catalog, as often as that.
59. After a loss the page does not say that nothing is shared before the site has answered. It says what is in the way.
60. If the site knows something that this list never sent, the list is an older state of itself, such as after the disk was set back. Folium then asks to look through the albums, as after a restore.
61. While another Folium has the list open, this one tries again every minute.

**What the app does not know:** whose photos are in an album. So it can't ask Dave again before the first one with Dave's own photos, as Dave was promised. Until Dave has said yes to that, the site does not get the key of Dave's Mac, and nothing that is approved there can go online. Before it gets the key, somebody also looks that nothing else is waiting there.

## For Dave to choose, once an album can be seen

These came from the review of step 1. Each has a default above and can change without touching what is stored: whether an album says who shared it (19), one photo or two in a row on a phone (17), and how an upright cover shows (17).

## What is proven first

- The role on the real storage: a new file works, a second one of the same name and a removal are refused. What the refusal of a repeat looks like, so that a lost answer is not taken for a fault. Each file goes up in one request, because sending it in pieces needs the right that the site does not have.
- An upload that breaks off at every step: guests see the old edition or the new one and never a mixture.
- A code that is taken back during a visit: the next page and the next picture are refused, also while a new version of the site is starting.
- Closing while an edition or an invitation waits: neither comes after it.
- An entry with a wrong signature, a wrong number, an old key, an unknown kind or a missing picture, and a picture with a place in it, in front of the picture data and behind it.
- Cookies with the clock 100 days on, after a restart.
- The key after a restart of the Mac, with the real app.
