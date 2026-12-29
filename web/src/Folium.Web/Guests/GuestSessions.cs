using System.Security.Cryptography;
using Folium.Web.Publishing;
using Microsoft.AspNetCore.DataProtection;

namespace Folium.Web.Guests;

/// <summary>
/// Which albums a browser may see. Its cookie names the invitations it has used, and each request asks
/// whether they are still good, so taking one back works at once.
/// </summary>
public sealed class GuestSessions(Journal journal, IDataProtectionProvider protection, IConfiguration settings)
{
    private const string Cookie = "__Host-folium-guest";
    private const int Most = 20;
    private static readonly TimeSpan Lasts = TimeSpan.FromDays(30);
    private readonly ITimeLimitedDataProtector protector = protection.CreateProtector("guest invitations").ToTimeLimitedDataProtector();

    /// <summary>Shuts every guest out without Folium, for a Mac that is lost: setup.ps1 -CloseGuests.</summary>
    private readonly bool closed = settings.GetValue<bool>("Guests:Closed");

    /// <summary>Opens the album of a code for this browser and returns its id, or null without saying why.</summary>
    public string? Enter(HttpContext visit, string code)
    {
        if (journal.WithCodeHash(InviteCode.Hash(code)) is not { } invitation || !IsGood(invitation) || journal.Live(invitation.Album) is null)
        {
            return null;
        }

        var used = Used(visit).Where(id => id != invitation.Id).Append(invitation.Id).TakeLast(Most);
        visit.Response.Cookies.Append(Cookie, protector.Protect(string.Join(' ', used), Lasts), new()
        {
            Secure = true,
            HttpOnly = true,
            SameSite = SameSiteMode.Lax,
            Path = "/",
            MaxAge = Lasts,
        });
        return invitation.Album;
    }

    /// <summary>The live edition of an album, if this browser has a good invitation to it.</summary>
    public Edition? Visible(HttpContext visit, string album) =>
        Used(visit).Select(journal.WithId).Any(i => i is not null && i.Album == album && IsGood(i)) ? journal.Live(album) : null;

    private bool IsGood(Invitation invitation) => !closed && !invitation.Revoked;

    private string[] Used(HttpContext visit)
    {
        if (visit.Request.Cookies[Cookie] is not { Length: > 0 } cookie)
        {
            return [];
        }

        try
        {
            return protector.Unprotect(cookie).Split(' ', StringSplitOptions.RemoveEmptyEntries);
        }
        catch (CryptographicException)
        {
            return []; // too old, or made up
        }
    }
}
