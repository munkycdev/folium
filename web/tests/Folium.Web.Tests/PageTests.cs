using System.Net;
using System.Text.RegularExpressions;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;

namespace Folium.Web.Tests;

/// <summary>The site as it is published. It is one page, and shared albums are only announced (ADR 029).</summary>
public sealed partial class PageTests : IDisposable
{
    private readonly WebApplicationFactory<Program> site = new WebApplicationFactory<Program>().WithWebHostBuilder(host => host.UseEnvironment("Production"));
    private readonly HttpClient visitor;

    public PageTests() => visitor = site.CreateClient(new() { BaseAddress = new("https://localhost"), AllowAutoRedirect = false });

    private static CancellationToken Token => TestContext.Current.CancellationToken;

    public void Dispose() => site.Dispose();

    [Fact]
    public async Task The_page_says_what_Folium_is_and_that_it_cannot_be_downloaded_yet()
    {
        var page = await Read("/");
        Assert.Contains("For photo collections bigger than your Mac", page, StringComparison.Ordinal);
        Assert.Contains("no download yet", page, StringComparison.Ordinal);
        Assert.Contains("https://github.com/munkycdev/folium", page, StringComparison.Ordinal);
        Assert.Contains("National Park Service", page, StringComparison.Ordinal);
    }

    [Fact]
    public async Task A_guest_can_enter_a_code_on_the_first_page_and_is_told_no_code()
    {
        var page = await Read("/");
        Assert.Contains("<form class=\"enter\" method=\"post\" action=\"/open\">", page, StringComparison.Ordinal);
        Assert.Contains("Invite code", page, StringComparison.Ordinal);
        foreach (var part in new[] { "coming", "autofocus", "CEDAR", "OLYMPIC-", "sample album" })
        {
            Assert.DoesNotContain(part, page, StringComparison.OrdinalIgnoreCase);
        }
    }

    /// <summary>The bar's two fonts hold only the letters of these words, so other words need other fonts.</summary>
    [Theory]
    [InlineData("/")]
    [InlineData("/nowhere")]
    public async Task Every_page_ends_with_the_bar_that_all_apps_of_munkyc_dev_share(string path)
    {
        var bar = Bar().Match(await Read(path));
        Assert.True(bar.Success);
        Assert.Contains("href=\"https://munkyc.dev\"", bar.Value, StringComparison.Ordinal);
        Assert.Equal("MUNKYC this app has siblings", string.Join(' ', Tag().Replace(bar.Value, " ").Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries)));
    }

    [Fact]
    public async Task Everything_the_page_shows_comes_from_this_site_and_is_there()
    {
        var html = await Read("/");
        Assert.DoesNotMatch(Foreign(), html);
        Assert.DoesNotContain("style=\"", html, StringComparison.Ordinal);
        Assert.DoesNotContain("<script", html, StringComparison.Ordinal);
        var paths = Own().Matches(html).Select(m => m.Groups[1].Value).Distinct().ToList();
        Assert.True(paths.Count > 8);
        foreach (var path in paths)
        {
            using var answer = await visitor.GetAsync(path, Token);
            Assert.True(answer.StatusCode == HttpStatusCode.OK, path);
        }
    }

    [Theory]
    [InlineData("/nowhere")]
    [InlineData("/a")]
    [InlineData("/appsettings.json")]
    public async Task Any_other_address_says_that_there_is_nothing(string path)
    {
        using var answer = await visitor.GetAsync(path, Token);
        Assert.Equal(HttpStatusCode.NotFound, answer.StatusCode);
        Assert.Contains("isn’t here", await Read(path), StringComparison.Ordinal);
    }

    [Fact]
    public async Task Browsers_are_told_to_load_nothing_from_elsewhere_and_nobody_is_followed()
    {
        using var page = await visitor.GetAsync("/", Token);
        var policy = page.Headers.GetValues("Content-Security-Policy").Single();
        Assert.Contains("default-src 'none'", policy, StringComparison.Ordinal);
        Assert.Contains("frame-ancestors 'none'", policy, StringComparison.Ordinal);
        Assert.DoesNotContain("unsafe", policy, StringComparison.Ordinal);
        Assert.Equal("nosniff", page.Headers.GetValues("X-Content-Type-Options").Single());
        Assert.False(page.Headers.Contains("Set-Cookie"));
        Assert.False(page.Headers.Contains("Server"));
    }

    [Fact]
    public async Task The_host_can_ask_whether_the_site_works()
    {
        using var answer = await visitor.GetAsync("/health", Token);
        Assert.Equal(HttpStatusCode.OK, answer.StatusCode);
    }

    private async Task<string> Read(string path)
    {
        using var answer = await visitor.GetAsync(path, Token);
        return WebUtility.HtmlDecode(await answer.Content.ReadAsStringAsync(Token));
    }

    [GeneratedRegex("<a class=\"munkyc-bar\".*?</a>(?=\\s*</body>)", RegexOptions.Singleline)]
    private static partial Regex Bar();

    [GeneratedRegex("<[^>]+>")]
    private static partial Regex Tag();

    [GeneratedRegex("(?:src|srcset|href)=\"(/[^\"]*)\"")]
    private static partial Regex Own();

    [GeneratedRegex("(?:src|srcset)=\"(?!/)|<link[^>]+href=\"(?!/|https://folium\\.munkyc\\.dev/)")]
    private static partial Regex Foreign();
}
