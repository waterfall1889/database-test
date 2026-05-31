# =============================================================================
# redis/run.ps1 — Redis YCSB run 阶段（TC-R01~R04 等）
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

$result = Invoke-DbYcsbRun -Database redis -Threads $Threads -Workload $Workload `
    -SmokeTest:$SmokeTest -SkipEnvCheck:$SkipEnvCheck `
    -RecordCount $RecordCount -OperationCount $OperationCount -CaseId $CaseId

if (-not (Test-YcsbResultSuccess -Result $result -Phase run)) {
    Write-Error "Redis run 未通过: $($result.ResultFile)"
    exit 1
}
exit 0
