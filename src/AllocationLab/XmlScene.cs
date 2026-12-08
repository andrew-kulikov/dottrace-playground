using System.Xml.Linq;

namespace AllocationLab;

internal sealed class XmlScene
{
    private readonly string scene = "<scene>" + string.Concat(Enumerable.Range(0, 256)
        .Select(i => $"<entity id='{i}'><mesh>mesh{i % 9}</mesh><x>{i}</x></entity>")) + "</scene>";
    private XElement[] meshes = [];

    public long LoadScene(int round)
    {
        var document = XDocument.Parse(scene);
        meshes = document.Root!.Elements("entity").Select(entity => new XElement(entity)).ToArray();
        return meshes.Length + (int)meshes[round % meshes.Length].Element("x")!;
    }
}
