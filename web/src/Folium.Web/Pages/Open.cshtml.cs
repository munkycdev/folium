using Folium.Web.Guests;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.RazorPages;
using Microsoft.AspNetCore.RateLimiting;

namespace Folium.Web.Pages;

// Another site could at most open an album whose code it knows, so the form needs no token against forgery.
// Without one it still works after a restart, and the first page sets no cookie.
[IgnoreAntiforgeryToken]
[EnableRateLimiting(GuestSessions.Tries)]
public sealed class OpenModel(GuestSessions guests) : PageModel
{
    public string? Wrong { get; private set; }

    public IActionResult OnPost([FromForm] string? code)
    {
        if (guests.Enter(HttpContext, code ?? "") is { } edition)
        {
            Response.Headers.Location = "/a/" + edition.Album;
            return StatusCode(StatusCodes.Status303SeeOther);
        }

        Wrong = "That code doesn’t open an album. Check it with the person who invited you.";
        Response.StatusCode = StatusCodes.Status422UnprocessableEntity;
        return Page();
    }
}
