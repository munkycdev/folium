using System.Net;
using System.Net.Sockets;

namespace Folium.Web.Guests;

/// <summary>Ten wrong codes a minute for each connection. A good code gives its try back, so a family can open an album together.</summary>
public sealed class Tries(TimeProvider clock)
{
    private const int Most = 10;
    private readonly Lock gate = new();
    private readonly Dictionary<string, int> used = [];
    private long minute;

    public bool Take(IPAddress? address)
    {
        lock (gate)
        {
            var now = clock.GetUtcNow().ToUnixTimeSeconds() / 60;
            if (now != minute)
            {
                minute = now;
                used.Clear();
            }

            var connection = Connection(address);
            var before = used.GetValueOrDefault(connection);
            used[connection] = Math.Min(before + 1, Most);
            return before < Most;
        }
    }

    public void GiveBack(IPAddress? address)
    {
        lock (gate)
        {
            var connection = Connection(address);
            if (used.TryGetValue(connection, out var before) && before > 0)
            {
                used[connection] = before - 1;
            }
        }
    }

    /// <summary>One connection has a whole /64 of IPv6, so only that part of the address counts.</summary>
    private static string Connection(IPAddress? address) => address switch
    {
        null => "",
        { IsIPv4MappedToIPv6: true } => address.MapToIPv4().ToString(),
        { AddressFamily: AddressFamily.InterNetworkV6 } => Convert.ToHexString(address.GetAddressBytes().AsSpan(0, 8)),
        _ => address.ToString(),
    };
}
