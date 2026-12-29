using System.Text.Json;

namespace Folium.Web.Guests;

/// <summary>The one album that is published today: made-up pictures that came with the site, and a code that everybody may know.</summary>
public sealed class SampleAlbum : IPublications
{
    public const string Code = "CEDAR-482";

    public const string Album = "evenings-in-the-hills";
    private static readonly Invitation Everybody = new("sample", Album, InviteCode.Hash(Code));
    private readonly string folder = Path.Combine(AppContext.BaseDirectory, "Albums", Album);
    private readonly Edition edition;

    public SampleAlbum()
    {
        using var file = File.OpenRead(Path.Combine(folder, "edition.json"));
        edition = JsonSerializer.Deserialize<Edition>(file, JsonSerializerOptions.Web)!;
    }

    public Edition? Live(string album) => album == Album ? edition : null;

    public Invitation? WithCodeHash(string hash) => hash == Everybody.CodeHash ? Everybody : null;

    public Invitation? WithId(string id) => id == Everybody.Id ? Everybody : null;

    // The name of a file is put together only from an id that the edition holds.
    public Stream? Open(string album, string picture, PictureSize size) =>
        Live(album)?.Pictures.FirstOrDefault(p => p.Id == picture) is { } approved
            ? File.OpenRead(Path.Combine(folder, $"{approved.Id}-{(size == PictureSize.Small ? "small" : "large")}.jpg"))
            : null;
}
