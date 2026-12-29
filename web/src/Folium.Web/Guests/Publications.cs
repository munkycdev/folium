namespace Folium.Web.Guests;

/// <summary>One approved picture. Its id says nothing about the file it was made from.</summary>
public sealed record Picture(string Id, string Description, int Width, int Height);

/// <summary>What guests of an album see: exactly what was approved, in this order.</summary>
public sealed record Edition(string Album, string Title, string Introduction, IReadOnlyList<Picture> Pictures);

/// <summary>Opens one album for everybody who has its code. The code itself is not kept.</summary>
public sealed record Invitation(string Id, string Album, string CodeHash, DateTimeOffset? Expires = null, bool Revoked = false);

public enum PictureSize
{
    Small,
    Large,
}

/// <summary>
/// The published albums. It only reads: guests can change nothing, and taking an album or an invitation
/// back changes who sees it, never what is stored.
/// </summary>
public interface IPublications
{
    Edition? Live(string album);

    Invitation? WithCodeHash(string hash);

    Invitation? WithId(string id);

    Stream? Open(string album, string picture, PictureSize size);
}
