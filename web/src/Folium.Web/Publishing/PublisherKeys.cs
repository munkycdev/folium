using System.Buffers.Text;
using System.Globalization;
using System.Security.Cryptography;
using System.Text;

namespace Folium.Web.Publishing;

/// <summary>
/// The Macs that may publish, by the public half of their keys. A key that was replaced has the number of the last
/// entry it could sign, and stays good for reading those.
/// </summary>
public sealed class PublisherKeys
{
    public sealed record Setting(string Key, long? Until = null);

    private const string RequestForm = "folium request 1", EntryForm = "folium-entry-1";
    private static readonly TimeSpan Tolerance = TimeSpan.FromMinutes(2);
    private readonly Dictionary<string, (byte[] Key, long? Until)> keys;

    public PublisherKeys(IEnumerable<Setting> settings) =>
        keys = settings.Where(s => s.Key.Length > 0).Select(s => (Key: Convert.FromBase64String(s.Key), s.Until)).ToDictionary(k => Id(k.Key));

    /// <summary>A key by its name: the beginning of its checksum.</summary>
    public static string Id(byte[] publicKey) => Convert.ToHexStringLower(SHA256.HashData(publicKey))[..16];

    /// <summary>What a request signs. The time is there for reading only, because adding something twice changes nothing.</summary>
    public static byte[] Request(string method, string path, string body, string time) =>
        Encoding.UTF8.GetBytes(string.Join('\n', RequestForm, method, path, body, time));

    /// <summary>What an entry signs: its text, behind words that no request has.</summary>
    public static byte[] Statement(byte[] entry) => [.. Encoding.UTF8.GetBytes(EntryForm + "\n"), .. entry];

    /// <summary>An entry as it lies in the store: its form, the key, the text and the signature.</summary>
    public static byte[] Seal(string key, byte[] entry, byte[] signature) =>
        Encoding.ASCII.GetBytes($"{EntryForm}.{key}.{Base64Url.EncodeToString(entry)}.{Base64Url.EncodeToString(signature)}");

    /// <summary>The text of an entry, if a key that could sign this number has signed it.</summary>
    public byte[]? Unseal(byte[] seal, long number) => Signed(seal) is var (text, until) && !(until < number) ? text : null;

    /// <summary>
    /// The text of an entry from after the last one of a key that was replaced. That Mac can add nothing any more, so somebody
    /// has given a number that is too low, and the entry may have taken something back.
    /// </summary>
    public byte[]? UnsealTooLate(byte[] seal, long number) => Signed(seal) is var (text, until) && until < number ? text : null;

    private (byte[] Text, long? Until)? Signed(byte[] seal)
    {
        var parts = Encoding.ASCII.GetString(seal).Split('.');
        if (parts is not [EntryForm, var id, var text, var signature] || !keys.TryGetValue(id, out var key)
            || Decode(text) is not { } entry || Decode(signature) is not { } signed)
        {
            return null;
        }

        return Verify(key.Key, Statement(entry), signed) ? (entry, key.Until) : null;
    }

    /// <summary>Why a request is refused, or null if it comes from the Mac that may publish now.</summary>
    public string? Refusal(HttpRequest request, DateTimeOffset now)
    {
        string id = request.Headers["Folium-Key"].ToString(), body = request.Headers["Folium-Body"].ToString(), time = request.Headers["Folium-Time"].ToString();
        if (!keys.TryGetValue(id, out var key) || key.Until is not null)
        {
            return "unknown key";
        }

        if (Decode(request.Headers["Folium-Signature"].ToString()) is not { } signature
            || !Verify(key.Key, Request(request.Method, request.Path.Value ?? "", body, time), signature))
        {
            return "wrong signature";
        }

        var reads = HttpMethods.IsGet(request.Method);
        return reads && (!long.TryParse(time, NumberStyles.None, CultureInfo.InvariantCulture, out var seconds) || seconds > DateTimeOffset.MaxValue.ToUnixTimeSeconds()
            || (DateTimeOffset.FromUnixTimeSeconds(seconds) - now).Duration() > Tolerance) ? "wrong time" : null;
    }

    private static bool Verify(byte[] publicKey, byte[] statement, byte[] signature)
    {
        using var key = ECDsa.Create();
        key.ImportSubjectPublicKeyInfo(publicKey, out _);
        return key.VerifyData(statement, signature, HashAlgorithmName.SHA256, DSASignatureFormat.IeeeP1363FixedFieldConcatenation);
    }

    private static byte[]? Decode(string text)
    {
        try
        {
            return Base64Url.DecodeFromChars(text);
        }
        catch (FormatException)
        {
            return null;
        }
    }
}
