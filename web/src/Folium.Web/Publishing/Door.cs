namespace Folium.Web.Publishing;

/// <summary>
/// The door for publishing. Each request is signed by the Mac that may publish. The code is public, so a refusal says
/// what is wrong: a code that can't be taken back must never fail in silence.
/// </summary>
public static class Door
{
    private const int MostEntryBytes = 2 << 20;

    public static void MapDoor(this WebApplication app)
    {
        var door = app.MapGroup("/publish").AddEndpointFilter(async (context, next) =>
        {
            var visit = context.HttpContext;
            var services = visit.RequestServices;
            visit.Response.Headers.CacheControl = "no-store";
            return services.GetRequiredService<PublisherKeys>().Refusal(visit.Request, services.GetRequiredService<TimeProvider>().GetUtcNow()) is { } refusal
                ? Refused(StatusCodes.Status401Unauthorized, refusal)
                : await next(context);
        });

        door.MapGet("/journal", async (Journal journal) => Results.Json(new { next = await journal.CatchUp(now: true) }));
        door.MapGet("/journal/{number:long:min(1)}", async (long number, Journal journal) =>
            await journal.Entry(number) is { } entry ? Results.Bytes(entry, "text/plain") : Refused(StatusCodes.Status404NotFound, "there is no such entry"));
        door.MapPut("/journal/{number:long:min(1)}", async (long number, HttpContext visit, Journal journal) =>
        {
            var (seal, fault) = await Body(visit, MostEntryBytes);
            if (seal is null)
            {
                return fault!;
            }

            var outcome = await journal.Add(number, seal);
            return Results.Json(new { refused = outcome.Refused, next = outcome.Next }, statusCode: outcome.Status);
        });

        door.MapGet("/pictures/{checksum}", async (string checksum, Journal journal) =>
            Entry.Checksum().IsMatch(checksum) && await journal.Picture(checksum) is { } picture
                ? Results.Bytes(picture, "image/jpeg")
                : Refused(StatusCodes.Status404NotFound, "there is no such picture"));
        door.MapPut("/pictures/{checksum}", async (string checksum, HttpContext visit, Journal journal) =>
        {
            var (picture, fault) = await Body(visit, GuestPicture.MostBytes);
            if (picture is null)
            {
                return fault!;
            }

            if (Journal.Checksum(picture) != checksum)
            {
                return Refused(StatusCodes.Status400BadRequest, "the picture has another checksum");
            }

            if (GuestPicture.Look(picture).Fault is { } wrong)
            {
                return Refused(StatusCodes.Status400BadRequest, wrong);
            }

            return Results.StatusCode(await journal.AddPicture(checksum, picture) ? StatusCodes.Status201Created : StatusCodes.Status200OK);
        });
    }

    /// <summary>The body of a request, if it is the one that was signed.</summary>
    private static async Task<(byte[]? Body, IResult? Fault)> Body(HttpContext visit, int most)
    {
        if (visit.Features.Get<Microsoft.AspNetCore.Http.Features.IHttpMaxRequestBodySizeFeature>() is { IsReadOnly: false } limit)
        {
            limit.MaxRequestBodySize = most;
        }

        if (visit.Request.ContentLength is not { } length || length > most)
        {
            return (null, Refused(StatusCodes.Status413PayloadTooLarge, "that is too much at once"));
        }

        var body = new byte[length];
        await visit.Request.Body.ReadExactlyAsync(body, visit.RequestAborted);
        return Journal.Checksum(body) == visit.Request.Headers["Folium-Body"].ToString()
            ? (body, null)
            : (null, Refused(StatusCodes.Status400BadRequest, "the content is not what was signed"));
    }

    private static IResult Refused(int status, string why) => Results.Json(new { refused = why }, statusCode: status);
}
