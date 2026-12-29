using System.Net;

namespace Folium.Web.Tests;

/// <summary>ADR 008, *Access and later contributions*, for a guest who has only a browser.</summary>
public sealed class GuestTests : IDisposable
{
    private const string Page = "/a/coast", View = "/a/coast/bbbbb", Small = "/a/coast/bbbbb/small.jpg", Large = "/a/coast/bbbbb/large.jpg";

    private readonly TwoAlbums albums = new();
    private readonly Site site;

    public GuestTests() => site = new(albums);

    public void Dispose() => site.Dispose();

    [Fact]
    public async Task A_code_opens_its_album_and_every_picture_in_it()
    {
        var guest = site.Visitor();
        using var opened = await guest.Enter("CEDAR-111");

        Assert.Equal(HttpStatusCode.SeeOther, opened.StatusCode);
        Assert.Equal(Page, opened.Headers.Location?.ToString());
        Assert.Contains("A secret coast", await guest.Read(Page), StringComparison.Ordinal);
        Assert.Contains("Sand", await guest.Read(View), StringComparison.Ordinal);
        foreach (var path in new[] { Small, Large })
        {
            using var picture = await guest.See(path);
            Assert.Equal("image/jpeg", picture.Content.Headers.ContentType?.MediaType);
            Assert.Equal(TwoAlbums.Bytes, await picture.Content.ReadAsByteArrayAsync(TestContext.Current.CancellationToken));
        }
    }

    [Theory]
    [InlineData("cedar-111")]
    [InlineData("  CEDAR 111 ")]
    [InlineData("cedar111")]
    [InlineData("Cedar\u2013111")]
    public async Task A_code_may_be_typed_carelessly(string code)
    {
        using var opened = await site.Visitor().Enter(code);
        Assert.Equal(HttpStatusCode.SeeOther, opened.StatusCode);
    }

    [Theory]
    [InlineData("")]
    [InlineData("CEDAR-999")] // never given out
    [InlineData("CEDAR-333")] // ended yesterday
    [InlineData("CEDAR-444")] // taken back
    public async Task Any_other_code_opens_nothing_and_all_get_the_same_answer(string code)
    {
        var guest = site.Visitor();
        using var refused = await guest.Enter(code);
        var words = WebUtility.HtmlDecode(await refused.Content.ReadAsStringAsync(TestContext.Current.CancellationToken));

        Assert.Equal(HttpStatusCode.UnprocessableEntity, refused.StatusCode);
        Assert.Contains("That code doesn’t open an album", words, StringComparison.Ordinal);
        Assert.DoesNotContain("secret", words, StringComparison.Ordinal);
        Assert.False(refused.Headers.Contains("Set-Cookie"));
        await SeesNothing(guest);
    }

    [Fact]
    public async Task Nobody_sees_anything_without_a_code() => await SeesNothing(site.Visitor());

    [Fact]
    public async Task An_album_that_exists_looks_like_one_that_does_not()
    {
        var guest = site.Visitor();
        var real = await guest.Read(Page);
        Assert.Contains("invite code", real, StringComparison.Ordinal);
        Assert.Equal(real, (await guest.Read("/a/never")).Replace("/a/never", Page, StringComparison.Ordinal));
        Assert.Equal(await guest.Status(Page), await guest.Status("/a/never"));
    }

    [Fact]
    public async Task The_code_of_another_album_opens_only_that_one()
    {
        var guest = site.Visitor();
        using var opened = await guest.Enter("MOSS-555");
        Assert.Equal(HttpStatusCode.OK, await guest.Status("/a/garden"));
        await SeesNothing(guest);
        // A picture of an album that is closed is not reachable through one that is open.
        Assert.Equal(HttpStatusCode.NotFound, await guest.Status("/a/garden/bbbbb/large.jpg"));
    }

    [Fact]
    public async Task A_second_code_keeps_the_first_album_open()
    {
        var guest = site.Visitor();
        using var first = await guest.Enter("CEDAR-111");
        using var second = await guest.Enter("MOSS-555");
        Assert.Equal(HttpStatusCode.OK, await guest.Status(Page));
        Assert.Equal(HttpStatusCode.OK, await guest.Status("/a/garden"));
    }

