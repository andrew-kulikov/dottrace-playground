#requires -Version 7.3
[CmdletBinding()]
param(
    [ValidateSet('csv','json','xml','buffers')][string[]]$Profile = @('csv','json','xml','buffers'),
    [ValidateSet('requested','sampled','performance','cpu','dumps','full','per-object')][string[]]$Kind = @('requested','sampled','performance','cpu','dumps'),
    [string]$Executable = 'src/AllocationLab/bin/Release/net10.0/AllocationLab.exe',
    [string]$Output = ('traces/run-' + (Get-Date -Format yyyyMMdd-HHmmss)),
    [string]$DotMemory
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
Push-Location $root
try {
    $app = (Resolve-Path $Executable).Path
    foreach ($name in $Profile) {
        foreach ($mode in $Kind) {
            $dir = [IO.Path]::GetFullPath((Join-Path $Output "$name/$mode"), $PWD.Path)
            if (Test-Path $dir) { throw "Capture folder already exists: $dir" }
            $null = New-Item -ItemType Directory -Path $dir -Force
            $stem = Join-Path $dir "$name-$mode"
            if ($mode -eq 'dumps') {
                $child = Start-Process $app -ArgumentList $name,100,120 -PassThru -WindowStyle Hidden -RedirectStandardOutput "$stem.app.txt"
                try {
                    $deadline = (Get-Date).AddSeconds(30)
                    while (!(Select-String -Quiet '^READY ' -Path "$stem.app.txt")) {
                        if ($child.HasExited -or (Get-Date) -gt $deadline) { throw 'Workload failed to reach READY' }
                        Start-Sleep -Milliseconds 100
                    }
                    & dotnet dotnet-gcdump collect -p $child.Id -t 25 -o "$stem.gcdump" *> "$stem.gcdump.log"
                    if ($LASTEXITCODE -ne 0) { throw "Heap graph capture failed: $stem.gcdump.log" }
                    & dotnet dotnet-dump collect -p $child.Id --type Heap -o "$stem.dmp" *> "$stem.dump.log"
                    if ($LASTEXITCODE -ne 0) { throw "Process dump failed: $stem.dump.log" }
                } finally {
                    # End the attach window early once both collectors have detached.
                    if (!$child.HasExited) { $child.Kill(); $child.WaitForExit() }
                }
            } elseif ($mode -eq 'per-object') {
                & "$PSScriptRoot/CollectObjects.ps1" -Executable $app -Profile $name -Directory $dir
            } elseif ($mode -eq 'full') {
                if (!$DotMemory) { throw 'Supply -DotMemory with the path to dotMemory.exe' }
                & $DotMemory start --timeout=90s --collect-alloc --trigger-timer=1s --trigger-max-snapshots=1 "--save-to-file=$stem.dmw" $app $name 64 4 *> "$stem.log"
                if ($LASTEXITCODE -ne 0 -or !(Test-Path "$stem.dmw") -or !(Select-String 'WORKSPACE SAVED' "$stem.log" -Quiet)) {
                    throw "Full allocation capture failed: $stem.log"
                }
            } else {
                $rounds = 128
                $options = switch ($mode) {
                    requested { '--providers','Microsoft-Windows-DotNETRuntime:0x80000000000:5','--clrevents','gc+stack' }
                    sampled { '--profile','gc-verbose' }
                    cpu {
                        $rounds = 1600
                        '--profile','dotnet-sampled-thread-time'
                    }
                    performance {
                        $rounds = 1600
                        '--profile','dotnet-common,dotnet-sampled-thread-time','--providers','AllocationLab-Work:0xFFFFFFFFFFFFFFFF:4'
                    }
                }
                & dotnet dotnet-trace collect @options --show-child-io -o "$stem.nettrace" -- $app $name $rounds *> "$stem.log"
                if ($LASTEXITCODE -ne 0 -or !(Test-Path "$stem.nettrace")) { throw "Trace failed: $stem.log" }
            }
            Write-Host "Captured $dir"
        }
    }
} finally { Pop-Location }
