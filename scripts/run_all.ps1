<#
.SYNOPSIS
    Rebuilds the whole SQL pipeline from the raw CSVs, in order.

.DESCRIPTION
    00_setup -> 01_raw -> 02_quality -> 03_staging -> 04_warehouse -> 05_analytics -> 06_performance
    then the stretch goals: 07_security -> 08_scd2 -> 09_incremental -> 10_ml_features
    The order matters: rebuilding the warehouse drops the analytics views built on
    top of it (DROP ... CASCADE), so later phases must always run after it.
    (orchestration/definitions.py expresses the same order as a Dagster asset graph.)

.EXAMPLE
    .\scripts\run_all.ps1
    .\scripts\run_all.ps1 -SkipPerformance    # skip the benchmarks (~20 s)
    .\scripts\run_all.ps1 -CoreOnly           # phases 00-06 only, no stretch goals
#>
param([switch]$SkipPerformance, [switch]$CoreOnly)

$ErrorActionPreference = 'Stop'
$phases = '00_setup', '01_raw', '02_quality', '03_staging', '04_warehouse', '05_analytics', '06_performance'
if (-not $CoreOnly) { $phases += '07_security', '08_scd2', '09_incremental', '10_ml_features' }
if ($SkipPerformance) { $phases = $phases | Where-Object { $_ -ne '06_performance' } }

$total = [Diagnostics.Stopwatch]::StartNew()
foreach ($phase in $phases) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    & (Join-Path $PSScriptRoot 'run_sql.ps1') $phase | Out-Null
    Write-Host ("{0,-16} done in {1,6:N1} s" -f $phase, $sw.Elapsed.TotalSeconds)
}
Write-Host ("Pipeline rebuilt in {0:N1} s" -f $total.Elapsed.TotalSeconds) -ForegroundColor Green
