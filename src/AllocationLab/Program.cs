using System.Diagnostics;
using System.Diagnostics.Tracing;
using System.Globalization;
using System.Runtime.CompilerServices;
using AllocationLab;

const string usage = "AllocationLab <csv|json|xml|buffers> [rounds 1..100000] [hold-seconds 0..600]";
if (args is ["--help"] or ["-h"])
{
    Console.WriteLine(usage);
    return 0;
}

int rounds = 100, hold = 0;
if (args.Length is < 1 or > 3 || args[0] is not ("csv" or "json" or "xml" or "buffers") ||
    (args.Length >= 2 && (!int.TryParse(args[1], out rounds) || rounds is < 1 or > 100000)) ||
    (args.Length == 3 && (!int.TryParse(args[2], out hold) || hold is < 0 or > 600)))
{
    Console.Error.WriteLine(usage);
    return 2;
}

CultureInfo.CurrentCulture = CultureInfo.InvariantCulture;
var work = Directory.CreateTempSubdirectory("allocation-lab-");
Func<int, long> step;
long bytes, elapsed, checksum = 0;
try
{
    step = args[0] switch
    {
        "csv" => new CsvBars(work.FullName).ReadBars,
        "json" => new JsonBook().ParseBook,
        "xml" => new XmlScene().LoadScene,
        _ => new FrameBuffers().DecodeFrame
    };
    Console.WriteLine($"profile={args[0]} rounds={rounds} pid={Environment.ProcessId} dynamicCode={RuntimeFeature.IsDynamicCodeSupported}");
    var events = LabEvents.Log;
    var timer = Stopwatch.StartNew();
    long start = GC.GetAllocatedBytesForCurrentThread();
    for (int i = 0; i < rounds; i++)
    {
        if (events.IsEnabled()) events.RoundStart(i);
        checksum += step(i);
        if (events.IsEnabled()) events.RoundStop(i);
    }
    bytes = GC.GetAllocatedBytesForCurrentThread() - start;
    elapsed = timer.ElapsedMilliseconds;
}
finally
{
    work.Delete(recursive: true);
}
Console.WriteLine($"READY checksum={checksum} threadAllocatedBytes={bytes} elapsedMs={elapsed} holdSeconds={hold}");
Thread.Sleep(TimeSpan.FromSeconds(hold));
GC.KeepAlive(step); // Retain the last batch through dump collection.
return 0;

[EventSource(Name = "AllocationLab-Work")]
internal sealed class LabEvents : EventSource
{
    internal static readonly LabEvents Log = new();
    [Event(1)] public void RoundStart(int round) => WriteEvent(1, round);
    [Event(2)] public void RoundStop(int round) => WriteEvent(2, round);
}
