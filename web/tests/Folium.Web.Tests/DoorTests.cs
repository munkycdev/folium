using System.Net;
using Folium.Web.Publishing;

namespace Folium.Web.Tests;

/// <summary>ADR 030, *The door for publishing*: who may add, what, and what a refusal says.</summary>
public sealed class DoorTests : IAsyncLifetime
{
    private readonly Published albums = new();

    public async ValueTask InitializeAsync() => await albums.WithTwoAlbums();

    public ValueTask DisposeAsync() => albums.DisposeAsync();

    [Theory]
    [InlineData("GET", "/publish/journal")]
    [InlineData("GET", "/publish/journal/1")]
    [InlineData("PUT", "/publish/journal/8")]
    [InlineData("GET", "/publish/pictures/PICTURE")]
    [InlineData("PUT", "/publish/pictures/PICTURE")]
    public async Task Nobody_gets_in_without_the_key(string method, string path)
    {
        path = path.Replace("PICTURE", Journal.Checksum(Published.LargeB), StringComparison.Ordinal);
        var body = method == "PUT" ? Published.LargeB : null;
        var files = albums.Shelf.Files.Count;
        using var bare = new HttpRequestMessage(new(method), path) { Content = body is null ? null : new ByteArrayContent(body) };
        using var answer = await albums.Door.SendAsync(bare, TestContext.Current.CancellationToken);
        Assert.Equal(HttpStatusCode.Unauthorized, answer.StatusCode);

        using var stranger = new Mac(albums.Clock);
        var (status, text) = await stranger.Send(albums.Door, new(method), path, body);
        Assert.Equal(HttpStatusCode.Unauthorized, status);
        Assert.Contains("unknown key", text, StringComparison.Ordinal);
        Assert.Equal(files, albums.Shelf.Files.Count);
    }

    [Fact]
    public async Task A_signature_is_good_for_one_request_only()
    {
        // The headers of one request in front of another path, method and content.
        using var signed = new HttpRequestMessage(HttpMethod.Get, "/publish/journal/1");
        await using var recorded = new Recorded();
        using var client = new HttpClient(recorded) { BaseAddress = new("https://localhost") };
        await albums.Mac.Send(client, HttpMethod.Get, "/publish/journal/1");
        foreach (var (method, path) in new[] { ("GET", "/publish/journal/2"), ("GET", "/publish/journal"), ("PUT", "/publish/journal/1") })
        {
            using var other = new HttpRequestMessage(new(method), path);
            foreach (var header in recorded.Headers)
            {
                other.Headers.TryAddWithoutValidation(header.Key, header.Value);
            }

            using var answer = await albums.Door.SendAsync(other, TestContext.Current.CancellationToken);
            Assert.Equal(HttpStatusCode.Unauthorized, answer.StatusCode);
        }
    }

    [Theory]
    [InlineData(-121, HttpStatusCode.Unauthorized)]
    [InlineData(-119, HttpStatusCode.OK)]
    [InlineData(119, HttpStatusCode.OK)]
    [InlineData(121, HttpStatusCode.Unauthorized)]
    public async Task Reading_needs_the_right_time(int seconds, HttpStatusCode expected)
    {
        var (status, text) = await albums.Mac.Send(albums.Door, HttpMethod.Get, "/publish/journal", time: albums.Clock.GetUtcNow().ToUnixTimeSeconds() + seconds);
        Assert.Equal(expected, status);
        Assert.Equal(expected == HttpStatusCode.Unauthorized, text.Contains("wrong time", StringComparison.Ordinal));
    }

    [Fact]
    public async Task Taking_back_works_with_a_wrong_clock()
    {
        var entry = albums.TakeBack(Published.Coast, Published.One);
        var (status, _) = await albums.Mac.Send(albums.Door, HttpMethod.Put, $"/publish/journal/{entry.Number}", albums.Mac.Seal(entry.ToText()), time: 5);
        Assert.Equal(HttpStatusCode.Created, status);
    }

