# Capturing allocations, stacks and heaps

Run the following PowerShell commands from the repository root. The recorded environment was Windows x64, SDK 10.0.400, CoreCLR 10.0.16 and Newtonsoft.Json 13.0.4. The manifest pins the Microsoft diagnostics tools to 10.0.750501, pvanalyze to 0.0.1 and Asynkron.Profiler to 0.1.10. The setup script restores the manifest, installs the two helper executables Asynkron launches by name into `artifacts/tool-bin`, and builds the Release executable. [Tool manifest](../dotnet-tools.json) · [setup script](../scripts/Setup.ps1)

```powershell
./scripts/Setup.ps1
$app = (Resolve-Path src/AllocationLab/bin/Release/net10.0/AllocationLab.exe).Path
& $app buffers 128
$out = 'traces/run-' + (Get-Date -Format yyyyMMdd-HHmmss)
./scripts/Collect.ps1 -Output $out
./scripts/Analyze.ps1 -InputFolder $out
```

Use a fresh directory beneath the repository for each run. Each capture has its own folder, and the script stops if that folder already exists. The default runs all four workloads through the requested keyword, verbose GC, mixed performance, isolated thread sampling, and both dumps. `-Profile json,buffers` and `-Kind sampled,cpu` select a subset. The two exhaustive modes below are opt-in. The built executable avoids recording restore and MSBuild work. [Collector](../scripts/Collect.ps1)

| Folder | Signal | Run shape | Reader |
|---|---|---|---|
| `requested` | Runtime event 303, randomized allocation samples | 128 rounds | pvanalyze event inventory |
| `sampled` | Allocation ticks and GC events | 128 rounds | Both analyzers |
| `performance` | GC/runtime events, sampled stacks and round markers | 1,600 rounds | pvanalyze time windows |
| `cpu` | Isolated sampled thread stacks plus runtime rundown | 1,600 rounds | Both analyzers, SpeedScope |
| `dumps` | Reachable heap graph and heap-bearing process dump | Post-loop hold, 100 rounds | Asynkron, dotnet-gcdump, SOS |
| `per-object` | One custom EventPipe event for each reported allocation while the session records | 8 rounds for parsers, 128 for buffers | pvanalyze events and the ordinal checker |
| `full` | dotMemory full allocation traffic and triggered snapshot | 64 rounds and a four-second hold | dotMemory workspace |

## What the requested mask records

To run the individual examples in a scratch directory, first create `$d`. All collector options precede `--`. Everything following it belongs to the child process.

```powershell
$d = New-Item -ItemType Directory -Path "$out/manual"
dotnet dotnet-trace collect --providers 'Microsoft-Windows-DotNETRuntime:0x80000000000:5' --clrevents gc+stack -o "$d/requested.nettrace" -- $app buffers 128
dotnet pvanalyze info "$d/requested.nettrace"
dotnet pvanalyze events "$d/requested.nettrace" --list --format json
```

