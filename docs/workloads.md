# Four ways to allocate

The experiment holds input and iteration count constant. Each workload keeps its most recent result alive, so a heap dump answers a second question after the loop finishes. The difference between accumulated allocation and reachable data is particularly easy to see in the frame-buffer workload.

```mermaid
flowchart LR
    A[Select profile] --> B[Build fixture once]
    B --> C[Read workload-thread byte counter]
    C --> D[Run one batch]
    D -->|more rounds| D
    D --> E[Read counter and print checksum]
    E --> F[Optional hold with result reachable]
    F --> G[Heap graph or process dump]
```

The fixtures use invariant culture and deterministic inputs. The byte delta spans the synchronous loop on one thread. Setup, console output and the hold sit outside that interval. First-use allocations within the loop are included. EventPipe sees a wider interval and can record other threads. The checksum lets you compare equivalent work across builds. [Entry point](../src/AllocationLab/Program.cs)

## CSV bars and synchronous reads

Each process writes a private temporary CSV with 512 generated rows. Open increases by 0.1 per minute, high is open + 2, low is open − 1 and close is open + 0.5. Every round opens the file synchronously and materializes all lines. The hand-written deserializer expects exactly the lab's five positional numeric fields. A general CSV reader would also need quoted-field and escape handling.

```csharp
var lines = File.ReadAllLines(path);
foreach (var line in lines.AsSpan(1))
{
    var duplicate = new string(line.ToCharArray());
    bars.Add(Deserialize(duplicate));
}
```

Each row becomes a character array, a second string, a split-field array, field strings and a reference-type bar containing four decimals. Clearing the list reuses its backing array while releasing references to prior bars. Repeated reads often hit the filesystem cache. To investigate a stall at `ReadFile`, correlate the read with OS-level file I/O and scheduling events before attributing the stall to physical storage. [CSV implementation](../src/AllocationLab/CsvBars.cs)

## Newtonsoft.Json and the growing prefix

Each round parses 192 order objects with `JArray.Parse` and keeps the last token tree. It then builds a comma-separated symbol list by repeatedly appending to an immutable string.

```csharp
lastBook = JArray.Parse(payload);
string symbols = "";
foreach (var order in lastBook)
    symbols += (string?)order["symbol"] + ",";
```

For similarly sized symbols, each append copies a prefix proportional to the number already processed. The final string grows linearly while the cumulative characters copied grow quadratically. The token model simultaneously allocates objects for containers, properties and values. The saved allocation report ranks strings first, while the independent stack capture shows time under `JContainer.ReadContentFrom`. Those are different observations from the same workload. To test the contribution of concatenation, substitute a single `StringBuilder` and rerun with the original payload and checksum. [JSON implementation](../src/AllocationLab/JsonBook.cs) · [CPU report](../traces/coreclr/json/cpu/asynkron-cpu.txt)

## XML and overlapping object graphs

The scene has 256 entities with an attribute and two child elements each. `XDocument.Parse` builds an entire tree. `new XElement(entity)` then deep-copies each entity and `ToArray()` retains the copies. During cloning, the original document and part of the second tree coexist. After return, only the clones have a workload-owned reference.

```csharp
var document = XDocument.Parse(scene);
meshes = document.Root!.Elements("entity").Select(entity => new XElement(entity)).ToArray();
```

In the 128-round CoreCLR capture, `XElement` accounted for 122 of 205 ticks and 12,979,648 attributed bytes. That measures cumulative allocation pressure. A post-run dump can show the cloned elements even though the source document has already become collectible. Comparing this run with one that streams just the needed fields would test the cost of the DOM and cloning together. [XML implementation](../src/AllocationLab/XmlScene.cs) · [allocation report](../traces/coreclr/xml/sampled/pv-alloc.json)

## Unpooled frame buffers and a checkable prediction

Each frame constructs eight 96 KiB source arrays and eight equally sized destination arrays. It fills the source, copies it synchronously, reads every byte into a checksum and keeps the eight destinations until the next frame replaces them. These objects exceed the default 85,000-byte large-object threshold. On the tested x64 runtime, the measured object size was 98,328 bytes for 98,304 bytes of payload. [Buffer implementation](../src/AllocationLab/FrameBuffers.cs) · [GC configuration](https://learn.microsoft.com/dotnet/core/runtime-config/garbage-collector)

| Quantity | Calculation | Observation |
|---|---:|---:|
| Arrays allocated in 128 rounds | 128 × 8 × 2 | 2,048 per-object events of that size |
| Managed object bytes for the loop | 2,048 × 98,328 | 201,375,744 bytes in the workload-thread counter |
| Tick-attributed bytes for `Byte[]` | 1,024 × 196,656 | 201,375,744 bytes in the sampled allocation table |
| Final history after any positive round count | 8 × 98,328 | 786,624 bytes across eight matching objects in the process dump |

The agreement in total byte count is specific to this regular workload. The sampled average, 196,656, is twice the measured object size. Reading the tick count as the object count would undercount allocations by half. [Per-object validation](../traces/coreclr/buffers/per-object/coverage.json) · [sampled table](../traces/coreclr/buffers/sampled/pv-alloc.json) · [eight objects in SOS](../traces/coreclr/buffers/dumps/sos-buffers.txt)

## Measured signatures

These were separate Release processes, each running 128 rounds with `gc-verbose` on CoreCLR 10.0.16. The last column comes from the GC timeline in each capture. Timing, GC cadence, and which object crosses a sampling boundary can change on a rerun.

| Profile | Workload-thread bytes | Tick-attributed bytes, whole recording | Ticks | Leading type | GC timeline rows |
|---|---:|---:|---:|---|---:|
| CSV | 39,512,096 | 40,278,496 | 377 | `System.String` | 4 |
| JSON | 57,397,520 | 58,062,808 | 545 | `System.String` | 6 |
| XML | 21,082,472 | 21,820,696 | 205 | `System.Xml.Linq.XElement` | 2 |
| Buffers | 201,375,744 | 202,550,296 | 1,035 | `System.Byte[]` | 63 |

For the original logs and machine-readable tables, open the sampled folder for the workload. [CSV](../traces/coreclr/csv/sampled/) · [JSON](../traces/coreclr/json/sampled/) · [XML](../traces/coreclr/xml/sampled/) · [buffers](../traces/coreclr/buffers/sampled/)