    [Fact]
    public async Task The_Mac_reads_back_what_it_has_published()
    {
        var (status, text) = await albums.Mac.Send(albums.Door, HttpMethod.Get, "/publish/journal");
        Assert.Equal(HttpStatusCode.OK, status);
        Assert.Equal($"{{\"next\":{albums.Next}}}", text);
        Assert.StartsWith("folium-entry-1.", (await albums.Mac.Send(albums.Door, HttpMethod.Get, "/publish/journal/1")).Text, StringComparison.Ordinal);
        Assert.Equal(HttpStatusCode.OK, (await albums.Mac.Send(albums.Door, HttpMethod.Get, "/publish/pictures/" + Journal.Checksum(Published.LargeB))).Status);
        Assert.Equal(HttpStatusCode.NotFound, (await albums.Mac.Send(albums.Door, HttpMethod.Get, "/publish/journal/999")).Status);
    }

    [Fact]
    public async Task A_new_Mac_takes_over_and_the_old_one_can_do_nothing_new()
    {
        var old = albums.Mac;
        using var replacement = new Mac(albums.Clock);
        var last = albums.Next - 1;
        await using var site = new Site(albums.Shelf, albums.Clock, ("Publisher:Keys:0:Key", old.PublicKey), ("Publisher:Keys:0:Until", $"{last}"), ("Publisher:Keys:1:Key", replacement.PublicKey));
        var door = site.Visitor();

        // What the old one has published still counts.
        using var opened = await site.Visitor().Enter("CEDAR-1111-2222-3333");
        Assert.Equal(HttpStatusCode.SeeOther, opened.StatusCode);
        var close = albums.Close(Published.Coast);
        Assert.Equal(HttpStatusCode.Unauthorized, (await old.Enter(door, close)).Status);
        Assert.Equal(HttpStatusCode.BadRequest, (await replacement.Send(door, HttpMethod.Put, $"/publish/journal/{close.Number}", old.Seal(close.ToText()))).Status);
        Assert.Equal(HttpStatusCode.Created, (await replacement.Enter(door, close)).Status);
    }

    [Fact]
    public async Task A_number_that_is_too_low_opens_nothing_that_was_taken_back()
    {
        const string code = "CEDAR-1111-2222-3333";
        var close = albums.Close(Published.Coast);
        Assert.Equal(HttpStatusCode.Created, (await albums.Mac.Enter(albums.Door, close)).Status);
        using var replacement = new Mac(albums.Clock);
        foreach (var until in new[] { close.Number, close.Number - 1 })
        {
            await using var site = new Site(albums.Shelf, albums.Clock, ("Publisher:Keys:0:Key", albums.Mac.PublicKey), ("Publisher:Keys:0:Until", $"{until}"),
                ("Publisher:Keys:1:Key", replacement.PublicKey));
            using var answer = await site.Visitor().Enter(code);
            Assert.NotEqual(HttpStatusCode.SeeOther, answer.StatusCode);
        }
    }

    [Fact]
    public async Task A_picture_has_to_be_the_one_that_was_signed()
    {
        var picture = Jpeg.Of(300, 200, 9);
        var (status, _) = await albums.Mac.Send(albums.Door, HttpMethod.Put, "/publish/pictures/" + Journal.Checksum(Published.LargeB), picture);
        Assert.Equal(HttpStatusCode.BadRequest, status);
        (status, _) = await albums.Mac.Send(albums.Door, HttpMethod.Put, "/publish/pictures/" + Journal.Checksum(picture), picture, claimed: Published.LargeB);
        Assert.Equal(HttpStatusCode.BadRequest, status);
        Assert.Equal(HttpStatusCode.Created, (await albums.Mac.Upload(albums.Door, picture)).Status);
        Assert.Equal(HttpStatusCode.OK, (await albums.Mac.Upload(albums.Door, picture)).Status);
    }

