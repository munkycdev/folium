using System.Net;
using System.Text;
using Folium.Web.Publishing;
using Microsoft.AspNetCore.DataProtection.KeyManagement;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging.Abstractions;

namespace Folium.Web.Tests;

/// <summary>ADR 030, *On the host*: what counts, in which order, and what can't happen.</summary>
public sealed class JournalTests : IAsyncLifetime
{
    private const string Code = "CEDAR-1111-2222-3333", Coast = Published.Coast, Page = "/a/" + Coast;
    private const string Large = Page + "/bbbbbbbbbbbb/large.jpg";

    private readonly Published albums = new();

    public async ValueTask InitializeAsync() => await albums.WithTwoAlbums();

    public ValueTask DisposeAsync() => albums.DisposeAsync();

    [Fact]
    public async Task An_edition_goes_live_only_with_all_its_pictures()
    {
        var late = ("eeeeeeeeeeee", Small: Jpeg.Of(480, 320, 5), Large: Jpeg.Of(1500, 1000, 5));
        var edition = albums.Live(Coast, Published.Edition("A longer coast", [.. Published.Photos, late]));
        var guest = await Guest();

        // It breaks off after each picture, and guests see the edition before it.
        foreach (var picture in new[] { late.Small, late.Large })
        {
            var (status, text) = await albums.Mac.Enter(albums.Door, edition);
            Assert.Equal(HttpStatusCode.BadRequest, status);
            Assert.Contains("is not there", text, StringComparison.Ordinal);
            Assert.Contains("A secret coast", await guest.Read(Page), StringComparison.Ordinal);
            Assert.Equal(HttpStatusCode.NotFound, await guest.Status(Page + "/eeeeeeeeeeee/small.jpg"));
            await albums.Mac.Upload(albums.Door, picture);
        }

        await albums.Accept(edition);
        Assert.Contains("A longer coast", await guest.Read(Page), StringComparison.Ordinal);
        Assert.Equal(HttpStatusCode.OK, await guest.Status(Page + "/eeeeeeeeeeee/small.jpg"));
    }

    [Fact]
    public async Task Sending_an_entry_twice_changes_nothing_and_another_one_cannot_take_its_number()
    {
        var entry = albums.TakeBack(Coast, Published.One);
        await albums.Accept(entry);
        var files = albums.Shelf.Files.Count;

        // The answer got lost, so Folium sends it again. Its signature is another one each time.
        Assert.Equal(HttpStatusCode.OK, (await albums.Mac.Enter(albums.Door, entry)).Status);
        var (status, text) = await albums.Mac.Enter(albums.Door, albums.Close(Coast) with { Number = entry.Number });
        Assert.Equal(HttpStatusCode.Conflict, status);
        Assert.Contains($"\"next\":{albums.Next}", text, StringComparison.Ordinal);
        Assert.Equal(HttpStatusCode.Conflict, (await albums.Mac.Enter(albums.Door, albums.Close(Coast) with { Number = albums.Next + 1 })).Status);
        Assert.Equal(files, albums.Shelf.Files.Count);
    }

    [Fact]
    public async Task Of_two_entries_at_the_same_moment_one_counts()
    {
        var name = $"journal/{albums.Next:D8}";
        var quicker = albums.TakeBack(Coast, Published.One);
        albums.Shelf.BeforeAdding = n => albums.Shelf.Files.TryAdd(n, albums.Mac.Seal(quicker.ToText()));
        Assert.Equal(HttpStatusCode.Conflict, (await albums.Mac.Enter(albums.Door, albums.Close(Coast))).Status);
        Assert.True(albums.Shelf.Files.ContainsKey(name));

        // The second invitation is still good, so the album was not closed.
        using var opened = await albums.Site.Visitor().Enter("CEDAR-4444-5555-6666");
        Assert.Equal(HttpStatusCode.SeeOther, opened.StatusCode);
        using var refused = await albums.Site.Visitor().Enter(Code);
        Assert.Equal(HttpStatusCode.UnprocessableEntity, refused.StatusCode);
    }

