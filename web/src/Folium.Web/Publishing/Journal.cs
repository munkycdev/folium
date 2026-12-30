using System.Collections.Immutable;
using System.Globalization;
using System.Security.Cryptography;

namespace Folium.Web.Publishing;

/// <summary>Opens one album for everybody who has its code. The code itself is not kept.</summary>
public sealed record Invitation(string Id, string Album, bool Revoked);

/// <summary>What became of an entry. <paramref name="Next"/> is the number that the journal takes next.</summary>
public sealed record Outcome(int Status, string? Refused, long Next);

/// <summary>
/// What counts now, read from the journal in the store. The journal only grows, and each entry is signed by the Mac
/// that published it (ADR 030). What is known here is never older than five seconds when a guest asks.
/// </summary>
public sealed partial class Journal(IShelf shelf, PublisherKeys keys, TimeProvider clock, ILogger<Journal> log) : IDisposable
{
    public const int LongestSmall = 1024, LongestLarge = 2048;

    private static readonly TimeSpan Fresh = TimeSpan.FromSeconds(5), Pause = TimeSpan.FromSeconds(2);
    private readonly SemaphoreSlim gate = new(1, 1);
    private volatile State state = State.Nothing;
    private long? looked, failed;

    public void Dispose() => gate.Dispose();

    public Edition? Live(string album) => state.Albums.GetValueOrDefault(album) is { Shut: false } known ? known.Live : null;

    public Invitation? WithCodeHash(string hash) => state.Codes.GetValueOrDefault(hash) is { } id ? WithId(id) : null;

    public Invitation? WithId(string id) => state.Invitations.GetValueOrDefault(id);

    public Task<byte[]?> Picture(string checksum) => shelf.Read(PictureName(checksum));

    public Task<Stream?> Open(string checksum) => shelf.Open(PictureName(checksum));

    public Task<byte[]?> Entry(long number) => shelf.Read(EntryName(number));

    /// <summary>Reads what was added since the last look, unless that was a moment ago. It fails if the store doesn't answer.</summary>
    /// <param name="now">For the Mac: looks in any case.</param>
    /// <param name="leaves">A guest who goes away stops waiting.</param>
    public async Task<long> CatchUp(bool now = false, CancellationToken leaves = default)
    {
        if (now || IsStale())
        {
            var asked = clock.GetTimestamp();
            await gate.WaitAsync(leaves);
            try
            {
                // A look that began while this one waited is as good as its own, however long it took.
                if (!(looked > asked) && (now || IsStale()))
                {
                    // Everybody who waited for a look that failed shares its result, instead of trying one after the other.
                    if (!now && failed is { } then && clock.GetElapsedTime(then) < Pause)
                    {
                        throw new IOException("The store did not answer a moment ago.");
                    }

                    try
                    {
                        await ReadOn();
                        failed = null;
                    }
                    catch
                    {
                        failed = clock.GetTimestamp();
                        throw;
                    }
                }
            }
            finally
            {
                gate.Release();
            }
        }

        return state.Last + 1;
    }

    /// <summary>Adds an entry if everything it names is there. The same entry again changes nothing.</summary>
    public async Task<Outcome> Add(long number, byte[] seal)
    {
        var next = await CatchUp(now: true);
        if (number < next)
        {
            return await Taken(number, seal);
        }

        if (number > next)
        {
            return new(StatusCodes.Status409Conflict, "that number is not next", next);
        }

        if (keys.Unseal(seal, number) is not { } text)
        {
            return new(StatusCodes.Status400BadRequest, "wrong signature on the entry", next);
        }

        if (await Fault(number, Publishing.Entry.Parse(text)) is { } fault)
        {
            return new(StatusCodes.Status400BadRequest, fault, next);
        }

        if (!await shelf.Add(EntryName(number), seal))
        {
            await CatchUp(now: true);
            return await Taken(number, seal);
        }

        await CatchUp(now: true);
        return new(StatusCodes.Status201Created, null, state.Last + 1);
    }

    /// <summary>Stores a picture under its checksum. True if it is new.</summary>
    public async Task<bool> AddPicture(string checksum, byte[] picture)
    {
        if (await shelf.Add(PictureName(checksum), picture))
        {
            return true;
        }

        if (await shelf.Read(PictureName(checksum)) is not { } stored || Checksum(stored) != checksum)
        {
            throw new InvalidDataException($"The store holds something else as picture {checksum}.");
        }

        return false;
    }

    public static string Checksum(byte[] bytes) => Convert.ToHexStringLower(SHA256.HashData(bytes));

    private static string PictureName(string checksum) => $"pictures/{checksum}.jpg";

    private static string EntryName(long number) => "journal/" + number.ToString("D8", CultureInfo.InvariantCulture);

    private bool IsStale() => looked is not { } then || clock.GetElapsedTime(then) > Fresh;

    private async Task<Outcome> Taken(long number, byte[] seal)
    {
        var same = await shelf.Read(EntryName(number)) is { } stored && keys.Unseal(stored, number) is { } known
            && keys.Unseal(seal, number) is { } text && known.AsSpan().SequenceEqual(text);
        return same ? new(StatusCodes.Status200OK, null, state.Last + 1) : new(StatusCodes.Status409Conflict, "that number is taken", state.Last + 1);
    }

    private async Task ReadOn()
    {
        var began = clock.GetTimestamp(); // before the look, so that nothing counts as fresher than it is
        while (await shelf.Read(EntryName(state.Last + 1)) is { } seal)
        {
            state = After(state.Last + 1, seal);
        }

        looked = began;
    }

