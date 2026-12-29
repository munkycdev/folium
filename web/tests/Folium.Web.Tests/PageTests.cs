using System.Net;
using System.Text;
using System.Text.RegularExpressions;

namespace Folium.Web.Tests;

/// <summary>The landing page and the sample album, as they are published.</summary>
public sealed partial class PageTests : IDisposable
{
    private readonly Site site = new();

    public void Dispose() => site.Dispose();

    [Fact]
    public async Task The_first_page_says_what_Folium_is_and_that_it_cannot_be_downloaded_yet()
    {
        var page = await site.Visitor().Read("/");
        Assert.Contains("For photo collections bigger than your Mac", page, StringComparison.Ordinal);
        Assert.Contains("no download yet", page, StringComparison.Ordinal);
        Assert.Contains("https://github.com/munkycdev/folium", page, StringComparison.Ordinal);
        Assert.Contains("made-up", page, StringComparison.Ordinal);
    }

    [Fact]
    public async Task The_code_on_the_first_page_opens_the_sample_album()
    {
        var guest = site.Visitor();
        var code = SampleCode().Match(await guest.Read("/")).Groups[1].Value;
        using var opened = await guest.Enter(code);
        var album = await guest.Read(opened.Headers.Location!.ToString());

        Assert.Contains("Evenings in the hills", album, StringComparison.Ordinal);
        Assert.Contains("made-up", album, StringComparison.Ordinal);
        Assert.Equal(10, Own().Matches(album).Count(m => m.Value.Contains("small.jpg", StringComparison.Ordinal)));
    }

    [Fact]
    public async Task Everything_the_pages_show_comes_from_this_site_and_is_there()
    {
        var guest = site.Visitor();
        using var opened = await guest.Enter("CEDAR-482");
        var album = opened.Headers.Location!.ToString();
        var first = Own().Matches(await guest.Read(album)).Select(m => m.Groups[1].Value).First(p => p.StartsWith(album + "/", StringComparison.Ordinal));
        var seen = new HashSet<string>();
        foreach (var page in new[] { "/", "/open", album, first.Replace("/small.jpg", "", StringComparison.Ordinal) })
        {
            var html = await guest.Read(page);
            Assert.DoesNotMatch(Foreign(), html);
            Assert.DoesNotContain("style=\"", html, StringComparison.Ordinal);
            seen.UnionWith(Own().Matches(html).SelectMany(m => m.Groups[1].Value.Split(',')).Select(p => p.Trim().Split(' ')[0]));
        }

        Assert.True(seen.Count > 20);
        foreach (var path in seen)
        {
            Assert.True(await guest.Status(path) == HttpStatusCode.OK, path);
        }
    }

    [Fact]
    public async Task The_pictures_of_the_sample_carry_nothing_but_the_picture()
    {
        var files = Directory.GetFiles(Path.Combine(AppContext.BaseDirectory, "Albums"), "*.jpg", SearchOption.AllDirectories);
        Assert.Equal(20, files.Length);
        foreach (var file in files)
        {
            var text = Encoding.Latin1.GetString(await File.ReadAllBytesAsync(file, TestContext.Current.CancellationToken));
            foreach (var trace in new[] { "Exif", "GPS", "http://ns.adobe.com", "Photoshop" })
            {
                Assert.DoesNotContain(trace, text, StringComparison.Ordinal);
            }
        }
    }

    [Theory]
    [InlineData("/Albums/evenings-in-the-hills/7g2kq-large.jpg")]
    [InlineData("/Albums/evenings-in-the-hills/edition.json")]
    [InlineData("/appsettings.json")]
    [InlineData("/nowhere")]
    public async Task There_is_no_way_around_the_invitation(string path)
    {
        var visitor = site.Visitor();
        Assert.Equal(HttpStatusCode.NotFound, await visitor.Status(path));
        Assert.Contains("isn’t here", await visitor.Read(path), StringComparison.Ordinal);
    }

    [Fact]
    public async Task Browsers_are_told_to_load_nothing_from_elsewhere()
    {
        using var page = await site.Visitor().See("/");
        var policy = page.Headers.GetValues("Content-Security-Policy").Single();
        Assert.Contains("default-src 'none'", policy, StringComparison.Ordinal);
        Assert.Contains("frame-ancestors 'none'", policy, StringComparison.Ordinal);
        Assert.DoesNotContain("unsafe", policy, StringComparison.Ordinal);
        Assert.Equal("nosniff", page.Headers.GetValues("X-Content-Type-Options").Single());
        Assert.False(page.Headers.Contains("Set-Cookie"));
        Assert.False(page.Headers.Contains("Server"));
    }

    [Fact]
    public async Task The_host_can_ask_whether_the_site_works() => Assert.Equal(HttpStatusCode.OK, await site.Visitor().Status("/health"));

    [GeneratedRegex("name=\"code\" value=\"([A-Z]+-[0-9]+)\"")]
    private static partial Regex SampleCode();

    [GeneratedRegex("(?:src|srcset|href)=\"(/[^\"]*)\"")]
    private static partial Regex Own();

    [GeneratedRegex("(?:src|srcset)=\"(?!/)|<link[^>]+href=\"(?!/|https://folium\\.munkyc\\.dev/)")]
    private static partial Regex Foreign();
}
