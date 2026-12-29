using System.Security.Cryptography;
using System.Text;

namespace Folium.Web.Guests;

public static class InviteCode
{
    /// <summary>
    /// What is kept of a code. Only its letters and digits count, so spaces, dashes and case don't matter, and signs that
    /// look alike are the same: O is 0, and I and L are 1. Folium on the Mac does the same, so this may never change.
    /// </summary>
    public static string Hash(string code)
    {
        var plain = string.Concat(code.Where(char.IsAsciiLetterOrDigit).Select(sign => char.ToUpperInvariant(sign) switch
        {
            'O' => '0',
            'I' or 'L' => '1',
            var other => other,
        }));
        return Convert.ToHexStringLower(SHA256.HashData(Encoding.ASCII.GetBytes(plain)));
    }
}
