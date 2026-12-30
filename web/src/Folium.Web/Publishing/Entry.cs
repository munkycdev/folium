using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;

namespace Folium.Web.Publishing;

/// <summary>One approved photo. Its id is random and says nothing about the file it was made from.</summary>
/// <param name="Small">The checksum of the picture for the wall.</param>
/// <param name="Large">The checksum of the picture that fills the screen, which has this width and height.</param>
public sealed record Picture(string Id, int Width, int Height, string Small, string Large);

/// <summary>What guests of an album see: exactly what was approved, in this order.</summary>
public sealed record Edition(string Title, string Introduction, string Cover, IReadOnlyList<Picture> Pictures);

/// <summary>An invitation as the journal names it. When it is taken back, only the id is needed.</summary>
public sealed record Invited(string Id, string? CodeHash = null);

/// <summary>
/// One line of the journal. Form, number, album and kind are the same in every version of Folium, so that a site
/// which doesn't know a kind can still tell which album it is about.
/// </summary>
public sealed partial record Entry(int Form, long Number, string Album, string Kind, Edition? Edition = null, Invited? Invitation = null)
{
    public const string Live = "live", Closed = "closed", Good = "invited", TakenBack = "revoked";

    public const int MostPictures = 1000;

    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web)
    {
        RespectNullableAnnotations = true,
        RespectRequiredConstructorParameters = true,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,

        // A word that this site doesn't know is never passed over: it could be a place, or take something back.
        UnmappedMemberHandling = JsonUnmappedMemberHandling.Disallow,
    };

    private static readonly JsonSerializerOptions Lenient = new(Json) { UnmappedMemberHandling = JsonUnmappedMemberHandling.Skip };

    public static Entry? Parse(byte[] text)
    {
        try
        {
            return JsonSerializer.Deserialize<Entry>(text, Json);
        }
        catch (JsonException)
        {
            return null;
        }
    }

    /// <summary>The outer form alone, for an entry that is newer than this site.</summary>
    public static Entry? ParseOuter(byte[] text)
    {
        try
        {
            return JsonSerializer.Deserialize<Outer>(text, Lenient) is { } outer ? new(outer.Form, outer.Number, outer.Album, outer.Kind) : null;
        }
        catch (JsonException)
        {
            return null;
        }
    }

    public byte[] ToText() => JsonSerializer.SerializeToUtf8Bytes(this, Json);

    /// <summary>What is wrong with the entry by itself. It is asked when an entry comes in, and never when it is read again.</summary>
    public string? Fault() => this switch
    {
        { Form: not 1 } => "this site knows form 1 only",
        _ when !Name().IsMatch(Album) => "the album has no proper id",
        { Kind: Live, Edition: { } edition, Invitation: null } => Fault(edition),
        { Kind: Closed, Edition: null, Invitation: null } => null,
        { Kind: Good, Edition: null, Invitation: { CodeHash: { } hash } invitation } when Name().IsMatch(invitation.Id) && Checksum().IsMatch(hash) => null,
        { Kind: TakenBack, Edition: null, Invitation: { CodeHash: null } invitation } when Name().IsMatch(invitation.Id) => null,
        _ => "this site does not know such an entry",
    };

    private static string? Fault(Edition edition)
    {
        if (string.IsNullOrWhiteSpace(edition.Title) || edition.Title.Length > 200 || edition.Introduction.Length > 4000)
        {
            return "the title or the introduction has no proper length";
        }

        if (edition.Pictures.Count is 0 or > MostPictures)
        {
            return $"an album has 1 to {MostPictures} photos";
        }

        if (edition.Pictures.Any(p => !Name().IsMatch(p.Id) || !Checksum().IsMatch(p.Small) || !Checksum().IsMatch(p.Large))
            || edition.Pictures.DistinctBy(p => p.Id).Count() != edition.Pictures.Count)
        {
            return "a photo has no proper id";
        }

        return edition.Pictures.Any(p => p.Id == edition.Cover) ? null : "the cover is not in the album";
    }

    [GeneratedRegex("^[a-z0-9]{12,40}\\z")]
    private static partial Regex Name();

    [GeneratedRegex("^[0-9a-f]{64}\\z")]
    internal static partial Regex Checksum();

    private sealed record Outer(int Form, long Number, string Album, string Kind);
}
