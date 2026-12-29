using Azure;
using Azure.Storage;
using Azure.Storage.Blobs;
using Azure.Storage.Blobs.Models;

namespace Folium.Web.Publishing;

/// <summary>
/// Where published albums lie. It can read and add. Changing and removing don't exist here, and the site's identity
/// has no right to do them either (ADR 030).
/// </summary>
public interface IShelf
{
    Task<byte[]?> Read(string name);

    /// <summary>Adds a new file. False if one of that name is there already, which then stays as it is.</summary>
    Task<bool> Add(string name, byte[] content);

    Task<IReadOnlyList<string>> Names(string prefix);
}

/// <summary>A private container in Azure Blob Storage.</summary>
public sealed class BlobShelf(BlobContainerClient container) : IShelf
{
    // A file goes up in one request, because sending it in pieces needs the right to replace files.
    private static readonly StorageTransferOptions Whole = new() { InitialTransferSize = 64 << 20, MaximumTransferSize = 64 << 20 };

    public async Task<byte[]?> Read(string name)
    {
        try
        {
            return (await container.GetBlobClient(name).DownloadContentAsync()).Value.Content.ToArray();
        }
        catch (RequestFailedException fault) when (fault.ErrorCode == BlobErrorCode.BlobNotFound)
        {
            return null;
        }
    }

    public async Task<bool> Add(string name, byte[] content)
    {
        try
        {
            using var bytes = new MemoryStream(content, writable: false);
            await container.GetBlobClient(name).UploadAsync(bytes, new BlobUploadOptions
            {
                Conditions = new() { IfNoneMatch = ETag.All },
                TransferOptions = Whole,
            });
            return true;
        }
        catch (RequestFailedException fault) when (fault.Status is StatusCodes.Status403Forbidden or StatusCodes.Status409Conflict or StatusCodes.Status412PreconditionFailed)
        {
            // Without the right to replace, a name that is taken can look like a missing permission.
            if (await container.GetBlobClient(name).ExistsAsync())
            {
                return false;
            }

            throw;
        }
    }

    public async Task<IReadOnlyList<string>> Names(string prefix)
    {
        var names = new List<string>();
        await foreach (var blob in container.GetBlobsAsync(BlobTraits.None, BlobStates.None, prefix, CancellationToken.None))
        {
            names.Add(blob.Name);
        }

        return names;
    }
}

/// <summary>A folder, for trying the site on a computer and for its checks.</summary>
public sealed class FolderShelf(string folder) : IShelf
{
    public async Task<byte[]?> Read(string name)
    {
        var path = Path.Combine(folder, name);
        return File.Exists(path) ? await File.ReadAllBytesAsync(path) : null;
    }

    public async Task<bool> Add(string name, byte[] content)
    {
        var path = Path.Combine(folder, name);
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        try
        {
            await using var file = new FileStream(path, FileMode.CreateNew);
            await file.WriteAsync(content);
            return true;
        }
        catch (IOException) when (File.Exists(path))
        {
            return false;
        }
    }

    public Task<IReadOnlyList<string>> Names(string prefix)
    {
        var place = Path.Combine(folder, prefix);
        return Task.FromResult<IReadOnlyList<string>>(Directory.Exists(place) ? [.. Directory.GetFiles(place).Select(file => prefix + Path.GetFileName(file))] : []);
    }
}

/// <summary>A site without a store: it has no albums and takes none.</summary>
public sealed class NoShelf : IShelf
{
    public Task<byte[]?> Read(string name) => Task.FromResult<byte[]?>(null);

    public Task<bool> Add(string name, byte[] content) => throw new InvalidOperationException("This site has no store.");

    public Task<IReadOnlyList<string>> Names(string prefix) => Task.FromResult<IReadOnlyList<string>>([]);
}
