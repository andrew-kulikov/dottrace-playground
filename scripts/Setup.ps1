#requires -Version 7.3
$ErrorActionPreference = 'Stop'
Push-Location (Split-Path $PSScriptRoot)
try {
    dotnet tool restore
    if ($LASTEXITCODE) { throw 'Local tool restore failed' }
    # Asynkron starts these two commands by name during replay.
    $manifest = Get-Content dotnet-tools.json -Raw | ConvertFrom-Json
    foreach ($id in 'dotnet-trace','dotnet-gcdump') {
        dotnet tool install --tool-path artifacts/tool-bin $id --version $manifest.tools.$id.version
        if ($LASTEXITCODE) { throw "Failed to install $id" }
    }
    dotnet build -c Release
    if ($LASTEXITCODE) { throw 'Release build failed' }
} finally { Pop-Location }
