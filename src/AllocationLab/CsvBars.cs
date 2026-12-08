using System.Globalization;

namespace AllocationLab;

internal sealed class CsvBars
{
    private sealed record Bar(long Minute, decimal Open, decimal High, decimal Low, decimal Close);
    private readonly string path;
    private readonly List<Bar> bars = [];

    public CsvBars(string directory)
    {
        path = Path.Combine(directory, "bars.csv");
        using var writer = File.CreateText(path);
        writer.WriteLine("minute,open,high,low,close");
        for (int i = 0; i < 512; i++)
        {
            decimal open = 100 + i / 10m;
            writer.WriteLine($"{i},{open},{open + 2},{open - 1},{open + 0.5m}");
        }
    }

    public long ReadBars(int round)
    {
        bars.Clear();
        var lines = File.ReadAllLines(path);
        foreach (var line in lines.AsSpan(1))
        {
            // Force two real copies before splitting the fields.
            var duplicate = new string(line.ToCharArray());
            bars.Add(Deserialize(duplicate));
        }
        return (long)(bars[round % bars.Count].Close * 100);
    }

    private static Bar Deserialize(string line)
    {
        var fields = line.Split(',');
        var culture = CultureInfo.InvariantCulture;
        return new(long.Parse(fields[0], culture), decimal.Parse(fields[1], culture),
            decimal.Parse(fields[2], culture), decimal.Parse(fields[3], culture),
            decimal.Parse(fields[4], culture));
    }
}
