# =============================================================================
# redis/load.ps1 — Redis YCSB load 阶段（TC-R00）
# =============================================================================
# 注意：Redis maxmemory=512mb，正式 10 万条可能触发 evict；失败时可 -SmokeTest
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
$result = Invoke-DbYcsbLoad -Database redis -SmokeTest:$SmokeTest `
    -SkipEnvCheck:$SkipEnvCheck -RecordCount $RecordCount -CaseId $CaseId

if (-not (Test-YcsbResultSuccess -Result $result -Phase load -ExpectedRecordCount $counts.RecordCount)) {
    Write-Error "Redis load 未通过: $($result.ResultFile)"
    exit 1
}
exit 0
