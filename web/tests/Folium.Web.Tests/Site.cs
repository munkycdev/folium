using System.Collections.Concurrent;
using System.Globalization;
using System.Net;
using System.Security.Cryptography;
using Folium.Web.Publishing;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.AspNetCore.TestHost;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Time.Testing;

namespace Folium.Web.Tests;

/// <summary>A store in memory that remembers each request. Like the real one it can only read and add.</summary>
public sealed class RecordingShelf : IShelf
{
    public ConcurrentDictionary<string, byte[]> Files { get; } = new();

    public ConcurrentQueue<string> Requests { get; } = new();

    public bool Silent { get; set; }

    /// <summary>Runs just before a file is added, as if somebody else were quicker.</summary>
    public Action<string>? BeforeAdding { get; set; }

    public Task<byte[]?> Read(string name) => Task.FromResult(Answer("read", name) ? Files.GetValueOrDefault(name) : null);

    public async Task<Stream?> Open(string name) => await Read(name) is { } bytes ? new MemoryStream(bytes, writable: false) : null;

    public Task<bool> Add(string name, byte[] content)
    {
        BeforeAdding?.Invoke(name);
        return Task.FromResult(Answer("add", name) && Files.TryAdd(name, content));
    }

    public Task<IReadOnlyList<string>> Names(string prefix) =>
        Task.FromResult<IReadOnlyList<string>>([.. Files.Keys.Where(name => Answer("names", prefix) && name.StartsWith(prefix, StringComparison.Ordinal))]);

    private bool Answer(string request, string name)
    {
        Requests.Enqueue(request + " " + name);
        return Silent ? throw new IOException("The store is silent.") : true;
    }
}

/// <summary>The real site in this process, with a store that can outlive it.</summary>
public sealed class Site(RecordingShelf shelf, TimeProvider clock, params (string Name, string Value)[] settings) : WebApplicationFactory<Program>
{
    public ConcurrentQueue<string> Log { get; } = new();

    protected override void ConfigureWebHost(IWebHostBuilder builder)
    {
        builder.UseEnvironment("Production");
        builder.ConfigureLogging(logging => logging.ClearProviders().SetMinimumLevel(LogLevel.Trace).AddProvider(new Recorder(Log)));
        foreach (var (name, value) in settings)
        {
            builder.UseSetting(name, value);
        }

        builder.ConfigureTestServices(services => services.AddSingleton<IShelf>(shelf).AddSingleton(clock));
    }

    public HttpClient Visitor(string address = "203.0.113.7")
    {
        var client = CreateClient(new() { BaseAddress = new("https://localhost"), AllowAutoRedirect = false });
        client.DefaultRequestHeaders.Add("X-Forwarded-For", address);
        return client;
    }

    private sealed class Recorder(ConcurrentQueue<string> log) : ILoggerProvider, ILogger
    {
        public ILogger CreateLogger(string categoryName) => this;

        public IDisposable? BeginScope<TState>(TState state)
            where TState : notnull => null;

        public bool IsEnabled(LogLevel logLevel) => true;

        public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception, Func<TState, Exception?, string> formatter) =>
            log.Enqueue(formatter(state, exception) + exception);

        public void Dispose()
        {
        }
    }
}

/// <summary>A Mac that may publish. It signs as Folium will.</summary>
public sealed class Mac(TimeProvider clock) : IDisposable
{
    private readonly ECDsa key = ECDsa.Create(ECCurve.NamedCurves.nistP256);

    public string PublicKey => Convert.ToBase64String(key.ExportSubjectPublicKeyInfo());

    public string Id => PublisherKeys.Id(key.ExportSubjectPublicKeyInfo());

    public void Dispose() => key.Dispose();

    public byte[] Seal(byte[] entry) => PublisherKeys.Seal(Id, entry, Sign(PublisherKeys.Statement(entry)));

