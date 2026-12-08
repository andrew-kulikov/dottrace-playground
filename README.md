# Profiling allocation-heavy .NET 10 code

A Windows x64 lab with four selectable workloads, real CoreCLR and Native AOT recordings, and two CLI analyzers. Start with the buffer workload if you want a result you can verify by hand. At 128 rounds it allocated 2,048 large arrays. The per-object trace recorded all 2,048. The sampled type report attributed 1,024 ticks to byte arrays. A separate heap snapshot found the eight arrays held by the final frame.

## Run it

From the repository root in PowerShell 7.4 or newer, with the .NET 10 SDK installed:

```powershell
./scripts/Setup.ps1
dotnet run -c Release --project src/AllocationLab -- json 100
$app = './src/AllocationLab/bin/Release/net10.0/AllocationLab.exe'
& $app csv 100
& $app json 100
& $app xml 100
& $app buffers 100
```

The arguments are `profile [rounds] [hold-seconds]`. Defaults are 100 rounds and zero hold. `READY` reports the checksum, bytes allocated on the workload thread, and elapsed workload time. A nonzero hold keeps the final batch reachable for dump collection.

## Read the investigation

| Article | What you can reproduce |
|---|---|
| [1. Four ways to allocate](docs/workloads.md) | Trace a CSV row from disk to a bar, compare two document models, and derive the buffer count and byte budget. |
| [2. Capturing allocations, stacks and heaps](docs/collection.md) | Run the supplied provider mask, capture individual objects, select stack-sampling profiles, and collect both dump formats. |
| [3. From a long frame to a call site](docs/analysis.md) | Replay with pvanalyze and Asynkron, inspect a retained buffer in SOS, compare AOT results, and choose a tool for a game. |

## Reproduce the results

Profiling recordings, process dumps, and generated reports are not included in this repository. Follow [Capturing allocations, stacks and heaps](docs/collection.md) and [From a long frame to a call site](docs/analysis.md) to generate and inspect them locally. The capture scripts use `traces/<runtime>/<profile>/<kind>/` for recordings and reports; paths in the articles are relative to the repository root unless they are links.
**For a .NET 10 CoreCLR game, start with pvanalyze for frame-time investigations.** It can isolate a marked frame, list events from the same interval and export the evidence as JSON. Use Asynkron for readable allocation-site trees and retained-heap reports. On the tested Native AOT build both readers lost the method and type names needed for attribution. [Measurements and trade-offs](docs/analysis.md)