The collector printed `Ignoring --clrevents` because an explicit runtime provider took precedence. The buffers capture contained 1,290 records that pvanalyze 0.0.1 labels `EventID(303)`. The .NET 10 keyword enables randomized sampling. pvanalyze's `alloc` command found no ticks, and Asynkron's memory replay returned 0 B. A zero in this report tells you that this reader had no allocation ticks to aggregate. [Exact invocation log](../traces/tool-checks/exact-command.log) · [event inventory](../traces/coreclr/buffers/requested/pv-events.json) · [Asynkron output](../traces/coreclr/buffers/requested/asynkron-memory.txt) · [collector keyword definitions](https://learn.microsoft.com/dotnet/core/diagnostics/dotnet-trace)

If you want the new allocation sampler, GC, and stack keywords in the same provider, OR the bits into one mask. The tested combined recording contained 1,300 event-303 records and 63 `GC/Start` events. Use `gc-verbose` separately to reproduce the allocation-tick reports in this lab. [Combined event inventory](../traces/tool-checks/combined-keywords/events.json)

```powershell
dotnet dotnet-trace collect --providers 'Microsoft-Windows-DotNETRuntime:0x80040000001:5' -o "$d/combined.nettrace" -- $app buffers 128
dotnet dotnet-trace collect --profile gc-verbose -o "$d/ticks.nettrace" -- $app buffers 128
dotnet pvanalyze alloc "$d/ticks.nettrace" --group-by type --top 10 --format json
```

## Per-object EventPipe recording on CoreCLR

For the optional Windows x64 profiler, install Visual Studio's **Desktop development with C++**, the Windows SDK, and the **.NET Framework 4.8 SDK** component that supplies `cor.h`. Use PowerShell 7.4+ for child-specific environment variables. The build downloads Microsoft's .NET 10 `corprof.h` and checks its SHA-256 digest. The DLL loads only into the selected lab process. It requires no COM registration. [Build script](../scripts/BuildProfiler.ps1) · [profiler implementation](../tools/AllocationEvents/Profiler.cpp)

```powershell
./scripts/BuildProfiler.ps1
./scripts/Collect.ps1 -Output $out -Kind per-object
./scripts/CheckObjects.ps1 "$out/buffers/per-object/buffers-per-object.nettrace"
Get-Content "$out/buffers/per-object/coverage.json"
```

The child starts with `DOTNET_DefaultDiagnosticPortSuspend=1`. The script attaches `dotnet-trace` by PID and resumes startup after it installs both providers. At initialization, the DLL enables the CLR's `ObjectAllocated` callback. It obtains the object size from `GetObjectSize2` and asks EventPipe for a stack on each write. Each record carries the runtime class ID, size in bytes and a process-wide ordinal. Class IDs are meaningful within that process. The profiler measures managed heap objects and has no visibility into native or GPU memory. [Capture script](../scripts/CollectObjects.ps1) · [ObjectAllocated semantics](https://learn.microsoft.com/dotnet/framework/unmanaged-api/profiling/icorprofilercallback-objectallocated-method) · [profiler EventPipe API](https://learn.microsoft.com/dotnet/core/unmanaged-api/profiling/icorprofilerinfo12-eventpipecreateprovider-method)

```mermaid
sequenceDiagram
    participant C as dotnet-trace
    participant R as Suspended CoreCLR
    participant P as AllocationEvents profiler
    C->>R: Enable providers and resume
    R->>P: Initialize profiling API
    loop Managed heap allocation
        R->>P: ObjectAllocated(object, class)
        P->>R: GetObjectSize2 and EventPipeWriteEvent
        R-->>C: ObjectAllocated with ordinal and size
    end
    C->>C: Finalize nettrace
    P->>P: Write shutdown callback count to stderr
```

The buffer recording contains contiguous ordinals 1–10,730, all 256 round markers and all 2,048 predicted large arrays. The profiler counted 10,737 callbacks by shutdown. The seven later callbacks lie outside the saved interval. `Lost Events: 0` describes transport loss reported by the reader. Compare the ordinal range, expected work, write errors and shutdown count before making a claim about coverage. Per-object instrumentation also changes timing substantially, so measure frame latency in a separate run. [Coverage](../traces/coreclr/buffers/per-object/coverage.json) · [capture metadata](../traces/coreclr/buffers/per-object/pv-info.txt)

## A full-allocation workspace with named types

The optional dotMemory CLI adds a second exhaustive CoreCLR view with type and call-site navigation in its desktop reader. The following retrieves the same Windows x64 CLI used for the saved workspaces. The downloaded package lives under the temporary directory.

```powershell
$id = 'jetbrains.dotmemory.console.windows-x64'
$ver = '2026.3.1'
$cache = Join-Path $env:TEMP "$id.$ver"
if (!(Test-Path "$cache/tools/dotMemory.exe")) {
    Invoke-WebRequest "https://api.nuget.org/v3-flatcontainer/$id/$ver/$id.$ver.nupkg" -OutFile "$cache.zip"
    Expand-Archive "$cache.zip" $cache -Force
}
./scripts/Collect.ps1 -Output $out -Kind full -DotMemory "$cache/tools/dotMemory.exe"
```

The underlying launch is `dotMemory start --collect-alloc --trigger-timer=1s --trigger-max-snapshots=1 --save-to-file=...`. The CLI starts the child, enables full allocation traffic and takes a snapshot while the final batch is retained. The API and file format differ from EventPipe. The saved CLI log verifies connection, snapshot completion and workspace save. Use the desktop **Memory Traffic** view for allocation call sites. [Buffer workspace](../traces/coreclr/buffers/full/buffers-full.dmw) · [collector log](../traces/coreclr/buffers/full/buffers-full.log) · [dotMemory CLI](https://www.jetbrains.com/help/dotmemory/Working_with_dotMemory_Command-Line_Profiler.html)

## Stack sampling and the performance timeline

```powershell
dotnet dotnet-trace list-profiles
dotnet dotnet-trace collect --profile dotnet-sampled-thread-time -o "$d/cpu.nettrace" -- $app json 1600
dotnet dotnet-trace collect --profile dotnet-common,dotnet-sampled-thread-time --providers 'AllocationLab-Work:0xFFFFFFFFFFFFFFFF:4' -o "$d/performance.nettrace" -- $app json 1600
```

The app emits start/stop events carrying an integer round ID when its provider is enabled. The mixed recording preserves their ordering alongside GC and loader activity. For method rankings the isolated capture avoids thousands of marker and runtime events entering an analyzer's stack aggregation. These samples observe thread stacks at intervals. Exact CPU utilization, scheduler waits, GPU execution and display presentation each require other signals. [EventPipe and OS tracing](https://learn.microsoft.com/dotnet/core/diagnostics/eventpipe)

## The heap after the final frame

```powershell
# In terminal one. Wait for READY and copy the printed PID.
& $app buffers 100 120

# In terminal two, from the repository root.
$target = Read-Host 'Workload PID'
dotnet dotnet-gcdump collect -p $target -t 25 -o ./buffers.gcdump
dotnet dotnet-dump collect -p $target --type Heap -o ./buffers.dmp
dotnet dotnet-gcdump report ./buffers.gcdump
dotnet dotnet-dump analyze ./buffers.dmp -c 'dumpheap -stat' -c exit
```

The automated path waits for `READY` before attaching. `dotnet-gcdump` induces a generation-2 collection to reconstruct the heap graph. The subsequent process dump therefore sees a heap already affected by that collection. Run the application again if you want to examine an unforced heap. Dump collection also pauses the process, so the lab uses a dedicated run for this measurement. [Microsoft's gcdump documentation](https://learn.microsoft.com/dotnet/core/diagnostics/dotnet-gcdump)

## Repeat with Native AOT

```powershell
dotnet publish src/AllocationLab -c Release -r win-x64 -p:PublishAot=true -p:RuntimeFrameworkVersion=10.0.16 -o artifacts/aot-10.0.16
$aot = './artifacts/aot-10.0.16/AllocationLab.exe'
foreach ($name in 'csv','json','xml','buffers') { & $aot $name 100 }
$aotOut = 'traces/aot-' + (Get-Date -Format yyyyMMdd-HHmmss)
./scripts/Collect.ps1 -Output $aotOut -Executable $aot
./scripts/Analyze.ps1 -InputFolder $aotOut
```

The project explicitly enables `EventSourceSupport` so EventPipe and the round markers are present in the published image. Keep the matching executable and native PDB together. Publish produced trim/AOT warnings for Newtonsoft.Json and AOT warnings for Microsoft.CSharp and System.Linq.Expressions. All four tested code paths completed with `dynamicCode=False` and matching CoreCLR checksums. The JSON test covers the token DOM and explicit conversions used here. Other serializer contracts require their own AOT tests. The tool-by-tool results appear in the next article. [Publish log](../traces/nativeaot/publish.txt) · [Native AOT diagnostics](https://learn.microsoft.com/dotnet/core/deploying/native-aot/diagnostics) · [analysis](analysis.md)