    public async Task<(HttpStatusCode Status, string Text)> Send(HttpClient site, HttpMethod method, string path, byte[]? body = null, long? time = null, byte[]? claimed = null)
    {
        var bodyChecksum = (claimed ?? body) is { } content ? Journal.Checksum(content) : "";
        var seconds = (time ?? clock.GetUtcNow().ToUnixTimeSeconds()).ToString(CultureInfo.InvariantCulture);
        using var request = new HttpRequestMessage(method, path) { Content = body is null ? null : new ByteArrayContent(body) };
        request.Headers.Add("Folium-Key", Id);
        request.Headers.Add("Folium-Body", bodyChecksum);
        request.Headers.Add("Folium-Time", seconds);
        request.Headers.Add("Folium-Signature", System.Buffers.Text.Base64Url.EncodeToString(Sign(PublisherKeys.Request(method.Method, path, bodyChecksum, seconds))));
        using var answer = await site.SendAsync(request, TestContext.Current.CancellationToken);
        return (answer.StatusCode, await answer.Content.ReadAsStringAsync(TestContext.Current.CancellationToken));
    }

    public Task<(HttpStatusCode Status, string Text)> Enter(HttpClient site, Entry entry) =>
        Send(site, HttpMethod.Put, $"/publish/journal/{entry.Number}", Seal(entry.ToText()));

    public Task<(HttpStatusCode Status, string Text)> Upload(HttpClient site, byte[] picture) =>
        Send(site, HttpMethod.Put, "/publish/pictures/" + Journal.Checksum(picture), picture);

    private byte[] Sign(byte[] statement) => key.SignData(statement, HashAlgorithmName.SHA256, DSASignatureFormat.IeeeP1363FixedFieldConcatenation);
}

/// <summary>Files that the site takes for a JPEG of a certain size. They have the parts of one and no real picture.</summary>
public static class Jpeg
{
    public static readonly byte[] Header = [0xFF, 0xE0, 0, 16, .. "JFIF\0"u8, 1, 1, 0, 0, 1, 0, 1, 0, 0];

    public static readonly byte[] Data = [0xFF, 0xDA, 0, 8, 1, 1, 0, 0, 63, 0, 0x11, 0xFF, 0x00, 0x22, 0xFF, 0xD0, 0x33];

    /// <param name="mark">Makes two pictures of one size different.</param>
    public static byte[] Of(int width, int height, byte mark = 0) => [0xFF, 0xD8, .. Header, .. Frame(width, height), .. Data, mark, 0xFF, 0xD9];

    public static byte[] Frame(int width, int height) =>
        [0xFF, 0xC0, 0, 11, 8, (byte)(height >> 8), (byte)height, (byte)(width >> 8), (byte)width, 1, 1, 0x11, 0];

    /// <summary>A part with a number of its own, such as E1 for camera and place.</summary>
    public static byte[] Part(byte number, params byte[] content) => [0xFF, number, (byte)((content.Length + 2) >> 8), (byte)(content.Length + 2), .. content];
}

/// <summary>A site with two albums that a Mac has published through the door, as Folium does it.</summary>
public sealed class Published : IAsyncDisposable
{
    public const string Coast = "coast2222222", Garden = "garden222222";
    public const string One = "one222222222", Two = "two222222222", Gone = "gone22222222", Other = "other2222222";

    public static readonly byte[] SmallB = Jpeg.Of(320, 480, 2), LargeB = Jpeg.Of(1000, 1500, 2);

    public FakeTimeProvider Clock { get; } = new(DateTimeOffset.UtcNow);

    public RecordingShelf Shelf { get; } = new();

    public Mac Mac { get; }

    public Site Site { get; private set; }

    public HttpClient Door { get; private set; }

    public long Next { get; private set; } = 1;

    public Published()
    {
        Mac = new(Clock);
        Site = Start();
        Door = Site.Visitor();
    }

    public async ValueTask DisposeAsync()
    {
        await Site.DisposeAsync();
        Mac.Dispose();
    }

