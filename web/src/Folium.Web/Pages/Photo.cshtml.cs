using Folium.Web.Guests;
using Folium.Web.Publishing;
using Microsoft.AspNetCore.Mvc;

namespace Folium.Web.Pages;

public sealed class PhotoModel(GuestSessions guests) : GuestPage(guests)
{
    public int Place { get; private set; }

    public Picture Picture => Edition.Pictures[Place];

    public Picture? Before => Edition.Pictures.ElementAtOrDefault(Place - 1);

    public Picture? After => Edition.Pictures.ElementAtOrDefault(Place + 1);

    public IActionResult OnGet(string album, string picture)
    {
        if (!Opens(album))
        {
            return AsksForACode();
        }

        Place = Edition.Pictures.ToList().FindIndex(p => p.Id == picture);
        return Place < 0 ? NotFound() : Page();
    }
}
