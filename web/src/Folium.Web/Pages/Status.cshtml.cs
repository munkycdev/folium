using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.RazorPages;

namespace Folium.Web.Pages;

// The number comes from the address only: the form with an invite code has a field of the same name.
[IgnoreAntiforgeryToken]
public sealed class StatusModel : PageModel
{
    public string Title { get; private set; } = "";

    public string Text { get; private set; } = "";

    public void OnGet([FromRoute] int code) => Say(code);

    public void OnPost([FromRoute] int code) => Say(code);

    private void Say(int code)
    {
        (Title, Text) = code switch
        {
            StatusCodes.Status404NotFound => ("That page isn’t here", "The address may be mistyped, or the album may have changed."),
            StatusCodes.Status429TooManyRequests => ("Too many tries", "Wait a minute, then enter the code again."),
            StatusCodes.Status503ServiceUnavailable => ("Albums can’t be opened right now", "Try again in a few minutes."),
            _ => ("That didn’t work", "Go back and try again."),
        };
        Response.StatusCode = code is >= 400 and < 600 ? code : StatusCodes.Status404NotFound;
    }
}
