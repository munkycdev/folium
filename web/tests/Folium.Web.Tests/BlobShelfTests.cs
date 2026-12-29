using Azure.Core;
using Azure.Core.Pipeline;
using Azure.Storage;
using Azure.Storage.Blobs;
using Folium.Web.Publishing;

namespace Folium.Web.Tests;

/// <summary>
/// The store in Azure, tried on Azurite, which stands in for it. AZURITE names its address. Azurite knows no rights, so
/// what the site's identity is refused is tried on the real storage.
/// </summary>
public sealed class BlobShelfTests : IAsyncLifetime
{
    private readonly Requests requests = new();
    private BlobShelf shelf = null!;

    public async ValueTask InitializeAsync()
    {
        var address = Environment.GetEnvironmentVariable("AZURITE");
        Assert.SkipUnless(address is not null, "AZURITE names no storage to try this on.");

        // The account that every Azurite has. Its key is in Microsoft's documentation and opens nothing else.
        const string name = "devstoreaccount1", key = "Eby8vdM02xNOcqFlqUwJPLlmEtlCDXJ1OUzFT50uSRZ6IFsuFq2UVErCz4I6tq/K1SZFPTOtr/KBHBeksoGMGw==";
        var options = BlobShelf.Options();
        options.AddPolicy(requests, HttpPipelinePosition.PerRetry);
        var container = new BlobContainerClient(new($"{address}/{name}/t{Guid.NewGuid():N}"), new StorageSharedKeyCredential(name, key), options);
        await container.CreateAsync(cancellationToken: TestContext.Current.CancellationToken);
        requests.Seen.Clear();
        shelf = new(container);
    }

    public ValueTask DisposeAsync() => ValueTask.CompletedTask;

    [Fact]
    public async Task A_file_stays_as_it_was_added_first()
    {
        Assert.Null(await shelf.Read("journal/00000001"));
        Assert.True(await shelf.Add("journal/00000001", [1, 2, 3]));
        Assert.False(await shelf.Add("journal/00000001", [4]));
        Assert.Equal([1, 2, 3], await shelf.Read("journal/00000001"));
        Assert.True(await shelf.Add("keys/a.xml", [5]));
        Assert.Equal(["journal/00000001"], await shelf.Names("journal/"));
    }

    [Fact]
    public async Task The_largest_picture_goes_up_in_one_request_that_can_replace_nothing()
    {
        var picture = new byte[GuestPicture.MostBytes];
        Assert.True(await shelf.Add("pictures/large.jpg", picture));
        Assert.Equal(["PUT * "], requests.Seen);
        Assert.Equal(picture, await shelf.Read("pictures/large.jpg"));

        await using var opened = await shelf.Open("pictures/large.jpg");
        using var read = new MemoryStream();
        await opened!.CopyToAsync(read, TestContext.Current.CancellationToken);
        Assert.Equal(picture, read.ToArray());
        Assert.Null(await shelf.Open("pictures/none.jpg"));
    }

    [Fact]
    public async Task Nothing_but_reading_and_adding_is_ever_asked_for()
    {
        await shelf.Add("a", [1]);
        await shelf.Add("a", [2]);
        await shelf.Read("a");
        await shelf.Names("");
        Assert.All(requests.Seen, r => Assert.True(r is "PUT * " || r.StartsWith("GET ", StringComparison.Ordinal) || r.StartsWith("HEAD ", StringComparison.Ordinal), r));
    }

    /// <summary>Writes down the method of each request, its condition and which part of the interface it uses.</summary>
    private sealed class Requests : HttpPipelineSynchronousPolicy
    {
        public List<string> Seen { get; } = [];

        public override void OnSendingRequest(HttpMessage message)
        {
            message.Request.Headers.TryGetValue("If-None-Match", out var condition);
            var part = System.Web.HttpUtility.ParseQueryString(message.Request.Uri.Query)["comp"];
            Seen.Add($"{message.Request.Method} {condition} {part}");
        }
    }
}
