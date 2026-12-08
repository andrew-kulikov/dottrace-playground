# From a long frame to a call site

For a .NET 10 **CoreCLR game**, I would choose **pvanalyze as the primary trace reader**. Frame regressions usually start with a timestamp and a missed budget. The ability to preserve frame boundaries, query a narrow interval, and correlate GC or loader events at that timestamp is more valuable for that question than a whole-process top-ten table. I would use **Asynkron.Profiler** when the next question is which managed call chain allocated a type, or what survived a scene transition. The following walkthrough uses the shipped recordings; none of the times are benchmark claims about a game engine.

## Replaying both readers

Run `./scripts/Setup.ps1` first. The analysis script prepends the local collector shims to `PATH` and places reports next to each input. For individual Asynkron commands, set the same search path in your shell.

```powershell
$env:PATH = (Resolve-Path artifacts/tool-bin).Path + [IO.Path]::PathSeparator + $env:PATH
./scripts/Analyze.ps1 traces/coreclr
./scripts/Analyze.ps1 traces/nativeaot

$base = 'traces/coreclr/json'
$perf = "$base/performance/json-performance.nettrace"
$cpu = "$base/cpu/json-cpu.nettrace"
$ticks = "$base/sampled/json-sampled.nettrace"
dotnet pvanalyze info $perf
dotnet pvanalyze events $perf --list --format json
dotnet pvanalyze timeline $perf --lanes gc,cpu,jit,events --buckets 32 --format json
dotnet asynkron-profiler --cpu --input $cpu
dotnet asynkron-profiler --memory --input $ticks
```

Read the PID, duration and lost-event count first, then verify the event inventory. In this experiment a tool could open the file, return exit code zero, and still give an empty or misleading answer. pvanalyze creates sibling ETLX caches. `dotnet pvanalyze clean <trace-file>` removes its derived cache for that input. Asynkron can also create `profile-output` intermediates and a SpeedScope conversion. Using a different working directory per recording keeps identically named CoreCLR and AOT inputs apart. [Analysis script](../scripts/Analyze.ps1)

## Reconstruct the slow round

For a 60 Hz simulation the nominal frame budget is about 16.67 ms. The longest marked JSON round took 20.863 ms. Its position changes the diagnosis: it was the **first** round, before the parser had handled a single order. The median round in the same process was 0.386 ms. A game that performs this work during level loading has a different user-visible problem from one that invokes it on the first interactive frame.

| CoreCLR capture, 1,600 rounds each | Median ms | P99 ms | Maximum ms | Round at maximum |
|---|---:|---:|---:|---:|
| CSV | 0.373 | 1.081 | 7.914 | 0 |
| JSON | 0.386 | 1.100 | 20.863 | 0 |
| XML | 0.485 | 1.747 | 10.417 | 1,551 |
| Buffers | 0.444 | 0.898 | 5.297 | 0 |

Compute nearest-rank percentiles from paired markers on the single workload thread. This also checks the event pairing before subtracting timestamps. For a multithreaded game, pair by frame ID and phase and track the update and render threads separately.

```powershell
$rows = Get-Content "$base/performance/pv-rounds.json" -Raw | ConvertFrom-Json
$frames = for ($i = 0; $i -lt $rows.Count; $i += 2) {
    $a = $rows[$i]
    $b = $rows[$i + 1]
    if ($a.eventName -ne 'Round/Start' -or $b.eventName -ne 'Round/Stop' -or
        $a.message -ne $b.message -or $a.threadId -ne $b.threadId) { throw 'Unpaired round' }
    [pscustomobject]@{ Round = $a.message; Start = $a.timestampMs; End = $b.timestampMs; Ms = $b.timestampMs - $a.timestampMs }
}
$sorted = @($frames | Sort-Object Ms)
$sorted[[math]::Ceiling(0.99 * $sorted.Count) - 1]
$sorted[-1]
dotnet pvanalyze events $perf --from 62.298 --to 83.161 --list --format json
dotnet pvanalyze snapshot $perf --at 72.7 --window 10.5 --format json
```

The JSON interval contained assembly-load activity and 12 sample-profiler events, with no `GC/Start` in the filtered inventory. A `GC/SuspendEEStart` record by itself cannot establish a collection. In the later XML outlier, 947.248–957.665 ms, the surrounding 947–958 ms interval likewise had no `GC/Start`. The recording establishes that the round was long; it leaves the cause of the XML delay unresolved. For a real missed frame, the next capture would include thread scheduling, I/O waits or GPU timestamps according to which thread or device was late. [JSON window](../traces/coreclr/json/performance/round0-events.json) · [XML window](../traces/coreclr/xml/performance/round1551-events.json)