    [Fact]
    public async Task An_invitation_that_was_taken_back_never_becomes_good_again()
    {
        var again = albums.Invite(Coast, Published.Gone, "CEDAR-7777-8888-9999");
        Assert.Equal(HttpStatusCode.BadRequest, (await albums.Mac.Enter(albums.Door, again)).Status);
        Assert.Equal(HttpStatusCode.BadRequest, (await albums.Mac.Enter(albums.Door, albums.Invite(Coast, "new222222222", "CEDAR-7777-8888-9999"))).Status);

        // Not even if such an entry is in the store.
        albums.Shelf.Files[$"journal/{albums.Next:D8}"] = albums.Mac.Seal(again.ToText());
        await albums.Restart();
        using var refused = await albums.Site.Visitor().Enter("CEDAR-7777-8888-9999");
        Assert.Equal(HttpStatusCode.UnprocessableEntity, refused.StatusCode);
    }

    [Fact]
    public async Task Closing_an_album_ends_its_codes_for_good()
    {
        var guest = await Guest();
        await albums.Accept(albums.Close(Coast));
        Assert.Equal(HttpStatusCode.BadRequest, (await albums.Mac.Enter(albums.Door, albums.Invite(Coast, "new222222222", "FERN-1111-2222-3333"))).Status);
        await albums.Accept(albums.Live(Coast, Published.Edition("A secret coast", Published.Photos)));
        Assert.Equal(HttpStatusCode.Forbidden, await guest.Status(Page));
        using var refused = await albums.Site.Visitor().Enter(Code);
        Assert.Equal(HttpStatusCode.UnprocessableEntity, refused.StatusCode);

        await albums.Accept(albums.Invite(Coast, "new222222222", "FERN-1111-2222-3333"));
        using var opened = await albums.Site.Visitor().Enter("FERN-1111-2222-3333");
        Assert.Equal(HttpStatusCode.SeeOther, opened.StatusCode);
    }

    [Fact]
    public async Task What_another_running_version_of_the_site_took_back_is_known_within_five_seconds()
    {
        var guest = await Guest();
        await using (var other = albums.Start())
        {
            Assert.Equal(HttpStatusCode.Created, (await albums.Mac.Enter(other.Visitor(), albums.TakeBack(Coast, Published.One))).Status);
        }

        albums.Clock.Advance(TimeSpan.FromSeconds(5.1));
        Assert.Equal(HttpStatusCode.NotFound, await guest.Status(Large));
        Assert.Equal(HttpStatusCode.Forbidden, await guest.Status(Page));
    }

    [Fact]
    public async Task A_silent_store_shows_nothing_from_memory()
    {
        var guest = await Guest();
        albums.Shelf.Silent = true;
        albums.Clock.Advance(TimeSpan.FromSeconds(6));
        foreach (var path in new[] { Page, Large })
        {
            Assert.Equal(HttpStatusCode.ServiceUnavailable, await guest.Status(path));
        }

        using var entered = await guest.Enter(Code);
        Assert.Equal(HttpStatusCode.ServiceUnavailable, entered.StatusCode);
        Assert.Equal(HttpStatusCode.OK, await guest.Status("/"));

        albums.Shelf.Silent = false;
        albums.Clock.Advance(TimeSpan.FromSeconds(3));
        Assert.Equal(HttpStatusCode.OK, await guest.Status(Page));
    }

    [Fact]
    public async Task A_site_that_starts_while_the_store_is_silent_shows_its_first_page_and_reads_the_journal_later()
    {
        var guest = await Guest();
        albums.Shelf.Silent = true;
        await using var late = albums.Start();
        Assert.Equal(HttpStatusCode.OK, await late.Visitor().Status("/"));
        Assert.Equal(HttpStatusCode.ServiceUnavailable, await late.Visitor().Status(Page));
        albums.Shelf.Silent = false;
        albums.Clock.Advance(TimeSpan.FromSeconds(3));
        Assert.Equal(HttpStatusCode.Forbidden, await late.Visitor().Status(Page));
        Assert.Equal(HttpStatusCode.OK, await guest.Status(Page));
    }

    [Theory]
    [InlineData("nonsense")]
    [InlineData("folium-entry-1.0000000000000000.e30.AAAA")]
    [InlineData("")]
    public async Task An_entry_that_cannot_be_read_has_no_effect_and_stops_nothing(string garbage)
    {
        albums.Shelf.Files[$"journal/{albums.Next:D8}"] = Encoding.UTF8.GetBytes(garbage);
        await albums.Restart();
        Assert.Contains($"\"next\":{albums.Next + 1}", (await albums.Mac.Send(albums.Door, HttpMethod.Get, "/publish/journal")).Text, StringComparison.Ordinal);
        var guest = await Guest();
        Assert.Equal(HttpStatusCode.Created, (await albums.Mac.Enter(albums.Door, albums.TakeBack(Coast, Published.One) with { Number = albums.Next + 1 })).Status);
        Assert.Equal(HttpStatusCode.Forbidden, await guest.Status(Page));
    }

