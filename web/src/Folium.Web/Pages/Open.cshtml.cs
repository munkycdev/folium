using Folium.Web.Guests;
using Folium.Web.Publishing;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.RazorPages;

namespace Folium.Web.Pages;

/// <summary>The field for a code. <paramref name="To"/> is the link that led here.</summary>
public sealed record CodeForm(string? Wrong = null, string? Typed = null, string? To = null);

// Another site could at most open an album whose code it knows, so the form needs no token against forgery,
// and the page sets no cookie before a code is right.
[IgnoreAntiforgeryToken]
public sealed class OpenModel(GuestSessions guests, Tries tries, Journal journal) : PageModel
{
    public CodeForm Form { get; private set; } = new();

    public IActionResult OnPost([FromForm] string? code, [FromForm] string? to)
    {
        var address = HttpContext.Connection.RemoteIpAddress;
        if (!tries.Take(address))
        {
            return StatusCode(StatusCodes.Status429TooManyRequests);
        }

        // Somebody may have pasted the whole link.
        if (guests.Enter(HttpContext, code?[(code.LastIndexOf('#') + 1)..] ?? "") is { } id)
        {
            tries.GiveBack(address);
            var album = "/a/" + id;
            Response.Headers.Location = journal.Live(id)?.Pictures.Select(p => album + "/" + p.Id).FirstOrDefault(p => p == to) ?? album;
            return StatusCode(StatusCodes.Status303SeeOther);
        }

        Form = new("That code doesn’t open an album. Check it with the person who invited you.", code, to);
        Response.StatusCode = StatusCodes.Status422UnprocessableEntity;
        return Page();
    }
}