```mermaid
flowchart TD
    A[Frame exceeds budget] --> B[Pair frame ID and phase markers]
    B --> C[Query GC and loader events in interval]
    C --> D{What overlaps?}
    D -->|GC pause| E[Measure pause overlap and inspect allocation ticks]
    D -->|Managed execution| F[Replay same scene with isolated stack sampling]
    D -->|Unexplained gap| G[Collect scheduler and device timing]
    E --> H[Compare allocation site with surviving heap]
```

## Keep event counts and stack samples separate

The mixed CSV recording contains **6,734 total events**, including **429 `Thread/Sample` events** and **3,200 round markers**. On this file, pvanalyze 0.0.1 `cpustacks` reported **6,734 samples** and **6,734 ms** for a recording lasting about 0.93 seconds. The match to *all* events, together with the marker-writing method near the top, makes that CPU total unsuitable for estimating time on core. Multiple sampled threads can also yield aggregate times above wall time. Compare the inventory with the ranking before interpreting the units. [Mixed trace metadata](../traces/coreclr/csv/performance/pv-info.txt) · [inventory](../traces/coreclr/csv/performance/pv-events.json) · [stack report](../traces/coreclr/csv/performance/pv-cpu.json)

```powershell
dotnet pvanalyze cpustacks $cpu --top 15
dotnet pvanalyze calltree $cpu --hot-path --depth 8
dotnet pvanalyze cpustacks $cpu --format speedscope --output ./json-cpu.speedscope.json
dotnet asynkron-profiler --cpu --input $cpu --root ParseBook --calltree-depth 6
```

On the isolated JSON trace Asynkron showed `JsonBook.ParseBook` and `JContainer.ReadContentFrom`. On the isolated buffer trace it showed `FrameBuffers.DecodeFrame` and `Buffer.MemmoveInternal`. Use inclusive time to identify the subsystem, then inspect children or exclusive samples to find work directly in a method. Nested inclusive times overlap. Asynkron's sampled “Calls” column cannot supply exact invocation counts: for example, it displayed one `DecodeFrame` entry for a run that invoked the method 1,600 times. [JSON call tree](../traces/coreclr/json/cpu/asynkron-cpu.txt) · [buffer call tree](../traces/coreclr/buffers/cpu/asynkron-cpu.txt) · [SpeedScope export](../traces/coreclr/buffers/cpu/pv-speedscope.json)

## Attribute churn, then inspect retention

```powershell
$b = 'traces/coreclr/buffers'
dotnet pvanalyze alloc "$b/sampled/buffers-sampled.nettrace" --top 8 --format json
dotnet pvanalyze gcstats "$b/sampled/buffers-sampled.nettrace" --timeline --longest 5
dotnet asynkron-profiler --memory --input "$b/sampled/buffers-sampled.nettrace"
dotnet asynkron-profiler --heap --input "$b/dumps/buffers-dumps.gcdump"
dotnet dotnet-dump analyze "$b/dumps/buffers-dumps.dmp" -c 'dumpheap -type System.Byte[] -min 98000 -max 99000' -c exit
```

The graph reported 1,090,849 live heap bytes and 3,813 objects across the process. Its large-byte-array row showed object size 98,328 and count eight. `dumpheap` independently found the same eight objects. In SOS, `dumpheap -type AllocationLab.FrameBuffers` locates the owner. Pass that address to `dumpobj`, then pass the value of `history` to `dumparray`. All eight slots point to the identified large arrays. Addresses change on each run. A separate `gcroot` probe in this saved dump returned zero roots for the first array, so the demonstrated reference path ends at the owner field. [Heap report](../traces/coreclr/buffers/dumps/asynkron-heap.txt) · [SOS object list](../traces/coreclr/buffers/dumps/sos-buffers.txt) · [SOS field and eight references](../traces/coreclr/buffers/dumps/sos-history.txt)

To inspect exact allocation sizes and counts, use the custom event provider. For the shipped buffer trace, the following pipeline returns 2,048 rows. pvanalyze 0.0.1's `--list` shortcut counted the entire custom event type even with `--payload` supplied; filter individual rows when the payload matters.

```powershell
$f = "$b/per-object/buffers-per-object.nettrace"
$matchesBySize = dotnet pvanalyze events $f --provider AllocationLab-Objects --payload 'Size=98328,' --limit 4096 --format json | ConvertFrom-Json
$matchesBySize.Count
./scripts/CheckObjects.ps1 $f
```

The standard allocation tables consume CLR allocation ticks. The custom provider and event 303 can both be present in valid traces that give Asynkron a 0 B memory table. For event 303 the pinned pvanalyze reader supplies a raw event inventory. For the custom event it decodes the class ID, size, and ordinal, so you can test the result directly. [Coverage check](../scripts/CheckObjects.ps1) · [raw event-303 result](../traces/coreclr/buffers/requested/pv-events.json)

## Native AOT results