    public static TheoryData<string, byte[]> Telling()
    {
        byte[] start = [0xFF, 0xD8], end = [0xFF, 0xD9], frame = Jpeg.Frame(300, 200);
        return new()
        {
            { "camera, time and place", [.. start, .. Jpeg.Header, .. Jpeg.Part(0xE1, [.. "Exif\0\0"u8, 1, 2, 3]), .. frame, .. Jpeg.Data, .. end] },
            { "place between two scans", [.. start, .. frame, .. Jpeg.Data, .. Jpeg.Part(0xE1, 1, 2), .. Jpeg.Data, .. end] },
            { "colour profile", [.. start, .. Jpeg.Part(0xE2, [.. "ICC_PROFILE\0"u8]), .. frame, .. Jpeg.Data, .. end] },
            { "captions", [.. start, .. Jpeg.Part(0xED, [.. "Photoshop 3.0\0"u8]), .. frame, .. Jpeg.Data, .. end] },
            { "comment", [.. start, .. Jpeg.Part(0xFE, [.. "at home"u8]), .. frame, .. Jpeg.Data, .. end] },
            { "smaller picture in the header", [.. start, .. Jpeg.Part(0xE0, [.. "JFIF\0"u8, 1, 1, 0, 0, 1, 0, 1, 1, 1, 9, 9, 9]), .. frame, .. Jpeg.Data, .. end] },
            { "something behind the end", [.. Jpeg.Of(300, 200), .. Jpeg.Of(300, 200)] },
            { "one byte behind the end", [.. Jpeg.Of(300, 200), 0] },
            { "no end", Jpeg.Of(300, 200)[..^2] },
            { "no picture", [.. start, .. frame, .. end] },
            { "words among the tables for colours", [.. start, .. Jpeg.Part(0xDB, [.. "at home"u8]), .. frame, .. Jpeg.Data, .. end] },
            { "words behind a table for colours", [.. start, .. Jpeg.Part(0xDB, [0, .. new byte[64], .. "at home"u8]), .. frame, .. Jpeg.Data, .. end] },
            { "words among the tables for codes", [.. start, .. Jpeg.Part(0xC4, [0, 1, .. new byte[15], 7, .. "at home"u8]), .. frame, .. Jpeg.Data, .. end] },
            { "words in the distance of restarts", [.. start, .. Jpeg.Part(0xDD, [0, 8, .. "at home"u8]), .. frame, .. Jpeg.Data, .. end] },
            { "words behind the size", [.. start, .. Jpeg.Part(0xC0, [8, 0, 200, 1, 44, 1, 1, 0x11, 0, .. "at home"u8]), .. Jpeg.Data, .. end] },
            { "words before the picture data", [.. start, .. frame, .. Jpeg.Part(0xDA, [1, 1, 0, 0, 63, 0, .. "at home"u8]), 1, 2, .. end] },
            { "a PNG", [0x89, .. "PNG"u8] },
            { "nothing", [] },
        };
    }

    [Theory]
    [MemberData(nameof(Telling))]
    public async Task A_file_that_holds_more_than_its_picture_is_never_stored(string what, byte[] file)
    {
        var files = albums.Shelf.Files.Count;
        var (status, text) = await albums.Mac.Upload(albums.Door, file);
        Assert.True(status == HttpStatusCode.BadRequest, what);
        Assert.Contains("refused", text, StringComparison.Ordinal);
        Assert.Equal(files, albums.Shelf.Files.Count);
    }

    [Fact]
    public void A_picture_with_all_its_tables_is_one_for_guests() => Assert.Equal((300, 200, null), GuestPicture.Look(
        [0xFF, 0xD8, .. Jpeg.Header, .. Jpeg.Part(0xDB, [0, .. new byte[64], 0x11, .. new byte[128]]), .. Jpeg.Part(0xDD, 0, 8), .. Jpeg.Frame(300, 200),
            .. Jpeg.Part(0xC4, [0, 1, 2, .. new byte[14], 7, 8, 9, 0x10, 1, .. new byte[15], 7]), .. Jpeg.Data, 0xFF, 0xD9]));

    [Fact]
    public async Task A_small_picture_of_another_photo_is_refused()
    {
        var other = Published.Photos[0] with { Id = "eeeeeeeeeeee", Small = Published.SmallB };
        var (status, text) = await albums.Mac.Enter(albums.Door, albums.Live(Published.Coast, Published.Edition("Mixed up", other)));
        Assert.Equal(HttpStatusCode.BadRequest, status);
        Assert.Contains("another shape", text, StringComparison.Ordinal);
    }

