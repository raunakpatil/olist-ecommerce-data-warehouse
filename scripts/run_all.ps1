<#
.SYNOPSIS
    Rebuilds the whole SQL pipeline from the raw CSVs, in order.

.DESCRIPTION
    00_setup -> 01_raw -> 02_quality -> 03_staging -> 04_warehouse -> 05_analytics -> 06_performance
    The order matters: rebuilding the warehouse drops the analytics views built on
    top of it (DROP ... CASCADE), so later phases must always run after it.

.EXAMPLE
    .\scripts\run_all.ps1
    .\scripts\run_all.ps1 -SkipPerformance    # skip the benchmarks (~20 s)
#>
param([switch]$SkipPerformance)

$ErrorActionPreference = 'Stop'
$phases = '00_setup', '01_raw', '02_quality', '03_staging', '04_warehouse', '05_analytics', '06_performance'
if ($SkipPerformance) { $phases = $phases | Where-Object { $_ -ne '06_performance' } }

$total = [Diagnostics.Stopwatch]::StartNew()
foreach ($phase in $phases) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    & (Join-Path $PSScriptRoot 'run_sql.ps1') $phase | Out-Null
    Write-Host ("{0,-16} done in {1,6:N1} s" -f $phase, $sw.Elapsed.TotalSeconds)
}
Write-Host ("Pipeline rebuilt in {0:N1} s" -f $total.Elapsed.TotalSeconds) -ForegroundColor Green