    private State After(long number, byte[] seal)
    {
        if (keys.UnsealTooLate(seal, number) is { } late && Publishing.Entry.ParseOuter(late) is { } its)
        {
            LogTooLate(log, number);
            return state.Shut(its.Album) with { Last = number };
        }

        // An entry can't be taken away again. One that can't be read uses up its number and must not stop the ones behind it.
        if (keys.Unseal(seal, number) is not { } text || Publishing.Entry.ParseOuter(text) is not { } outer || outer.Number != number)
        {
            LogUnreadable(log, number);
            return state with { Last = number };
        }

        // A kind that a newer version has written could take something back, so its album stays shut.
        if (outer.Form != 1 || Publishing.Entry.Parse(text) is not { } entry || state.With(entry) is not { } next)
        {
            LogUnknown(log, number);
            return state.Shut(outer.Album) with { Last = number };
        }

        return next with { Last = number };
    }

    private async Task<string?> Fault(long number, Entry? entry)
    {
        if (entry is null)
        {
            return "this site does not know such an entry";
        }

        if (entry.Fault() is { } fault)
        {
            return fault;
        }

        if (entry.Number != number)
        {
            return "the entry was signed for another number";
        }

        return entry switch
        {
            { Edition: { } edition } => await Fault(edition),
            { Kind: Publishing.Entry.TakenBack, Invitation: { } invitation } =>
                WithId(invitation.Id)?.Album == entry.Album ? null : "that album has no such invitation",
            // An album that is shut because of an unknown kind has to stay closed when a newer site knows it.
            { Kind: Publishing.Entry.Closed } when state.Albums.GetValueOrDefault(entry.Album) is { Shut: true } => null,
            _ when Live(entry.Album) is null => "that album is not live",
            { Invitation: { } invitation } when WithId(invitation.Id) is not null || state.Codes.ContainsKey(invitation.CodeHash!) =>
                "that invitation or its code was used before",
            _ => null,
        };
    }

    private async Task<string?> Fault(Edition edition)
    {
        foreach (var photo in edition.Pictures)
        {
            foreach (var (checksum, longest) in new[] { (photo.Small, LongestSmall), (photo.Large, LongestLarge) })
            {
                if (await Picture(checksum) is not { } bytes || Checksum(bytes) != checksum)
                {
                    return $"picture {checksum} is not there";
                }

                var (width, height, fault) = GuestPicture.Look(bytes);
                if (fault is not null || Math.Max(width, height) > longest)
                {
                    return $"picture {checksum} is not one for guests: {fault ?? "it is too large"}";
                }

                // One pixel of the shorter side can be lost when the picture is made smaller.
                if (longest == LongestSmall && Math.Abs(((long)width * photo.Height) - ((long)height * photo.Width)) > Math.Max(photo.Width, photo.Height))
                {
                    return $"picture {checksum} has another shape than the photo it stands for";
                }

                if (longest == LongestLarge && (width, height) != (photo.Width, photo.Height))
                {
                    return $"picture {checksum} has another size than the album says";
                }
            }
        }

        return null;
    }

    [LoggerMessage(LogLevel.Error, "Entry {Number} of the journal can't be read. It has no effect.")]
    private static partial void LogUnreadable(ILogger log, long number);

    [LoggerMessage(LogLevel.Error, "Entry {Number} of the journal is from a Mac that was replaced before it. Its album stays shut. Is the number for Until too low?")]
    private static partial void LogTooLate(ILogger log, long number);

    [LoggerMessage(LogLevel.Error, "Entry {Number} of the journal is newer than this site. Its album stays shut.")]
    private static partial void LogUnknown(ILogger log, long number);

    private sealed record Album(Edition? Live, bool Shut);

    private sealed record State(long Last, ImmutableDictionary<string, Album> Albums, ImmutableDictionary<string, Invitation> Invitations,
        ImmutableDictionary<string, string> Codes)
    {
        public static readonly State Nothing = new(0, ImmutableDictionary<string, Album>.Empty, ImmutableDictionary<string, Invitation>.Empty,
            ImmutableDictionary<string, string>.Empty);

        public State Shut(string album) => this with { Albums = Albums.SetItem(album, new(null, Shut: true)) };

        /// <summary>What counts after an entry, or null if this version doesn't know its kind.</summary>
        public State? With(Entry entry)
        {
            var before = Albums.GetValueOrDefault(entry.Album) ?? new(null, false);
            return entry switch
            {
                { Kind: Publishing.Entry.Live, Edition: { } edition } => this with { Albums = Albums.SetItem(entry.Album, before with { Live = edition }) },

                // Its invitations end with it, so a code that got around opens nothing if the album is shared again.
                { Kind: Publishing.Entry.Closed } => this with
                {
                    Albums = Albums.SetItem(entry.Album, before with { Live = null }),
                    Invitations = Invitations.SetItems(Invitations.Where(i => i.Value.Album == entry.Album)
                        .Select(i => KeyValuePair.Create(i.Key, i.Value with { Revoked = true }))),
                },

                // Taken back is final: an id that was used never becomes good again.
                { Kind: Publishing.Entry.Good, Invitation: { CodeHash: { } hash } invitation } =>
                    Invitations.ContainsKey(invitation.Id) || Codes.ContainsKey(hash) ? this : this with
                    {
                        Invitations = Invitations.Add(invitation.Id, new(invitation.Id, entry.Album, Revoked: false)),
                        Codes = Codes.Add(hash, invitation.Id),
                    },
                { Kind: Publishing.Entry.TakenBack, Invitation: { } invitation } => this with
                {
                    Invitations = Invitations.SetItem(invitation.Id, new(invitation.Id, entry.Album, Revoked: true)),
                },
                _ => null,
            };
        }
    }
}
