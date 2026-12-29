using Folium.Web.Guests;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.RazorPages;

namespace Folium.Web.Pages;

/// <summary>The field for a code. <paramref name="To"/> is the link that led here.</summary>
public sealed record CodeForm(string? Wrong = null, string? Typed = null, string? To = null);

// Another site could at most open an album whose code it knows, so the form needs no token against forgery.
// Without one it still works after a restart, and the first page sets no cookie.
[IgnoreAntiforgeryToken]
public sealed class OpenModel(GuestSessions guests, Tries tries) : PageModel
{
    public CodeForm Form { get; private set; } = new();

    public IActionResult OnPost([FromForm] string? code, [FromForm] string? to)
    {
        var address = HttpContext.Connection.RemoteIpAddress;
        if (!tries.Take(address))
        {
            return StatusCode(StatusCodes.Status429TooManyRequests);
        }

        if (guests.Enter(HttpContext, code ?? "") is { } edition)
        {
            tries.GiveBack(address);
            var album = "/a/" + edition.Album;
            Response.Headers.Location = edition.Pictures.Select(p => album + "/" + p.Id).FirstOrDefault(p => p == to) ?? album;
            return StatusCode(StatusCodes.Status303SeeOther);
        }

        Form = new("That code doesn’t open an album. Check it with the person who invited you.", code, to);
        Response.StatusCode = StatusCodes.Status422UnprocessableEntity;
        return Page();
    }
}