    [Fact]
    public async Task Taking_one_invitation_back_stops_its_guests_at_once_and_no_others()
    {
        HttpClient first = site.Visitor(), second = site.Visitor();
        using var one = await first.Enter("CEDAR-111");
        using var two = await second.Enter("CEDAR-222");
        albums.Invitations["one"] = albums.Invitations["one"] with { Revoked = true };

        await SeesNothing(first);
        Assert.Equal(HttpStatusCode.OK, await second.Status(Page));
        Assert.Equal(HttpStatusCode.OK, await second.Status(Large));
    }

    [Fact]
    public async Task An_invitation_that_ends_stops_its_guests()
    {
        var guest = site.Visitor();
        using var opened = await guest.Enter("CEDAR-111");
        albums.Invitations["one"] = albums.Invitations["one"] with { Expires = DateTimeOffset.UtcNow.AddSeconds(-1) };
        await SeesNothing(guest);
    }

    [Fact]
    public async Task An_album_that_is_taken_back_is_gone_for_everybody()
    {
        var guest = site.Visitor();
        using var opened = await guest.Enter("CEDAR-111");
        albums.Editions.Remove("coast", out _);
        await SeesNothing(guest);
        using var again = await guest.Enter("CEDAR-111");
        Assert.Equal(HttpStatusCode.UnprocessableEntity, again.StatusCode);
    }

    [Fact]
    public async Task A_picture_that_was_not_approved_cannot_be_asked_for()
    {
        var guest = site.Visitor();
        using var opened = await guest.Enter("CEDAR-111");
        foreach (var path in new[] { "/a/coast/zzzzz", "/a/coast/zzzzz/large.jpg", "/a/coast/bbbbb/original.jpg", "/a/coast/..%2Fgarden%2Fddddd/large.jpg" })
        {
            Assert.Equal(HttpStatusCode.NotFound, await guest.Status(path));
        }
    }

    [Fact]
    public async Task A_made_up_session_opens_nothing()
    {
        using var opened = await site.Visitor().Enter("CEDAR-111");
        var name = opened.Headers.GetValues("Set-Cookie").Single().Split('=')[0];
        var guest = site.Visitor();
        guest.DefaultRequestHeaders.Add("Cookie", name + "=one");
        await SeesNothing(guest);
    }

    [Fact]
    public async Task The_session_is_kept_from_scripts_and_other_sites()
    {
        using var opened = await site.Visitor().Enter("CEDAR-111");
        var cookie = opened.Headers.GetValues("Set-Cookie").Single();
        Assert.StartsWith("__Host-", cookie, StringComparison.Ordinal);
        foreach (var part in new[] { "secure", "httponly", "samesite=lax", "path=/" })
        {
            Assert.Contains(part, cookie, StringComparison.OrdinalIgnoreCase);
        }
    }

    [Fact]
    public async Task No_browser_or_cache_on_the_way_keeps_what_guests_see_and_no_search_engine_lists_it()
    {
        var guest = site.Visitor();
        using var opened = await guest.Enter("CEDAR-111");
        foreach (var path in new[] { Page, View, Small, Large })
        {
            using var answer = await guest.See(path);
            Assert.True(answer.Headers.CacheControl?.NoStore, path);
            Assert.Contains("noindex", answer.Headers.GetValues("X-Robots-Tag").Single(), StringComparison.Ordinal);
        }
    }

    [Fact]
    public async Task Guessing_is_slowed_down_for_the_guesser_only()
    {
        var guesser = site.Visitor("198.51.100.1");
        for (var n = 0; n < 10; n++)
        {
            using var refused = await guesser.Enter("CEDAR-90" + n);
            Assert.Equal(HttpStatusCode.UnprocessableEntity, refused.StatusCode);
        }

        using var slowed = await guesser.Enter("CEDAR-111");
        Assert.Equal(HttpStatusCode.TooManyRequests, slowed.StatusCode);
        Assert.Contains("Too many tries", await slowed.Content.ReadAsStringAsync(TestContext.Current.CancellationToken), StringComparison.Ordinal);

        // An address that the guesser puts in front of its own does not help.
        using var disguised = await site.Visitor("192.0.2.99, 198.51.100.1").Enter("CEDAR-111");
        Assert.Equal(HttpStatusCode.TooManyRequests, disguised.StatusCode);
        using var other = await site.Visitor("198.51.100.2").Enter("CEDAR-111");
        Assert.Equal(HttpStatusCode.SeeOther, other.StatusCode);
    }

