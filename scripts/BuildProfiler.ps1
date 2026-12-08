#requires -Version 7.3
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$vswhere = "${env:ProgramFiles(x86)}/Microsoft Visual Studio/Installer/vswhere.exe"
$vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (!$vs) { throw 'Install Visual Studio Desktop development with C++ (x64)' }
$frameworkHeaders = "${env:ProgramFiles(x86)}/Windows Kits/NETFXSDK/4.8/Include/um"
if (!(Test-Path "$frameworkHeaders/cor.h")) { throw 'Install the .NET Framework 4.8 SDK component in Visual Studio Installer' }
& "$vs/Common7/Tools/Launch-VsDevShell.ps1" -Arch amd64 -HostArch amd64 -SkipAutomaticLocation
$out = New-Item -ItemType Directory -Force "$root/artifacts/allocation-profiler"
Push-Location $out.FullName
try {
    if (!(Test-Path corprof.h)) {
        Invoke-WebRequest https://raw.githubusercontent.com/dotnet/runtime/v10.0.0/src/coreclr/pal/prebuilt/inc/corprof.h -OutFile corprof.h
    }
    if ((Get-FileHash corprof.h).Hash -ne '6892E8F1C8492290D19CD9C9B3F73D840F02B05CDCEE8BA344AB3614AD66406A') {
        throw 'Unexpected .NET 10 corprof.h checksum'
    }
    & cl.exe /nologo /O2 /EHsc /std:c++17 /LD /I. "/I$frameworkHeaders" "$root/tools/AllocationEvents/Profiler.cpp" /link runtimeobject.lib /export:DllGetClassObject,PRIVATE /out:AllocationEvents.dll
    if ($LASTEXITCODE) { throw 'Profiler build failed' }
} finally { Pop-Location }
