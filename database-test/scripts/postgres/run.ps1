# =============================================================================
# postgres/run.ps1 — PostgreSQL YCSB run 阶段（TC-P01~P04 等）
# =============================================================================

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [int]$Threads,
    [ValidateSet('a', 'b', 'f')]
    [string]$Workload = 'a',
    [switch]$SmokeTest,
    [switch]$SkipEnvCheck,
    [int]$RecordCount = 0,
    [int]$OperationCount = 0,
    [string]$CaseId
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\lib\YcsbCommon.ps1"

$result = Invoke-DbYcsbRun -Database postgres -Threads $Threads -Workload $Workload `
    -SmokeTest:$SmokeTest -SkipEnvCheck:$SkipEnvCheck `
    -RecordCount $RecordCount -OperationCount $OperationCount -CaseId $CaseId

if (-not (Test-YcsbResultSuccess -Result $result -Phase run)) {
    Write-Error "PostgreSQL run 未通过: $($result.ResultFile)"
    exit 1
}
exit 0