    public Site Start(params (string, string)[] settings) => new(Shelf, Clock, [("Publisher:Keys:0:Key", Mac.PublicKey), .. settings]);

    /// <summary>A new version of the site takes over the store.</summary>
    public async Task Restart(params (string, string)[] settings)
    {
        await Site.DisposeAsync();
        Site = Start(settings);
        Door = Site.Visitor();
    }

    public static Edition Edition(string title, params (string Id, byte[] Small, byte[] Large)[] photos) => new(title, "Two days by the sea.", photos[0].Id,
        [.. photos.Select(p => new Picture(p.Id, GuestPicture.Look(p.Large).Width, GuestPicture.Look(p.Large).Height, Journal.Checksum(p.Small), Journal.Checksum(p.Large)))]);

    public static readonly (string Id, byte[] Small, byte[] Large)[] Photos =
    [
        ("aaaaaaaaaaaa", Jpeg.Of(480, 320, 1), Jpeg.Of(1500, 1000, 1)),
        ("bbbbbbbbbbbb", SmallB, LargeB),
        ("cccccccccccc", Jpeg.Of(480, 320, 3), Jpeg.Of(1500, 1000, 3)),
    ];

    public static readonly (string Id, byte[] Small, byte[] Large) Tulips = ("dddddddddddd", Jpeg.Of(480, 320, 4), Jpeg.Of(1500, 1000, 4));

    public Entry Live(string album, Edition edition) => new(1, Next, album, Entry.Live, edition);

    public Entry Invite(string album, string id, string code) => new(1, Next, album, Entry.Good, Invitation: new(id, Guests.InviteCode.Hash(code)));

    public Entry TakeBack(string album, string id) => new(1, Next, album, Entry.TakenBack, Invitation: new(id));

    public Entry Close(string album) => new(1, Next, album, Entry.Closed);

    public async Task Accept(Entry entry)
    {
        var (status, text) = await Mac.Enter(Door, entry);
        Assert.True(status == HttpStatusCode.Created, text);
        Next++;
    }

    public async Task Upload(params (string Id, byte[] Small, byte[] Large)[] photos)
    {
        foreach (var picture in photos.SelectMany(p => new[] { p.Small, p.Large }))
        {
            Assert.Equal(HttpStatusCode.Created, (await Mac.Upload(Door, picture)).Status);
        }
    }

    /// <summary>The coast has three invitations, one of them taken back. The garden has one.</summary>
    public async Task<Published> WithTwoAlbums()
    {
        await Upload([.. Photos, Tulips]);
        await Accept(Live(Coast, Edition("A secret coast", Photos)));
        await Accept(Invite(Coast, One, "CEDAR-1111-2222-3333"));
        await Accept(Invite(Coast, Two, "CEDAR-4444-5555-6666"));
        await Accept(Invite(Coast, Gone, "CEDAR-7777-8888-9999"));
        await Accept(TakeBack(Coast, Gone));
        await Accept(Live(Garden, Edition("A hidden garden", Tulips)));
        await Accept(Invite(Garden, Other, "MOSS-1111-2222-3333"));
        return this;
    }
}

public static class Visits
{
    private static CancellationToken Token => TestContext.Current.CancellationToken;

    public static Task<HttpResponseMessage> Enter(this HttpClient visitor, string code, string to = "") =>
        visitor.PostAsync("/open", new FormUrlEncodedContent([new("code", code), new("to", to)]), Token);

    public static Task<HttpResponseMessage> See(this HttpClient visitor, string path) => visitor.GetAsync(path, Token);

    public static async Task<HttpStatusCode> Status(this HttpClient visitor, string path)
    {
        using var answer = await visitor.See(path);
        return answer.StatusCode;
    }

    public static async Task<string> Read(this HttpClient visitor, string path)
    {
        using var answer = await visitor.See(path);
        return WebUtility.HtmlDecode(await answer.Content.ReadAsStringAsync(Token));
    }
}
