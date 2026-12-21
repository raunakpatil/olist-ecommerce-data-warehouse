<#
.SYNOPSIS
  Runs every .sql file in a phase folder (sql/<Folder>) in name order,
  inside the olist_pg container. Stops at the first error.

.EXAMPLE
  .\scripts\run_sql.ps1 00_setup
  .\scripts\run_sql.ps1 01_raw
#>
param(
    [Parameter(Mandatory = $true)]
    [string]$Folder
)

# Not 'Stop': psql prints harmless NOTICEs to stderr, which Windows PowerShell
# would treat as fatal errors. We rely on psql's exit code instead.
$ErrorActionPreference = 'Continue'
$root = Split-Path -Parent $PSScriptRoot
$dir  = Join-Path $root "sql\$Folder"

if (-not (Test-Path $dir)) { throw "Folder not found: $dir" }

$files = Get-ChildItem $dir -Filter '*.sql' | Sort-Object Name
if (-not $files) { throw "No .sql files in $dir" }

foreach ($f in $files) {
    Write-Host "`n=== $Folder/$($f.Name) ===" -ForegroundColor Cyan
    # ON_ERROR_STOP makes psql exit non-zero on the first SQL error
    docker exec olist_pg psql -U olist -d olist_dw -v ON_ERROR_STOP=1 -f "/sql/$Folder/$($f.Name)"
    if ($LASTEXITCODE -ne 0) { throw "Failed in $($f.Name)" }
}

Write-Host "`nAll scripts in $Folder ran successfully." -ForegroundColor Green
