<#
.SYNOPSIS
    Runs dbt for this project, with connection settings taken from .env.

.EXAMPLE
    .\scripts\run_dbt.ps1 deps
    .\scripts\run_dbt.ps1 build
    .\scripts\run_dbt.ps1 docs generate
#>
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent

# Load POSTGRES_USER / POSTGRES_PASSWORD / POSTGRES_DB from .env (never committed)
Get-Content (Join-Path $root '.env') | ForEach-Object {
    if ($_ -match '^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)\s*$') {
        Set-Item -Path "env:$($Matches[1])" -Value $Matches[2]
    }
}

$dbt = Join-Path $root '.venv\Scripts\dbt.exe'
if (-not (Test-Path $dbt)) {
    throw "dbt not found. Run: python -m venv .venv; .\.venv\Scripts\pip install -r dbt\requirements.txt"
}

$env:DBT_PROFILES_DIR = Join-Path $root 'dbt'
Push-Location (Join-Path $root 'dbt')
try {
    & $dbt @args
    exit $LASTEXITCODE
}
finally {
    Pop-Location
}
