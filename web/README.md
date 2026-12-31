# folium.munkyc.dev

The landing page, and the place where guests open shared albums. [ADR 029](../docs/decisions/ADR-029-Folium-Site-And-Shared-Albums.md) is about the site and [ADR 030](../docs/decisions/ADR-030-Folium-Publishing-Albums.md) about the albums. A test album is live since 30 December 2026.

It needs the .NET 11 SDK. In PowerShell:

```powershell
cd web
dotnet run --project src/Folium.Web                # http://localhost:5000
dotnet test --solution Folium.Web.slnx             # what the page says and loads
```

The checks in a browser need Node and Playwright, and use the site as it is published:

```powershell
dotnet publish src/Folium.Web -c Release -o out
cd out; dotnet Folium.Web.dll --urls http://localhost:5088   # in a second window
node tests/look.mjs http://localhost:5088 pictures
```

Without a store the site has no albums. With a folder as its store and a made-up key, the same checks publish a drawn album and visit it. Start the site like this instead:

```powershell
$env:Publisher__Keys__0__Key = node tests/mac.mjs mac.key
$env:Store__Folder = (New-Item -ItemType Directory store).FullName
cd out; dotnet Folium.Web.dll --urls http://localhost:5088
# and in the second window
$env:KEY = 'mac.key'; node tests/look.mjs http://localhost:5088 pictures
```

`AZURITE=http://127.0.0.1:10000` makes the tests also try the storage of Azure on [Azurite](https://learn.microsoft.com/azure/storage/common/storage-use-azurite). CI always does.

`python art/landscapes.py` draws the evening behind the first words again. It needs numpy and Pillow. `art/windows.py` makes the windows of Folium and the album, with photos of the National Park Service. They need a Mac: Dave's, or one of GitHub's with the label `windows` on a pull request, which is not proven yet.

## Going live

`infra/setup.ps1` makes everything in Azure once and prints the two DNS records. It also puts the first version live. Later ones go live by themselves: each merge into `main` that changes `web/` does it once the checks of the workflow *web* pass there. The workflow then asks the site for what nobody may see without a code (`infra/probe.sh`). If a version gives it away, does not answer or does not start, the one that answered before comes back. For that it uses a test album that is always there.

| | |
| --- | --- |
| `infra/setup.ps1 -Albums` | makes the private storage for albums, which the site can read and add to, and nothing else |
| `infra/setup.ps1 -Publisher KEY` | lets one Mac publish. With `-Until NUMBER` it takes over from the Mac before, whose last entry had that number. The new Mac can neither show nor close what the other one has shared, so close those albums first |
| `tools/test-album.cs` | makes a small album under a key of its own, so that `infra/probe.sh` can ask the site for a real one. Its first lines say how |
| `infra/setup.ps1 -CloseGuests` | shuts all guests out at once, for a Mac that is lost. `-OpenGuests` takes it back |
| `infra/octopus.ps1 -Server ADDRESS` | makes the staging site and what Octopus Deploy needs to put each version there (ADR 032). The live site is not part of it yet |