    [Fact]
    public async Task Good_codes_do_not_count_as_guesses()
    {
        // A family on one connection opens an album together.
        for (var n = 0; n < 25; n++)
        {
            using var opened = await site.Visitor().Enter("CEDAR-111");
            Assert.Equal(HttpStatusCode.SeeOther, opened.StatusCode);
        }
    }

    [Fact]
    public async Task All_addresses_of_one_connection_share_its_tries()
    {
        for (var n = 0; n < 10; n++)
        {
            using var refused = await site.Visitor($"2001:db8:1:2::{n:x}").Enter("CEDAR-90" + n);
        }

        using var slowed = await site.Visitor("2001:db8:1:2:ffff::1").Enter("CEDAR-111");
        Assert.Equal(HttpStatusCode.TooManyRequests, slowed.StatusCode);
        using var other = await site.Visitor("2001:db8:1:3::1").Enter("CEDAR-111");
        Assert.Equal(HttpStatusCode.SeeOther, other.StatusCode);
    }

    [Fact]
    public async Task A_wrong_code_stays_in_the_field()
    {
        using var refused = await site.Visitor().Enter("CEDAR-11");
        Assert.Contains("value=\"CEDAR-11\"", await refused.Content.ReadAsStringAsync(TestContext.Current.CancellationToken), StringComparison.Ordinal);
    }

    [Theory]
    [InlineData(View, View)]
    [InlineData("/a/garden/ddddd", Page)] // of another album
    [InlineData("https://example.org/a/coast/", Page)]
    [InlineData("//example.org/a/coast/", Page)]
    [InlineData("/a/coast/../../open", Page)]
    [InlineData("/a/coast/zzzzz", Page)]
    public async Task A_link_to_a_picture_leads_there_after_the_code_and_nowhere_else(string link, string leads)
    {
        var guest = site.Visitor();
        Assert.Contains($"name=\"to\" value=\"{View}\"", await guest.Read(View), StringComparison.Ordinal);
        using var opened = await guest.Enter("CEDAR-111", to: link);
        Assert.Equal(leads, opened.Headers.Location?.ToString());
    }

    [Fact]
    public async Task Codes_are_never_written_to_the_log()
    {
        using var opened = await site.Visitor().Enter("CEDAR-111");
        using var refused = await site.Visitor().Enter("CEDAR-998");
        Assert.NotEmpty(site.Log);
        Assert.DoesNotContain(site.Log, line => line.Contains("CEDAR", StringComparison.OrdinalIgnoreCase));
    }

    [Theory]
    [InlineData("PUT")]
    [InlineData("DELETE")]
    [InlineData("PATCH")]
    [InlineData("POST")]
    public async Task Guests_can_send_and_change_nothing(string method)
    {
        var guest = site.Visitor();
        using var opened = await guest.Enter("CEDAR-111");
        foreach (var path in new[] { Page, View, Large })
        {
            using var request = new HttpRequestMessage(new(method), path) { Content = new ByteArrayContent(TwoAlbums.Bytes) };
            using var answer = await guest.SendAsync(request, TestContext.Current.CancellationToken);
            Assert.InRange((int)answer.StatusCode, 400, 499);
        }

        Assert.Equal(HttpStatusCode.OK, await guest.Status(Large));
    }

    private static async Task SeesNothing(HttpClient guest)
    {
        foreach (var path in new[] { Page, View })
        {
            using var answer = await guest.See(path);
            Assert.Equal(HttpStatusCode.Forbidden, answer.StatusCode);
            Assert.DoesNotContain("secret", await answer.Content.ReadAsStringAsync(TestContext.Current.CancellationToken), StringComparison.Ordinal);
        }

        Assert.Equal(HttpStatusCode.NotFound, await guest.Status(Small));
        Assert.Equal(HttpStatusCode.NotFound, await guest.Status(Large));
    }
}
