# folium.munkyc.dev

The landing page, and later the place where guests open shared albums. [ADR 029](../docs/decisions/ADR-029-Folium-Site-And-Shared-Albums.md) has the steps. Everything it shows is made up.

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

`python art/landscapes.py` draws the evening behind the first words again. It needs numpy and Pillow. `art/windows.py` makes the windows of Folium and the album, with photos of the National Park Service. They need a Mac: Dave's, or one of GitHub's with the label `windows` on a pull request, which is not proven yet.

## Going live

`infra/setup.ps1` makes everything in Azure once and prints the two DNS records. It also puts the first version live. Later ones go live by themselves: each merge into `main` that changes `web/` does it once the checks of the workflow *web* pass there. A version that does not start leaves the one before it online.
