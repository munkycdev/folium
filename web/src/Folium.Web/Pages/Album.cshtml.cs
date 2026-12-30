using Folium.Web.Guests;
using Folium.Web.Publishing;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.RazorPages;

namespace Folium.Web.Pages;

/// <summary>A page of an album. Without a good invitation it asks for a code, and doesn't say whether the album exists.</summary>
public abstract class GuestPage(GuestSessions guests) : PageModel
{
    public Edition Edition { get; private set; } = null!;

    /// <summary>The address of the album. That of a photo is one part longer.</summary>
    public string Address { get; private set; } = "";

    protected bool Opens(string album)
    {
        Address = "/a/" + album;
        return (Edition = guests.Visible(HttpContext, album)!) is not null;
    }

    protected ViewResult AsksForACode() => new() { ViewName = "Closed", StatusCode = StatusCodes.Status403Forbidden };
}

public sealed class AlbumModel(GuestSessions guests) : GuestPage(guests)
{
    public IActionResult OnGet(string album) => Opens(album) ? Page() : AsksForACode();
}
