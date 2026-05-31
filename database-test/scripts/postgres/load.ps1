# =============================================================================
# postgres/load.ps1 — PostgreSQL YCSB load 阶段（TC-P00）
# =============================================================================

[CmdletBinding()]
param(
    [switch]$SmokeTest,
    [switch]$SkipEnvCheck,
    [int]$RecordCount = 0,
    [string]$CaseId
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\lib\YcsbCommon.ps1"

$counts = Get-YcsbCounts -SmokeTest:$SmokeTest -RecordCount $RecordCount
$result = Invoke-DbYcsbLoad -Database postgres -SmokeTest:$SmokeTest `
    -SkipEnvCheck:$SkipEnvCheck -RecordCount $RecordCount -CaseId $CaseId

if (-not (Test-YcsbResultSuccess -Result $result -Phase load -ExpectedRecordCount $counts.RecordCount)) {
    Write-Error "PostgreSQL load 未通过: $($result.ResultFile)"
    exit 1
}
exit 0
