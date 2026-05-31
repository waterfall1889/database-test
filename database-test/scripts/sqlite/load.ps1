# =============================================================================
# sqlite/load.ps1 — SQLite YCSB load（TC-S00，binding=jdbc + SQLite JDBC）
# =============================================================================

[CmdletBinding()]
param(
    [switch]$SmokeTest,
    [switch]$SkipEnvCheck,
    [switch]$SkipReset,
    [int]$RecordCount = 0,
    [string]$CaseId
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\lib\YcsbCommon.ps1"

$counts = Get-YcsbCounts -SmokeTest:$SmokeTest -RecordCount $RecordCount
$result = Invoke-DbYcsbLoad -Database sqlite -SmokeTest:$SmokeTest -SkipEnvCheck:$SkipEnvCheck -SkipReset:$SkipReset -RecordCount $RecordCount -CaseId $CaseId

if (-not (Test-YcsbResultSuccess -Result $result -Phase load -ExpectedRecordCount $counts.RecordCount)) {
    Write-Error "SQLite load 未通过: $($result.ResultFile)"
    exit 1
}
exit 0
