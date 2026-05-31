# =============================================================================
# leveldb/run.ps1 — LevelDB 等价场景 run（TC-L01~L04 等，binding=rocksdb）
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

$result = Invoke-DbYcsbRun -Database leveldb -Threads $Threads -Workload $Workload `
    -SmokeTest:$SmokeTest -SkipEnvCheck:$SkipEnvCheck `
    -RecordCount $RecordCount -OperationCount $OperationCount -CaseId $CaseId

if (-not (Test-YcsbResultSuccess -Result $result -Phase run)) {
    Write-Error "LevelDB/RocksDB run 未通过: $($result.ResultFile)"
    exit 1
}
exit 0
