using System.Collections.Concurrent;
using System.Net;
using Folium.Web.Guests;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.AspNetCore.TestHost;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;

namespace Folium.Web.Tests;

/// <summary>Two albums. The first has three invitations: one to use, one to take back and one that ends.</summary>
public sealed class TwoAlbums : IPublications
{
    public static readonly byte[] Bytes = [0xFF, 0xD8, 0xFF, 0xD9];

    public ConcurrentDictionary<string, Edition> Editions { get; } = new()
    {
        ["coast"] = new("coast", "A secret coast", "Two days by the sea.",
            [new("aaaaa", "Waves", 900, 600), new("bbbbb", "Sand", 600, 900), new("ccccc", "Rain", 900, 600)]),
        ["garden"] = new("garden", "A hidden garden", "Spring.", [new("ddddd", "Tulips", 900, 600)]),
    };

    public ConcurrentDictionary<string, Invitation> Invitations { get; } = new(new[]
    {
        new Invitation("one", "coast", InviteCode.Hash("CEDAR-111")),
        new Invitation("two", "coast", InviteCode.Hash("CEDAR-222")),
        new Invitation("late", "coast", InviteCode.Hash("CEDAR-333"), Expires: DateTimeOffset.UtcNow.AddDays(-1)),
        new Invitation("gone", "coast", InviteCode.Hash("CEDAR-444"), Revoked: true),
        new Invitation("other", "garden", InviteCode.Hash("MOSS-555")),
    }.ToDictionary(i => i.Id));

    public Edition? Live(string album) => Editions.GetValueOrDefault(album);

    public Invitation? WithCodeHash(string hash) => Invitations.Values.SingleOrDefault(i => i.CodeHash == hash);

    public Invitation? WithId(string id) => Invitations.GetValueOrDefault(id);

    public Stream? Open(string album, string picture, PictureSize size) => new MemoryStream(Bytes);
}

/// <summary>The real site, in this process. With <paramref name="albums"/> it publishes those instead of the sample.</summary>
public sealed class Site(TwoAlbums? albums = null) : WebApplicationFactory<Program>
{
    public ConcurrentQueue<string> Log { get; } = new();

    protected override void ConfigureWebHost(IWebHostBuilder builder)
    {
        builder.UseEnvironment("Production");
        builder.ConfigureLogging(logging => logging.ClearProviders().SetMinimumLevel(LogLevel.Trace).AddProvider(new Recorder(Log)));
        if (albums is not null)
        {
            builder.ConfigureTestServices(services => services.AddSingleton<IPublications>(albums));
        }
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