    [Fact]
    public async Task An_entry_that_somebody_else_signed_or_moved_has_no_effect()
    {
        using var stranger = new Mac(albums.Clock);
        albums.Shelf.Files[$"journal/{albums.Next:D8}"] = stranger.Seal(albums.Close(Coast).ToText());
        // The name of the right key, and a signature of another one.
        var close = albums.Close(Coast) with { Number = albums.Next + 1 };
        albums.Shelf.Files[$"journal/{albums.Next + 1:D8}"] = Encoding.UTF8.GetBytes(
            Encoding.UTF8.GetString(stranger.Seal(close.ToText())).Replace(stranger.Id, albums.Mac.Id, StringComparison.Ordinal));

        // Signed by the Mac, for another place in the journal.
        albums.Shelf.Files[$"journal/{albums.Next + 2:D8}"] = albums.Mac.Seal(close.ToText());
        await albums.Restart();
        Assert.Equal(HttpStatusCode.OK, await (await Guest()).Status(Page));
    }

    [Theory]
    [InlineData("{\"form\":1,\"number\":N,\"album\":\"coast2222222\",\"kind\":\"withdrawn\"}")]
    [InlineData("{\"form\":2,\"number\":N,\"album\":\"coast2222222\",\"kind\":\"live\",\"anything\":[1]}")]
    [InlineData("{\"form\":1,\"number\":N,\"album\":\"coast2222222\",\"kind\":\"closed\",\"until\":5}")]
    public async Task A_kind_that_this_version_does_not_know_shuts_its_album_and_no_other(string newer)
    {
        albums.Shelf.Files[$"journal/{albums.Next:D8}"] = albums.Mac.Seal(Encoding.UTF8.GetBytes(newer.Replace("N", $"{albums.Next}", StringComparison.Ordinal)));
        await albums.Restart();
        using var refused = await albums.Site.Visitor().Enter(Code);
        Assert.Equal(HttpStatusCode.UnprocessableEntity, refused.StatusCode);
        using var opened = await albums.Site.Visitor().Enter("MOSS-1111-2222-3333");
        Assert.Equal(HttpStatusCode.SeeOther, opened.StatusCode);

        // The Mac can't add what the site does not know.
        var (status, _) = await albums.Mac.Send(albums.Door, HttpMethod.Put, $"/publish/journal/{albums.Next + 1}",
            albums.Mac.Seal(Encoding.UTF8.GetBytes(newer.Replace("N", $"{albums.Next + 1}", StringComparison.Ordinal))));
        Assert.Equal(HttpStatusCode.BadRequest, status);
    }

    [Fact]
    public async Task An_album_that_is_shut_by_an_unknown_kind_can_still_be_closed()
    {
        // Otherwise a newer site would open it again, although Dave has closed it.
        albums.Shelf.Files[$"journal/{albums.Next:D8}"] = albums.Mac.Seal(Encoding.UTF8.GetBytes(
            $$"""{"form":1,"number":{{albums.Next}},"album":"{{Coast}}","kind":"withdrawn"}"""));
        var (status, text) = await albums.Mac.Enter(albums.Door, albums.Close(Coast) with { Number = albums.Next + 1 });
        Assert.True(status == HttpStatusCode.Created, text);
    }

    [Fact]
    public async Task While_the_store_is_silent_guests_do_not_wait_for_one_another()
    {
        var guest = await Guest();
        albums.Shelf.Silent = true;
        albums.Clock.Advance(TimeSpan.FromSeconds(6));
        albums.Shelf.Requests.Clear();
        var answers = await Task.WhenAll(Enumerable.Range(0, 12).Select(_ => guest.Status(Page)));
        Assert.All(answers, a => Assert.Equal(HttpStatusCode.ServiceUnavailable, a));
        Assert.Single(albums.Shelf.Requests);

        // Two seconds later it is asked again.
        albums.Shelf.Silent = false;
        albums.Clock.Advance(TimeSpan.FromSeconds(3));
        Assert.Equal(HttpStatusCode.OK, await guest.Status(Page));
    }

