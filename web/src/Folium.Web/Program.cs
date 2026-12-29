using Azure.Identity;
using Azure.Storage.Blobs;
using Folium.Web.Guests;
using Folium.Web.Publishing;
using Microsoft.AspNetCore.DataProtection;
using Microsoft.AspNetCore.DataProtection.KeyManagement;
using Microsoft.AspNetCore.HttpOverrides;
using Microsoft.Extensions.Options;

var builder = WebApplication.CreateBuilder(args);
builder.WebHost.ConfigureKestrel(kestrel =>
{
    kestrel.AddServerHeader = false;
    kestrel.Limits.MaxRequestBodySize = 16 * 1024; // guests send a code and nothing else. The door for publishing raises it for the Mac
});

// Azure is given up as quickly here as in the store itself, because guests wait for both.
var identity = new ManagedIdentityCredentialOptions(ManagedIdentityId.SystemAssigned)
{
    Retry = { MaxRetries = 1, Delay = TimeSpan.FromMilliseconds(300), NetworkTimeout = TimeSpan.FromSeconds(5) },
};

var services = builder.Services;
services.AddRazorPages();
services.AddSingleton(TimeProvider.System);
services.AddSingleton<IShelf>(host => host.GetRequiredService<IConfiguration>() switch
{
    var settings when settings["Store:Container"] is { Length: > 0 } container => new BlobShelf(new(new Uri(container), new ManagedIdentityCredential(identity), BlobShelf.Options())),
    var settings when settings["Store:Folder"] is { Length: > 0 } folder => new FolderShelf(folder),
    _ => new NoShelf(),
});
services.AddSingleton(host => new PublisherKeys(host.GetRequiredService<IShelf>() is NoShelf
    ? [] : host.GetRequiredService<IConfiguration>().GetSection("Publisher:Keys").Get<PublisherKeys.Setting[]>() ?? []));
services.AddSingleton<Journal>();
services.AddSingleton<GuestSessions>();
services.AddSingleton<Tries>();
services.AddDataProtection().SetApplicationName("folium.munkyc.dev");
services.AddSingleton<IConfigureOptions<KeyManagementOptions>>(host => new ConfigureOptions<KeyManagementOptions>(options =>
{
    if (host.GetRequiredService<IShelf>() is var shelf and not NoShelf)
    {
        options.XmlRepository = new KeyShelf(shelf);
    }
}));

// The site only answers behind the ingress of Container Apps, which adds the visitor's address at the end.
services.Configure<ForwardedHeadersOptions>(options =>
{
    options.ForwardedHeaders = ForwardedHeaders.XForwardedFor | ForwardedHeaders.XForwardedProto;
    options.ForwardLimit = 1;
    options.KnownIPNetworks.Clear();
    options.KnownProxies.Clear();
});

var app = builder.Build();
app.UseForwardedHeaders();
app.Use((visit, next) =>
{
    var headers = visit.Response.Headers;
    headers.ContentSecurityPolicy = "default-src 'none'; img-src 'self'; style-src 'self'; script-src 'self'; font-src 'self'; "
        + "form-action 'self'; base-uri 'none'; frame-ancestors 'none'";
    headers.XContentTypeOptions = "nosniff";
    headers["Referrer-Policy"] = "same-origin";
    return next(visit);
});
app.UseStatusCodePagesWithReExecute("/status/{0}");
app.UseWhen(visit => visit.Request.Path.StartsWithSegments("/a") || visit.Request.Path.StartsWithSegments("/open"), guests => guests.Use(async (visit, next) =>
{
    visit.Response.Headers.CacheControl = "no-store";
    visit.Response.Headers["X-Robots-Tag"] = "noindex, nofollow, noimageindex";
    try
    {
        await visit.RequestServices.GetRequiredService<Journal>().CatchUp(leaves: visit.RequestAborted);
    }
    catch (Exception fault) when (!visit.RequestAborted.IsCancellationRequested)
    {
        // Without the journal nobody knows what was taken back, so nothing is shown from memory.
        Log.StoreSilent(app.Logger, fault);
        visit.Response.StatusCode = StatusCodes.Status503ServiceUnavailable;
        return;
    }

    await next(visit);
}));
app.UseRouting();

app.MapGet("/health", () => "ok");
app.MapGet("/a/{album}/{picture}/{size}.jpg", async (string album, string picture, string size, HttpContext visit, GuestSessions guests, Journal journal) =>
{
    var photo = guests.Visible(visit, album)?.Pictures.FirstOrDefault(p => p.Id == picture);
    var checksum = size switch { "small" => photo?.Small, "large" => photo?.Large, _ => null };
    return checksum is not null && await journal.Open(checksum) is { } content ? Results.Stream(content, "image/jpeg") : Results.NotFound();
});
app.MapDoor();
app.MapStaticAssets();
app.MapRazorPages().WithStaticAssets();

// The whole journal is read before the first visitor comes. If the store is silent, the first page works all the same:
// a start that waits longer than this would be given up by the host.
try
{
    await app.Services.GetRequiredService<Journal>().CatchUp().WaitAsync(TimeSpan.FromSeconds(20));
}
catch (Exception fault)
{
    Log.StoreSilent(app.Logger, fault);
}

app.Run();

public partial class Program;

internal static partial class Log
{
    [LoggerMessage(LogLevel.Error, "The store does not answer.")]
    public static partial void StoreSilent(ILogger log, Exception fault);
}
