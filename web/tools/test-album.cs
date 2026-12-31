// Publishes a small album under a key of its own, so that every new version of the site can be asked for a real one.
//   dotnet run web/tools/test-album.cs key FOLDER             makes a key and says its public half, for `setup.ps1 -Publisher`
//   dotnet run web/tools/test-album.cs publish FOLDER SITE    publishes NAME.small.jpg and NAME.large.jpg of the folder
// The folder must be outside of the repository. Afterwards `probe` in it has what probe.sh needs: the address of a photo, a
// code that opens the album, and one that was taken back. The last line says which number the journal has reached.
#:project ../src/Folium.Web
#:property PublishAot=false

using System.Buffers.Text;
using System.Globalization;
using System.Security.Cryptography;
using System.Text.Json;
using Folium.Web.Guests;
using Folium.Web.Publishing;

const string Title = "Olympic, from the coast to the mountains";
const string Words = "A test album of Folium. The photos are from the National Park Service and in the public domain.";

if (args is not (["key", _] or ["publish", _, _]))
{
    Console.Error.WriteLine("Say `key FOLDER` or `publish FOLDER SITE`.");
    return 2;
}

var folder = Path.GetFullPath(args[1]);
var secret = Path.Combine(folder, "key.pem");
if (args[0] == "key")
{
    using var made = ECDsa.Create(ECCurve.NamedCurves.nistP256);
    var only = new FileStreamOptions { Mode = FileMode.CreateNew, Access = FileAccess.Write };
    if (!OperatingSystem.IsWindows())
    {
        only.UnixCreateMode = UnixFileMode.UserRead | UnixFileMode.UserWrite;
    }

    await using (var file = new StreamWriter(secret, only))
    {
        await file.WriteAsync(made.ExportPkcs8PrivateKeyPem());
    }

    Console.WriteLine(Convert.ToBase64String(made.ExportSubjectPublicKeyInfo()));
    return 0;
}

using var key = ECDsa.Create();
key.ImportFromPem(await File.ReadAllTextAsync(secret));
var id = PublisherKeys.Id(key.ExportSubjectPublicKeyInfo());
using var site = new HttpClient { BaseAddress = new(args[2]) };

var next = Next(await Send(HttpMethod.Get, "/publish/journal"));
var pictures = new List<Picture>();
foreach (var large in Directory.GetFiles(folder, "*.large.jpg").Order(StringComparer.Ordinal))
{
    byte[] big = await File.ReadAllBytesAsync(large), little = await File.ReadAllBytesAsync(large.Replace(".large.jpg", ".small.jpg", StringComparison.Ordinal));
    var (width, height, fault) = GuestPicture.Look(big);
    if ((fault ?? GuestPicture.Look(little).Fault) is { } why)
    {
        throw new InvalidOperationException($"{large}: {why}");
    }

    foreach (var picture in new[] { little, big })
    {
        await Send(HttpMethod.Put, "/publish/pictures/" + Journal.Checksum(picture), picture);
    }

    pictures.Add(new(Name(), width, height, Journal.Checksum(little), Journal.Checksum(big)));
}

string album = Name(), good = Name(), gone = Name(), opens = Code(), opened = Code();
await Say(Entry.Live, new Edition(Title, Words, pictures[0].Id, pictures));
await Say(Entry.Good, invitation: new(good, InviteCode.Hash(opens)));
await Say(Entry.Good, invitation: new(gone, InviteCode.Hash(opened)));
await Say(Entry.TakenBack, invitation: new(gone));
await File.WriteAllTextAsync(Path.Combine(folder, "probe"), $"{album}/{pictures[0].Id} {opens} {opened}\n");
Console.WriteLine($"{pictures.Count} photos are live. The last entry has number {next - 1}.");
return 0;

async Task Say(string kind, Edition? edition = null, Invited? invitation = null)
{
    var entry = new Entry(1, next, album, kind, edition, invitation).ToText();
    next = Next(await Send(HttpMethod.Put, $"/publish/journal/{next}", PublisherKeys.Seal(id, entry, Sign(PublisherKeys.Statement(entry)))));
}

async Task<string> Send(HttpMethod method, string path, byte[]? body = null)
{
    var checksum = body is null ? "" : Journal.Checksum(body);
    var time = DateTimeOffset.UtcNow.ToUnixTimeSeconds().ToString(CultureInfo.InvariantCulture);
    using var request = new HttpRequestMessage(method, path) { Content = body is null ? null : new ByteArrayContent(body) };
    request.Headers.Add("Folium-Key", id);
    request.Headers.Add("Folium-Body", checksum);
    request.Headers.Add("Folium-Time", time);
    request.Headers.Add("Folium-Signature", Base64Url.EncodeToString(Sign(PublisherKeys.Request(method.Method, path, checksum, time))));
    using var answer = await site.SendAsync(request);
    var text = await answer.Content.ReadAsStringAsync();
    return answer.IsSuccessStatusCode ? text : throw new HttpRequestException($"{method} {path}: {(int)answer.StatusCode} {text}");
}

byte[] Sign(byte[] statement) => key.SignData(statement, HashAlgorithmName.SHA256, DSASignatureFormat.IeeeP1363FixedFieldConcatenation);

static long Next(string answer) => JsonElement.Parse(answer).GetProperty("next").GetInt64();

static string Name() => RandomNumberGenerator.GetString("abcdefghijkmnpqrstuvwxyz23456789", 32);

static string Code() => "OLYMPIC-" + string.Join('-', Enumerable.Range(0, 3).Select(_ => RandomNumberGenerator.GetString("23456789ABCDEFGHJKMNPQRSTVWXYZ", 4)));