    [Fact]
    public async Task While_the_store_is_slow_guests_share_one_look()
    {
        // Each look takes longer than what is known stays fresh.
        var slow = new SlowShelf(albums.Shelf, TimeSpan.FromMilliseconds(300));
        using var journal = new Journal(slow, new([new(albums.Mac.PublicKey)]), new FastClock(), NullLogger<Journal>.Instance);
        await Task.WhenAll(Enumerable.Range(0, 8).Select(_ => journal.CatchUp()));
        Assert.InRange(slow.Looks, 1, 2);
    }

    [Fact]
    public async Task A_new_version_of_the_site_signs_nobody_out_also_after_a_hundred_days_of_keys()
    {
        for (var month = 0; month < 5; month++)
        {
            var guest = albums.Site.Visitor();
            using var opened = await guest.Enter(Code);
            var cookie = opened.Headers.GetValues("Set-Cookie").Single().Split(';')[0];
            albums.Clock.Advance(TimeSpan.FromDays(25));

            // What happens every three months by itself. It goes by the clock of the computer, so it is asked for here.
            albums.Site.Services.GetRequiredService<IKeyManager>().CreateNewKey(DateTimeOffset.UtcNow, DateTimeOffset.UtcNow.AddDays(90));
            await albums.Restart();
            var back = albums.Site.Visitor();
            back.DefaultRequestHeaders.Add("Cookie", cookie);
            Assert.Equal(HttpStatusCode.OK, await back.Status(Page));
        }

        Assert.All(albums.Shelf.Requests, request => Assert.Matches("^(read|add|names) ", request));
    }

    [Fact]
    public async Task Everybody_can_be_shut_out_without_Folium()
    {
        using var opened = await albums.Site.Visitor().Enter(Code);
        var cookie = opened.Headers.GetValues("Set-Cookie").Single().Split(';')[0];
        await albums.Restart(("Guests:Closed", "true"));
        using var refused = await albums.Site.Visitor().Enter(Code);
        Assert.Equal(HttpStatusCode.UnprocessableEntity, refused.StatusCode);

        // Somebody who is in already is shut out as well.
        var guest = albums.Site.Visitor();
        guest.DefaultRequestHeaders.Add("Cookie", cookie);
        Assert.Equal(HttpStatusCode.Forbidden, await guest.Status(Page));
        Assert.Equal(HttpStatusCode.NotFound, await guest.Status(Large));
        Assert.Equal(HttpStatusCode.OK, (await albums.Mac.Send(albums.Door, HttpMethod.Get, "/publish/journal")).Status);
    }

    [Fact]
    public async Task Nothing_in_the_store_is_ever_asked_for_twice_under_another_content()
    {
        // Each name is added once. Whatever was there before stays byte for byte.
        var before = albums.Shelf.Files.ToDictionary();
        await albums.Accept(albums.Live(Coast, Published.Edition("Another title", Published.Photos)));
        await albums.Accept(albums.Close(Coast));
        await albums.Mac.Upload(albums.Door, Published.LargeB);
        Assert.All(before, file => Assert.Same(file.Value, albums.Shelf.Files[file.Key]));
        Assert.Equal(before.Count + 2, albums.Shelf.Files.Count);
    }

    private async Task<HttpClient> Guest()
    {
        var guest = albums.Site.Visitor();
        using var opened = await guest.Enter(Code);
        Assert.Equal(HttpStatusCode.SeeOther, opened.StatusCode);
        return guest;
    }

    /// <summary>A clock on which 300 ms are more than five seconds.</summary>
    private sealed class FastClock : TimeProvider
    {
        public override long GetTimestamp() => System.GetTimestamp() * 100;
    }

    private sealed class SlowShelf(RecordingShelf shelf, TimeSpan delay) : IShelf
    {
        private int looks;

        public int Looks => looks;

        public async Task<byte[]?> Read(string name)
        {
            // The end of the journal is where each look stops.
            if (!shelf.Files.TryGetValue(name, out var bytes))
            {
                Interlocked.Increment(ref looks);
                await Task.Delay(delay, TestContext.Current.CancellationToken);
            }

            return bytes;
        }

        public Task<Stream?> Open(string name) => shelf.Open(name);

        public Task<bool> Add(string name, byte[] content) => shelf.Add(name, content);

        public Task<IReadOnlyList<string>> Names(string prefix) => shelf.Names(prefix);
    }
}
