using System.Buffers.Binary;

namespace Folium.Web.Publishing;

/// <summary>
/// A JPEG that holds a picture and nothing else. Camera, time, place, comments, colour profiles, smaller pictures and
/// anything behind the end are faults, so that a mistake on the Mac can't publish what nobody approved.
/// </summary>
public static class GuestPicture
{
    public const int MostBytes = 8 << 20;

    private static readonly byte[] PlainHeader = [(byte)'J', (byte)'F', (byte)'I', (byte)'F', 0];

    /// <summary>The size of the picture, or what is wrong with the file.</summary>
    public static (int Width, int Height, string? Fault) Look(ReadOnlySpan<byte> file)
    {
        if (file is not [0xFF, 0xD8, ..])
        {
            return Bad("this is no JPEG");
        }

        int width = 0, height = 0, at = 2;
        var scans = 0;
        while (at + 2 <= file.Length)
        {
            if (file[at] != 0xFF)
            {
                return Bad("there is something between the parts of the file");
            }

            var part = file[at + 1];
            at += 2;
            if (part == 0xD9)
            {
                return at != file.Length ? Bad("there is something behind the end of the picture")
                    : scans == 0 || width == 0 || height == 0 ? Bad("there is no picture in the file")
                    : (width, height, null);
            }

            if (at + 2 > file.Length || BinaryPrimitives.ReadUInt16BigEndian(file[at..]) is var length && (length < 2 || at + length > file.Length))
            {
                break;
            }

            var content = file.Slice(at + 2, length - 2);
            at += length;
            switch (part)
            {
                case 0xDB when AreColourTables(content):
                case 0xC4 when AreCodeTables(content):
                case 0xDD when content.Length == 2: // the distance of restarts
                    break;
                case 0xE0 when content.Length == 14 && content.StartsWith(PlainHeader) && content[12] == 0 && content[13] == 0:
                    break;
                case 0xC0 or 0xC1 or 0xC2 when content.Length >= 6 && content.Length == 6 + (3 * content[5]) && width == 0:
                    height = BinaryPrimitives.ReadUInt16BigEndian(content[1..]);
                    width = BinaryPrimitives.ReadUInt16BigEndian(content[3..]);
                    break;
                case 0xDA when width > 0 && content.Length > 0 && content.Length == 4 + (2 * content[0]):
                    scans++;
                    at = EndOfScan(file, at);
                    break;
                default:
                    return Bad($"the file has a part that a guest picture must not have ({part:X2})");
            }
        }

        return Bad("the file breaks off");
    }

    /// <summary>Whole tables of 64 numbers, of one byte or two each, and nothing behind them.</summary>
    private static bool AreColourTables(ReadOnlySpan<byte> content)
    {
        while (content.Length > 0)
        {
            var length = 1 + (content[0] < 16 ? 64 : 128);
            if (content.Length < length)
            {
                return false;
            }

            content = content[length..];
        }

        return true;
    }

    /// <summary>Whole tables: 16 counts and as many values as they say, and nothing behind them.</summary>
    private static bool AreCodeTables(ReadOnlySpan<byte> content)
    {
        while (content.Length > 0)
        {
            if (content.Length < 17)
            {
                return false;
            }

            var length = 17;
            foreach (var count in content[1..17])
            {
                length += count;
            }

            if (content.Length < length)
            {
                return false;
            }

            content = content[length..];
        }

        return true;
    }

    /// <summary>Picture data ends at the next mark that is neither a stuffed byte nor a restart.</summary>
    private static int EndOfScan(ReadOnlySpan<byte> file, int at)
    {
        while (at + 1 < file.Length && !(file[at] == 0xFF && file[at + 1] is not (0x00 or (>= 0xD0 and <= 0xD7))))
        {
            at++;
        }

        return at;
    }

    private static (int Width, int Height, string? Fault) Bad(string fault) => (0, 0, fault);
}
