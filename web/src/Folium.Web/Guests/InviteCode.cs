using System.Security.Cryptography;
using System.Text;

namespace Folium.Web.Guests;

public static class InviteCode
{
    /// <summary>What is kept of a code. Only its letters and digits count, so spaces, dashes and case don't matter.</summary>
    public static string Hash(string code)
    {
        var plain = string.Concat(code.Where(char.IsLetterOrDigit)).ToUpperInvariant();
        return Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes(plain)));
    }
}
