# =============================================================================
# mysql/run.ps1 — MySQL YCSB run 阶段
# =============================================================================
# 依据：docs/test-plan.md TC-M01~M04（Workload A）、TC-M-B / TC-M-F
#
# 用法：
#   .\scripts\mysql\run.ps1 -Threads 10
#   .\scripts\mysql\run.ps1 -Threads 50 -Workload b
#   .\scripts\mysql\run.ps1 -Threads 10 -SmokeTest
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

$result = Invoke-DbYcsbRun -Database mysql -Threads $Threads -Workload $Workload `
    -SmokeTest:$SmokeTest -SkipEnvCheck:$SkipEnvCheck `
    -RecordCount $RecordCount -OperationCount $OperationCount -CaseId $CaseId

if (-not (Test-YcsbResultSuccess -Result $result -Phase run)) {
    Write-Error "MySQL run 未通过，请查看: $($result.ResultFile)"
    exit 1
}

exit 0
