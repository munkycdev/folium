using System.Runtime.CompilerServices;
using Folium.Web.Guests;
using Folium.Web.Publishing;

namespace Folium.Web.Tests;

/// <summary>
/// What Folium on the Mac writes, the site has to read in the same way. The files are those of the tests in
/// <c>crates/folium-domain</c>, so neither side can change its mind alone.
/// </summary>
public sealed class FromTheMacTests
{
    [Fact]
    public void Entries_of_the_Mac_mean_the_same_here()
    {
        var texts = File.ReadAllLines(Known("entries.txt"));
        var entries = texts.Select(text => Entry.Parse(System.Text.Encoding.UTF8.GetBytes(text))!).ToList();
        Assert.All(entries, entry => Assert.Null(entry.Fault()));
        Assert.All(entries, entry => Assert.Equal("album1111111", entry.Album));
        Assert.Equal([1, 2, 3, 4], entries.Select(entry => entry.Number));
        Assert.Equal([Entry.Live, Entry.Good, Entry.TakenBack, Entry.Closed], entries.Select(entry => entry.Kind));

        var edition = entries[0].Edition!;
        Assert.Equal("Rialto \"Beach\" \\ für Zoë 🌊", edition.Title);
        Assert.Equal("First line\nand a second one.\u0085<b>&amp;</b>", edition.Introduction);
        Assert.Equal("photo2222222", edition.Cover);
        Assert.Equal([("photo1111111", 2048, 1365), ("photo2222222", 1365, 2048)], edition.Pictures.Select(p => (p.Id, p.Width, p.Height)));
        Assert.Equal(Journal.Checksum("1 small"u8.ToArray()), edition.Pictures[0].Small);
        Assert.Equal(Journal.Checksum("2 large"u8.ToArray()), edition.Pictures[1].Large);
        Assert.Equal(new Invited("invitation11", InviteCode.Hash("moss 7k2m q9x4 ht3b")), entries[1].Invitation);
        Assert.Equal(new Invited("invitation11"), entries[2].Invitation);
    }

    [Fact]
    public void A_picture_is_for_guests_only_after_the_Mac_took_everything_else_out()
    {
        Assert.NotNull(GuestPicture.Look(File.ReadAllBytes(Known("camera.jpg"))).Fault);
        Assert.Equal((120, 80, null), GuestPicture.Look(File.ReadAllBytes(Known("guest.jpg"))));
    }

    private static string Known(string name, [CallerFilePath] string here = "") =>
        Path.Combine(Path.GetDirectoryName(here)!, "../../../crates/folium-domain/src/fixtures/guests", name);
}
