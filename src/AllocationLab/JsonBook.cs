using Newtonsoft.Json.Linq;

namespace AllocationLab;

internal sealed class JsonBook
{
    private readonly string payload = "[" + string.Join(",", Enumerable.Range(0, 192)
        .Select(i => $$"""{"symbol":"SYM{{i}}","quantity":{{i + 1}}}""")) + "]";
    private JArray? lastBook;

    public long ParseBook(int round)
    {
        lastBook = JArray.Parse(payload);
        string symbols = "";
        foreach (var order in lastBook)
            symbols += (string?)order["symbol"] + ",";
        return symbols.Length + (int)lastBook[round % lastBook.Count]["quantity"]!;
    }
}
