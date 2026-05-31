# =============================================================================
# leveldb/load.ps1 — LevelDB 等价场景 load（TC-L00，binding=rocksdb）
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
$result = Invoke-DbYcsbLoad -Database leveldb -SmokeTest:$SmokeTest -SkipEnvCheck:$SkipEnvCheck -SkipReset:$SkipReset -RecordCount $RecordCount -CaseId $CaseId

if (-not (Test-YcsbResultSuccess -Result $result -Phase load -ExpectedRecordCount $counts.RecordCount)) {
    Write-Error "LevelDB/RocksDB load 未通过: $($result.ResultFile)"
    exit 1
}
exit 0
