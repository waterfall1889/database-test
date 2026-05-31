# =============================================================================
# run-all.ps1 — 按测试计划 §5.4 / §7 顺序执行全部用例
# =============================================================================
# 顺序：MySQL → PostgreSQL → Redis → SQLite → LevelDB
# 每库：1×load + Workload A (threads 1/10/50/100) + Workload B/F (threads 50)
#
# 用法：
#   .\scripts\run-all.ps1 -SmokeTest          # 冒烟（1000 条，threads 仅 1/10）
#   .\scripts\run-all.ps1                     # 正式全量（耗时长）
#   .\scripts\run-all.ps1 -Database mysql     # 仅跑 MySQL 全部用例
# =============================================================================

[CmdletBinding()]
param(
    [ValidateSet('mysql', 'postgres', 'redis', 'sqlite', 'leveldb', 'all')]
    [string]$Database = 'all',
    [switch]$SmokeTest,
    [switch]$SkipEnvCheck
)

$ErrorActionPreference = 'Stop'

. "$PSScriptRoot\lib\load-env.ps1"
. "$PSScriptRoot\lib\YcsbCommon.ps1"
Import-DbTestEnv

if (-not $SkipEnvCheck) {
    Test-DbTestEnvironment | Out-Null
}

# 冒烟模式减少并发档位以缩短时间
$threadSets = if ($SmokeTest) { @(1, 10) } else { @(1, 10, 50, 100) }

$order = @('mysql', 'postgres', 'redis', 'sqlite', 'leveldb')
if ($Database -ne 'all') {
    $order = @($Database)
}

$failed = @()
$passed = 0

foreach ($db in $order) {
    Write-Host "`n########## 开始: $db ##########" -ForegroundColor Magenta

    $loadScript = Join-Path $PSScriptRoot "$db\load.ps1"
    $runScript  = Join-Path $PSScriptRoot "$db\run.ps1"

    # --- load ---
    try {
        & $loadScript -SmokeTest:$SmokeTest -SkipEnvCheck
        if ($LASTEXITCODE -ne 0) { throw "load 失败 exit=$LASTEXITCODE" }
        $passed++
    }
    catch {
        $failed += "$db load: $_"
        Write-Host "[SKIP] $db 后续 run 因 load 失败而跳过" -ForegroundColor Yellow
        continue
    }

    # --- Workload A：并发扩展 ---
    foreach ($t in $threadSets) {
        try {
            & $runScript -Threads $t -Workload a -SmokeTest:$SmokeTest -SkipEnvCheck
            if ($LASTEXITCODE -ne 0) { throw "run A t=$t exit=$LASTEXITCODE" }
            $passed++
        }
        catch {
            $failed += "$db run A threads=$t : $_"
        }
    }

    # --- Workload B / F（threads=50；冒烟时用 10）---
    $bfThreads = if ($SmokeTest) { 10 } else { 50 }
    foreach ($wl in @('b', 'f')) {
        try {
            & $runScript -Threads $bfThreads -Workload $wl -SmokeTest:$SmokeTest -SkipEnvCheck
            if ($LASTEXITCODE -ne 0) { throw "run $wl exit=$LASTEXITCODE" }
            $passed++
        }
        catch {
            $failed += "$db run $wl : $_"
        }
    }
}

Write-Host "`n========================================" -ForegroundColor Cyan
Write-Host "完成: 通过步骤 $passed" -ForegroundColor Green
if ($failed.Count -gt 0) {
    Write-Host "失败 $($failed.Count):" -ForegroundColor Red
    $failed | ForEach-Object { Write-Host "  - $_" -ForegroundColor Red }
    exit 1
}

Write-Host '全部用例执行成功。' -ForegroundColor Green
exit 0
