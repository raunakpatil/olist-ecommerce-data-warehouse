<#
.SYNOPSIS
    Runs the Dagster CLI for this project's orchestration (orchestration/definitions.py).

.EXAMPLE
    .\scripts\run_dagster.ps1 dev                                   # UI at http://localhost:3000
    .\scripts\run_dagster.ps1 job execute -j full_refresh           # whole pipeline, headless
    .\scripts\run_dagster.ps1 asset materialize --select dashboard  # one asset
#>
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$dagster = Join-Path $root '.venv\Scripts\dagster.exe'
if (-not (Test-Path $dagster)) {
    throw "Dagster not found. Run: .\.venv\Scripts\pip install -r orchestration\requirements.txt"
}

# Run history and logs live in a local, git-ignored folder
$env:DAGSTER_HOME = Join-Path $root 'orchestration\.dagster_home'
New-Item -ItemType Directory -Force $env:DAGSTER_HOME | Out-Null

$definitions = Join-Path $root 'orchestration\definitions.py'
# Dagster logs and warnings go to stderr; in Windows PowerShell 5.1 'Stop' would
# turn them into fatal errors. Success is judged by the exit code instead.
$ErrorActionPreference = 'Continue'
Push-Location $root
try {
    if ($args.Count -ge 1 -and $args[0] -eq 'dev') {
        & $dagster dev -f $definitions @($args | Select-Object -Skip 1)
    }
    else {
        & $dagster @args -f $definitions
    }
    exit $LASTEXITCODE
}
finally {
    Pop-Location
}