    [Fact]
    public async Task A_picture_that_is_too_large_is_refused()
    {
        var (status, _) = await albums.Mac.Upload(albums.Door, new byte[GuestPicture.MostBytes + 1]);
        Assert.Equal(HttpStatusCode.RequestEntityTooLarge, status);

        // More pixels than were promised, although the file is small.
        var huge = ("ffffffffffff", Small: Jpeg.Of(480, 320, 7), Large: Jpeg.Of(6000, 4000, 7));
        await albums.Upload(huge);
        var (refused, text) = await albums.Mac.Enter(albums.Door, albums.Live(Published.Coast, Published.Edition("Too large", huge)));
        Assert.Equal(HttpStatusCode.BadRequest, refused);
        Assert.Contains("too large", text, StringComparison.Ordinal);
    }

    public static TheoryData<string, Func<Entry, Entry>> Faulty() => new()
    {
        { "no title", e => e with { Edition = e.Edition! with { Title = " " } } },
        { "no photos", e => e with { Edition = e.Edition! with { Pictures = [] } } },
        { "a cover from elsewhere", e => e with { Edition = e.Edition! with { Cover = "dddddddddddd" } } },
        { "the same photo twice", e => e with { Edition = e.Edition! with { Pictures = [.. e.Edition.Pictures, e.Edition.Pictures[0]] } } },
        { "the name of a file as an id", e => e with { Edition = e.Edition! with { Pictures = [e.Edition.Pictures[0] with { Id = "DSCF6069.jpg" }], Cover = "DSCF6069.jpg" } } },
        { "another size", e => e with { Edition = e.Edition! with { Pictures = [e.Edition.Pictures[0] with { Width = 5 }] } } },
        { "a title in the address", e => e with { Album = "evenings-by-the-sea" } },
        { "another number", e => e with { Number = e.Number + 1 } },
        { "another form", e => e with { Form = 2 } },
        { "an unknown kind", e => e with { Kind = "hidden" } },
        { "an invitation beside it", e => e with { Invitation = new("one222222222") } },
    };

    [Theory]
    [MemberData(nameof(Faulty))]
    public async Task An_entry_with_a_fault_is_refused_and_not_stored(string what, Func<Entry, Entry> spoil)
    {
        var entry = spoil(albums.Live(Published.Coast, Published.Edition("A secret coast", Published.Photos)));
        var (status, text) = await albums.Mac.Send(albums.Door, HttpMethod.Put, $"/publish/journal/{albums.Next}", albums.Mac.Seal(entry.ToText()));
        Assert.True(status == HttpStatusCode.BadRequest, what + ": " + text);
        Assert.False(albums.Shelf.Files.ContainsKey($"journal/{albums.Next:D8}"));
    }

    [Fact]
    public async Task A_place_beside_a_photo_is_refused()
    {
        var text = System.Text.Encoding.UTF8.GetString(albums.Live(Published.Coast, Published.Edition("A secret coast", Published.Photos)).ToText())
            .Replace("\"width\"", "\"latitude\":47.9,\"width\"", StringComparison.Ordinal);
        var (status, _) = await albums.Mac.Send(albums.Door, HttpMethod.Put, $"/publish/journal/{albums.Next}", albums.Mac.Seal(System.Text.Encoding.UTF8.GetBytes(text)));
        Assert.Equal(HttpStatusCode.BadRequest, status);
    }

    [Fact]
    public async Task A_site_without_a_store_takes_nothing_and_still_shows_its_first_page()
    {
        await using var site = new Microsoft.AspNetCore.Mvc.Testing.WebApplicationFactory<Program>().WithWebHostBuilder(host => host.UseSetting("Publisher:Keys:0:Key", albums.Mac.PublicKey));
        using var visitor = site.CreateClient();
        Assert.Equal(HttpStatusCode.OK, await visitor.Status("/"));
        Assert.Equal(HttpStatusCode.Unauthorized, (await albums.Mac.Upload(visitor, Published.LargeB)).Status);
        using var refused = await visitor.Enter("CEDAR-1111-2222-3333");
        Assert.Equal(HttpStatusCode.UnprocessableEntity, refused.StatusCode);
    }

    private sealed class Recorded : HttpMessageHandler, IAsyncDisposable
    {
        public List<KeyValuePair<string, IEnumerable<string>>> Headers { get; } = [];

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            Headers.AddRange(request.Headers);
            return Task.FromResult(new HttpResponseMessage());
        }

        public ValueTask DisposeAsync()
        {
            Dispose();
            return ValueTask.CompletedTask;
        }
    }
}
