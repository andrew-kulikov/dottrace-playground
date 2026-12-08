#requires -Version 7.4
param(
    [Parameter(Mandatory)][string]$Executable,
    [Parameter(Mandatory)][ValidateSet('csv','json','xml','buffers')][string]$Profile,
    [Parameter(Mandatory)][string]$Directory
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$settings = @{
    CORECLR_ENABLE_PROFILING = '1'
    CORECLR_PROFILER = '{4F73F80F-26AF-46F3-91B0-D591DF83F757}'
    CORECLR_PROFILER_PATH = (Resolve-Path "$root/artifacts/allocation-profiler/AllocationEvents.dll").Path
    DOTNET_DefaultDiagnosticPortSuspend = '1'
}
$rounds = if ($Profile -eq 'buffers') { 128 } else { 8 }
$file = "$Directory/$Profile-per-object.nettrace"
if (Test-Path $file) { throw "Trace already exists: $file" }
$p = Start-Process $Executable -ArgumentList $Profile,$rounds -Environment $settings -WindowStyle Hidden -PassThru -RedirectStandardOutput "$Directory/app.log" -RedirectStandardError "$Directory/profiler.log"
try {
    dotnet dotnet-trace collect -p $p.Id --providers 'AllocationLab-Objects:1:4,AllocationLab-Work:0xFFFFFFFFFFFFFFFF:4' -o $file *> "$Directory/collect.log"
    if ($LASTEXITCODE -or !$p.WaitForExit(10000) -or $p.ExitCode -ne 0) { throw "Per-object capture failed: $file" }
    if (!(Select-String '^allocationCallbacks=\d+ writeOrSizeErrors=0$' "$Directory/profiler.log" -Quiet)) {
        throw 'Missing profiler shutdown counters or failed allocation writes'
    }
} finally {
    if (!$p.HasExited) { $p.Kill(); $p.WaitForExit() }
}
