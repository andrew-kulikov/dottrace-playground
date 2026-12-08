#requires -Version 7.3
[CmdletBinding()]
param([string]$InputFolder = 'traces/coreclr')
$ErrorActionPreference = 'Stop'

function Write-Report([string]$File, [string[]]$Command) {
    Push-Location (Split-Path $File)
    try { $result = & dotnet @Command 2>&1 }
    finally { Pop-Location }
    if ($LASTEXITCODE -ne 0) { throw "$Command failed: $result" }
    $result | Set-Content -LiteralPath $File -Encoding utf8
    if ($File.EndsWith('.json')) {
        if (![string]::Join('', $result).Trim()) { throw "Empty JSON report: $File" }
        $null = Get-Content $File -Raw | ConvertFrom-Json
    }
    if ($Command[0] -eq 'asynkron-profiler' -and !($result -match '(CPU PROFILE|MEMORY PROFILE|HEAP SNAPSHOT):')) {
        throw "Asynkron did not render a report: $File"
    }
}

$previousPath = $env:PATH
Push-Location (Split-Path $PSScriptRoot)
try {
    $env:PATH = (Resolve-Path artifacts/tool-bin).Path + [IO.Path]::PathSeparator + $env:PATH
    $folder = (Resolve-Path $InputFolder).Path
    foreach ($f in Get-ChildItem $folder -Filter *.nettrace -File -Recurse) {
        $inputFile = $f.FullName
        $dir = $f.DirectoryName
        Write-Report "$dir/pv-info.txt" @('pvanalyze','info',$inputFile)
        Write-Report "$dir/pv-events.json" @('pvanalyze','events',$inputFile,'--list','--format','json')
        switch ($f.Directory.Name) {
            per-object {
                & "$PSScriptRoot/CheckObjects.ps1" -Trace $inputFile
                Write-Report "$dir/asynkron-memory.txt" @('asynkron-profiler','--memory','--input',$inputFile)
            }
            requested {
                Write-Report "$dir/pv-alloc.txt" @('pvanalyze','alloc',$inputFile)
                Write-Report "$dir/asynkron-memory.txt" @('asynkron-profiler','--memory','--input',$inputFile)
            }
            sampled {
                Write-Report "$dir/pv-alloc.json" @('pvanalyze','alloc',$inputFile,'--top','12','--format','json')
                Write-Report "$dir/pv-gc.json" @('pvanalyze','gcstats',$inputFile,'--timeline','--format','json')
                Write-Report "$dir/asynkron-memory.txt" @('asynkron-profiler','--memory','--input',$inputFile)
            }
            performance {
                Write-Report "$dir/pv-cpu.json" @('pvanalyze','cpustacks',$inputFile,'--top','12','--format','json')
                Write-Report "$dir/pv-timeline.json" @('pvanalyze','timeline',$inputFile,'--lanes','gc,cpu,jit,events','--buckets','32','--format','json')
                Write-Report "$dir/pv-rounds.json" @('pvanalyze','events',$inputFile,'--provider','AllocationLab-Work','--limit','200000','--format','json')
            }
            cpu {
                Write-Report "$dir/pv-cpu.json" @('pvanalyze','cpustacks',$inputFile,'--top','12','--format','json')
                Write-Report "$dir/asynkron-cpu.txt" @('asynkron-profiler','--cpu','--input',$inputFile)
            }
        }
        Write-Host "Analyzed $inputFile"
    }
    foreach ($f in Get-ChildItem $folder -Filter *.gcdump -File -Recurse) {
        Write-Report "$($f.DirectoryName)/asynkron-heap.txt" @('asynkron-profiler','--heap','--input',$f.FullName)
        Write-Report "$($f.DirectoryName)/gcdump-report.txt" @('dotnet-gcdump','report',$f.FullName)
    }
    foreach ($f in Get-ChildItem $folder -Filter *.dmp -File -Recurse) {
        # SOS can print "No CLR runtime found" even when the dump opens.
        & dotnet dotnet-dump analyze $f.FullName -c 'dumpheap -stat' -c exit *> "$($f.DirectoryName)/sos.txt"
        if ($LASTEXITCODE -and !(Select-String -Quiet 'No CLR runtime found' -Path "$($f.DirectoryName)/sos.txt")) {
            throw "SOS failed on $($f.FullName)"
        }
    }
} finally {
    $env:PATH = $previousPath
    Pop-Location
}