All four published workloads completed 100 rounds. The CSV, JSON, XML and buffer checksums were respectively 1,054,500, 128,450, 30,550 and 4,168,089,600 on both runtimes. The native executable and its matching PDB are in `artifacts/aot-10.0.16`. The observations below apply to this Windows x64 .NET 10.0.16 build and these reader versions. [Native smoke runs](../traces/nativeaot/) · [Microsoft's Native AOT diagnostics guidance](https://learn.microsoft.com/dotnet/core/deploying/native-aot/diagnostics)

| Operation | Native AOT result |
|---|---|
| EventPipe launch and round markers | All four performance traces opened. The buffer trace contained 1,600 start/stop pairs with IDs and timestamps. |
| Randomized samples | The buffer capture contained 1,274 event-303 records. |
| Allocation ticks | Both readers recovered volume. The buffer report grouped all 1,037 ticks and 202,761,992 attributed bytes under `NULL`. |
| Sampled stacks | The buffer trace had samples. Asynkron's call tree resolved the workload to `?` and pvanalyze showed unresolved frames. The native PDB beside the executable did not supply managed names on this replay path. |
| Heap graph | The buffer `.gcdump` opened. It reported 1,835,257 heap bytes and 15,792 objects but provided no type rows. |
| Process dump | `dotnet-dump collect --type Heap` wrote the dump. SOS `dumpheap -stat` reported `No CLR runtime found`. Use the matching native executable and PDB with a native debugger for native stack inspection. |
| Exhaustive allocation tracking | With the profiler environment set, Native AOT emitted all 256 workload markers but zero custom allocation events and no profiler shutdown counters. The separate dotMemory launch probe completed the workload, timed out without a profiling session and saved no workspace. |

[AOT buffer tick table](../traces/nativeaot/buffers/sampled/pv-alloc.json) · [sampled CPU tree](../traces/nativeaot/buffers/cpu/asynkron-cpu.txt) · [heap report](../traces/nativeaot/buffers/dumps/asynkron-heap.txt) · [SOS output](../traces/nativeaot/buffers/dumps/sos.txt) · [callback probe](../traces/tool-checks/aot-profiler/events.json) · [dotMemory probe](../traces/nativeaot/buffers/full/probe.txt) · [matching native binary and symbols](../traces/nativeaot/symbols/)

## Choosing a tool

| Tool | Advantages | Costs and limits observed here |
|---|---|---|
| **pvanalyze 0.0.1** | Raw provider/event/payload queries, PID/TID filters, millisecond windows, GC timelines, type summaries, machine-readable JSON and SpeedScope export. Also exposes JIT, exceptions, caller/callee and DATAS commands for suitably configured traces. | Offline reader. ETLX caches use disk. Mixed-event stack totals need an independent sample inventory. The allocation summary expects ticks. Both dump formats failed its `info` command. |
| **Asynkron.Profiler 0.1.10** | Human-readable sampled CPU trees, per-type allocation-site trees and `.gcdump` replay. Supports launch profiling and focused memory, exception and contention modes. Substring roots and depth limits keep a subsystem report manageable. | Less suitable for precise frame-window correlation and structured event queries. CPU conversion and heap replay require helper executables on `PATH`. `.dmp` input was unsupported. AOT replay lost type/method attribution. |
| **Microsoft diagnostics CLIs** | `dotnet-trace` controls providers and preserves raw events. `dotnet-gcdump` captures a live graph. `dotnet-dump` and SOS let you follow fields, arrays and object addresses on CoreCLR. | The operator must select the right signal. Induced collections and dumps perturb the workload. A raw recording does not guarantee that its reader decodes every event. |
| **Full-allocation collectors** | The custom CLR callback provides inspectable per-object records inside EventPipe. dotMemory provides a workspace and rich type/call-site views. | Higher overhead and different requirements. The custom build is Windows x64 and its class IDs are process local. The dotMemory workspace requires its own reader. Both were used on CoreCLR. |

**Version matters for replay.** Asynkron 0.1.25 printed `Hot JIT disasm requires a command, not --input.` for the ordinary offline memory command and returned exit code 0. Version 0.1.21 reproduced the issue. The manifest pins 0.1.10, which produced CPU, allocation and heap reports. In CI, check for the expected report content and input events as well as process success. [Captured 0.1.25 output](../traces/tool-checks/asynkron-0.1.25.txt) · [pvanalyze upstream](https://github.com/adityamandaleeka/pvanalyze) · [Asynkron upstream](https://github.com/asynkron/Asynkron.Profiler)

For a game, instrument update, render submission, asset streaming and scene transitions with frame IDs. Keep the original trace, record the same deterministic replay on each build, and separate startup frames from steady-state frames when comparing percentiles. Use pvanalyze to identify **which frame and which phase** changed. Then use an isolated stack capture or Asynkron allocation tree to locate the code responsible. For a shipping Native AOT game on Windows, keep pvanalyze for marker timing and add symbolized OS-level CPU traces for attribution. GPU-bound frames need GPU timestamps or a graphics profiler. Neither managed CLI measured GPU work in this experiment.
