#requires -Version 7.3
param([Parameter(Mandatory)][string]$Trace)
$ErrorActionPreference = 'Stop'
$dir = Split-Path $Trace
$events = dotnet pvanalyze events $Trace --provider AllocationLab-Objects --limit 1000000 --format json | ConvertFrom-Json
if ($LASTEXITCODE -or !$events.Count) { throw 'No allocation events' }
$ordinals = [Collections.Generic.HashSet[long]]::new()
$largeBuffers = 0
foreach ($e in $events) {
    if ($e.message -notmatch 'Size=(\d+), Ordinal=(\d+)$') { throw "Unknown allocation payload: $($e.message)" }
    if ([long]$Matches[1] -eq 98328) { $largeBuffers++ }
    if (!$ordinals.Add([long]$Matches[2])) { throw 'Duplicate allocation ordinal' }
}
$range = $ordinals | Measure-Object -Minimum -Maximum
if ($range.Maximum - $range.Minimum + 1 -ne $events.Count) { throw 'Missing allocation callbacks within the recorded range' }
$markers = dotnet pvanalyze events $Trace --provider AllocationLab-Work --limit 10000 --format json | ConvertFrom-Json
$expectedRounds = if ((Split-Path $Trace -Leaf) -like 'buffers-*') { 128 } else { 8 }
if ($markers.Count -ne 2 * $expectedRounds) { throw 'Incomplete workload markers' }
for ($i = 0; $i -lt $expectedRounds; $i++) {
    $start = $markers[2 * $i]
    $stop = $markers[2 * $i + 1]
    if ($start.eventName -ne 'Round/Start' -or $stop.eventName -ne 'Round/Stop' -or
        $start.message -ne "round=$i" -or $stop.message -ne $start.message -or $start.threadId -ne $stop.threadId) {
        throw "Invalid marker pair for round $i"
    }
}
if ($expectedRounds -eq 128 -and $largeBuffers -ne 16 * $expectedRounds) { throw "Expected 2048 buffer allocations, found $largeBuffers" }
[ordered]@{
    capturedObjects = $events.Count
    firstOrdinal = [long]$range.Minimum
    lastOrdinal = [long]$range.Maximum
    objectsOf98328Bytes = $largeBuffers
    roundMarkers = $markers.Count
    profilerShutdown = (Get-Content "$dir/profiler.log" -Raw).Trim()
} | ConvertTo-Json | Set-Content "$dir/coverage.json"
