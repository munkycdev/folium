# folium.munkyc.dev

The landing page, and the place where guests open shared albums. [ADR 029](../docs/decisions/ADR-029-Folium-Site-And-First-Shared-Album.md) says how it works and what is still missing. Everything it shows is made up.

It needs the .NET 11 SDK. In PowerShell:

```powershell
cd web
dotnet run --project src/Folium.Web                # http://localhost:5000
dotnet test --solution Folium.Web.slnx             # what guests may and may not see
```

The checks in a browser need Node and Playwright, and use the site as it is published:

```powershell
dotnet publish src/Folium.Web -c Release -o out
cd out; dotnet Folium.Web.dll --urls http://localhost:5088   # in a second window
node tests/look.mjs http://localhost:5088 pictures
```

`python art/landscapes.py` draws the pictures again. It needs numpy and Pillow.

## Going live

`infra/setup.ps1` makes everything in Azure once and prints the two DNS records. It also puts the first version live. Later ones go live when the workflow *web* is started on `main`.
