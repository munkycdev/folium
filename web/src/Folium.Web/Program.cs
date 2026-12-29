using System.Threading.RateLimiting;
using Folium.Web.Guests;
using Microsoft.AspNetCore.DataProtection;
using Microsoft.AspNetCore.HttpOverrides;

var builder = WebApplication.CreateBuilder(args);
builder.WebHost.ConfigureKestrel(kestrel =>
{
    kestrel.AddServerHeader = false;
    kestrel.Limits.MaxRequestBodySize = 16 * 1024; // guests send a code and nothing else
});

var services = builder.Services;
services.AddControllersWithViews();
services.AddRazorPages();
services.AddSingleton(TimeProvider.System);
services.AddSingleton<IPublications, SampleAlbum>();
services.AddSingleton<GuestSessions>();

// Sessions end when the site restarts, because their key is kept nowhere. Guests type their code again.
// Real albums need a key ring in storage first (ADR 029).
services.AddDataProtection().UseEphemeralDataProtectionProvider();

// The site only answers behind the ingress of Container Apps, which adds the visitor's address at the end.
services.Configure<ForwardedHeadersOptions>(options =>
{
    options.ForwardedHeaders = ForwardedHeaders.XForwardedFor | ForwardedHeaders.XForwardedProto;
    options.ForwardLimit = 1;
    options.KnownIPNetworks.Clear();
    options.KnownProxies.Clear();
});

services.AddRateLimiter(limits =>
{
    limits.RejectionStatusCode = StatusCodes.Status429TooManyRequests;
    limits.AddPolicy(GuestSessions.Tries, visit => RateLimitPartition.GetFixedWindowLimiter(
        HttpMethods.IsPost(visit.Request.Method) ? visit.Connection.RemoteIpAddress?.ToString() ?? "" : null,
        address => address is null
            ? new() { PermitLimit = int.MaxValue, Window = TimeSpan.FromMinutes(1) }
            : new() { PermitLimit = 10, Window = TimeSpan.FromMinutes(1) }));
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
    if (visit.Request.Path.StartsWithSegments("/a") || visit.Request.Path.StartsWithSegments("/open"))
    {
        headers.CacheControl = "no-store";
        headers["X-Robots-Tag"] = "noindex, nofollow, noimageindex";
    }

    return next(visit);
});
app.UseStatusCodePagesWithReExecute("/status/{0}");
app.UseRouting();
app.UseRateLimiter();

app.MapGet("/health", () => "ok");
app.MapGet("/a/{album}/{picture}/{size}.jpg", (string album, string picture, string size, HttpContext visit, GuestSessions guests, IPublications albums) =>
{
    PictureSize? wanted = size switch { "small" => PictureSize.Small, "large" => PictureSize.Large, _ => null };
    return wanted is { } known
        && guests.Visible(visit, album)?.Pictures.Any(p => p.Id == picture) == true
        && albums.Open(album, picture, known) is { } bytes
            ? Results.Stream(bytes, "image/jpeg")
            : Results.NotFound();
});
app.MapStaticAssets();
app.MapRazorPages().WithStaticAssets();
app.Run();

public partial class Program;
