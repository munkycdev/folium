using Microsoft.AspNetCore.DataProtection;

namespace Folium.Web.Guests;

/// <summary>
/// Which albums a browser may see. Its cookie names the invitations it has used, and each request asks
/// whether they are still good, so taking one back works at once.
/// </summary>
public sealed class GuestSessions(IPublications albums, IDataProtectionProvider protection, TimeProvider clock)
{
    public const string Tries = "tries";
    private const string Cookie = "__Host-folium-guest";
    private const int Most = 20;
    private static readonly TimeSpan Lasts = TimeSpan.FromDays(30);
    private readonly ITimeLimitedDataProtector protector = protection.CreateProtector("guest invitations").ToTimeLimitedDataProtector();

    /// <summary>Opens the album of a code for this browser, or returns null without saying why.</summary>
    public Edition? Enter(HttpContext visit, string code)
    {
        if (albums.WithCodeHash(InviteCode.Hash(code)) is not { } invitation || !IsGood(invitation) || albums.Live(invitation.Album) is not { } edition)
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
        return edition;
    }

    /// <summary>The live edition of an album, if this browser has a good invitation to it.</summary>
    public Edition? Visible(HttpContext visit, string album) =>
        Used(visit).Select(albums.WithId).Any(i => i is not null && i.Album == album && IsGood(i)) ? albums.Live(album) : null;

    private bool IsGood(Invitation invitation) =>
        !invitation.Revoked && (invitation.Expires is not { } end || clock.GetUtcNow() < end);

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
        catch (System.Security.Cryptography.CryptographicException)
        {
            return []; // too old, from before a restart, or made up
        }
    }
}
