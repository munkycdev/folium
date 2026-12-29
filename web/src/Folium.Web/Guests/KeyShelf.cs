using System.Text;
using System.Xml.Linq;
using Folium.Web.Publishing;
using Microsoft.AspNetCore.DataProtection.Repositories;

namespace Folium.Web.Guests;

/// <summary>
/// The keys that seal the cookies of guests, each in a file of its own, so that a new version of the site signs nobody
/// out. Microsoft's own package keeps them in one file and replaces it, which this store refuses.
/// </summary>
public sealed class KeyShelf(IShelf shelf) : IXmlRepository
{
    public IReadOnlyCollection<XElement> GetAllElements() => Task.Run(async () =>
    {
        var keys = new List<XElement>();
        foreach (var name in await shelf.Names("keys/"))
        {
            keys.Add(XElement.Parse(Encoding.UTF8.GetString((await shelf.Read(name))!)));
        }

        return keys;
    }).GetAwaiter().GetResult();

    public void StoreElement(XElement element, string friendlyName) => Task.Run(async () =>
    {
        if (!await shelf.Add($"keys/{friendlyName}.xml", Encoding.UTF8.GetBytes(element.ToString(SaveOptions.DisableFormatting))))
        {
            throw new InvalidOperationException($"There is a key {friendlyName} already.");
        }
    }).GetAwaiter().GetResult();
}
