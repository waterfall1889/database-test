# =============================================================================
# mysql/load.ps1 — MySQL YCSB load 阶段
# =============================================================================
# 依据：docs/test-plan.md TC-M00
# 流程：环境检查 → init-table.sql 建表 → YCSB load jdbc
#
# 用法：
#   .\scripts\mysql\load.ps1              # 正式：recordcount=100000
#   .\scripts\mysql\load.ps1 -SmokeTest   # 冒烟：recordcount=1000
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
$result = Invoke-DbYcsbLoad -Database mysql -SmokeTest:$SmokeTest `
    -SkipEnvCheck:$SkipEnvCheck -RecordCount $RecordCount -CaseId $CaseId

if (-not (Test-YcsbResultSuccess -Result $result -Phase load -ExpectedRecordCount $counts.RecordCount)) {
    Write-Error "MySQL load 未通过，请查看: $($result.ResultFile)"
    exit 1
}

exit 0
