# =============================================================================
# run-smoke-test.ps1 — 快速冒烟：五库各 1×load + 1×run（threads=10）
# =============================================================================
# 用于验证脚本链路与环境，不替代正式全量测试（请用 run-all.ps1）。
#
# 用法（在 database-test 目录下）：
#   .\scripts\run-smoke-test.ps1
# =============================================================================

[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

. "$PSScriptRoot\lib\load-env.ps1"
. "$PSScriptRoot\lib\YcsbCommon.ps1"
Import-DbTestEnv

# -----------------------------------------------------------------------------
# 进度展示：共 5 库 × 2 阶段（load + run）= 10 步
# -----------------------------------------------------------------------------
function Write-SmokeProgressHeader {
    param(
        [int]$TotalSteps,
        [string[]]$Databases
    )
    Write-Host ''
    Write-Host '========================================' -ForegroundColor Cyan
    Write-Host '冒烟测试计划' -ForegroundColor Cyan
    Write-Host "  数据库: $($Databases -join ' -> ')" -ForegroundColor Cyan
    Write-Host "  每库: 1×load + 1×run (threads=10, recordcount=1000)" -ForegroundColor Cyan
    Write-Host "  总步骤: $TotalSteps" -ForegroundColor Cyan
    Write-Host '========================================' -ForegroundColor Cyan
}

function Get-SmokeProgressBar {
    param(
        [int]$Current,
        [int]$Total,
        [int]$Width = 20
    )
    if ($Total -le 0) { return (' ' * $Width) }
    $filled = [math]::Min($Width, [math]::Floor($Width * $Current / $Total))
    $empty  = $Width - $filled
    return ('#' * $filled) + ('-' * $empty)
}

function Write-SmokeProgress {
    param(
        [int]$Step,
        [int]$TotalSteps,
        [string]$Database,
        [string]$Phase,
        [ValidateSet('start', 'done', 'fail')]
        [string]$Status = 'start',
        [TimeSpan]$StepElapsed = [TimeSpan]::Zero,
        [TimeSpan]$TotalElapsed
    )
    $pct   = [math]::Round(100 * $Step / $TotalSteps, 0)
    $bar   = Get-SmokeProgressBar -Current $Step -Total $TotalSteps
    $phaseLabel = if ($Phase -eq 'run') { 'run (threads=10)' } else { 'load' }
    $stepSec = $StepElapsed.TotalSeconds.ToString('0.0')

    switch ($Status) {
        'start' {
            Write-Host ''
            Write-Host "[$bar] 步骤 $Step/$TotalSteps ($pct%)" -ForegroundColor Yellow
            Write-Host "  -> $Database · $phaseLabel  开始  |  总用时 $($TotalElapsed.ToString('mm\:ss'))" -ForegroundColor Yellow
        }
        'done' {
            Write-Host "  [OK] $Database · $phaseLabel  完成 (${stepSec}s)" -ForegroundColor Green
        }
        'fail' {
            Write-Host "  [FAIL] $Database · $phaseLabel  失败 (${stepSec}s)" -ForegroundColor Red
        }
    }
}

Test-DbTestEnvironment | Out-Null

$order      = @('mysql', 'postgres', 'redis', 'sqlite', 'leveldb')
$totalSteps = $order.Count * 2
$currentStep = 0
$failed     = @()
$passed     = 0
$totalSw    = [System.Diagnostics.Stopwatch]::StartNew()

Write-SmokeProgressHeader -TotalSteps $totalSteps -Databases $order

foreach ($db in $order) {
    $loadScript = Join-Path $PSScriptRoot "$db\load.ps1"
    $runScript  = Join-Path $PSScriptRoot "$db\run.ps1"

    # --- load ---
    $currentStep++
    Write-SmokeProgress -Step $currentStep -TotalSteps $totalSteps -Database $db -Phase load `
        -Status start -TotalElapsed $totalSw.Elapsed
    $stepSw = [System.Diagnostics.Stopwatch]::StartNew()

    & $loadScript -SmokeTest
    $stepSw.Stop()

    if ($LASTEXITCODE -ne 0) {
        Write-SmokeProgress -Step $currentStep -TotalSteps $totalSteps -Database $db -Phase load `
            -Status fail -StepElapsed $stepSw.Elapsed -TotalElapsed $totalSw.Elapsed
        $failed += "$db load"
        Write-Host "  跳过后续 run 阶段。" -ForegroundColor Yellow
        continue
    }

    Write-SmokeProgress -Step $currentStep -TotalSteps $totalSteps -Database $db -Phase load `
        -Status done -StepElapsed $stepSw.Elapsed -TotalElapsed $totalSw.Elapsed
    $passed++

    # --- run ---
    $currentStep++
    Write-SmokeProgress -Step $currentStep -TotalSteps $totalSteps -Database $db -Phase run `
        -Status start -TotalElapsed $totalSw.Elapsed
    $stepSw = [System.Diagnostics.Stopwatch]::StartNew()

    & $runScript -Threads 10 -SmokeTest
    $stepSw.Stop()

    if ($LASTEXITCODE -ne 0) {
        Write-SmokeProgress -Step $currentStep -TotalSteps $totalSteps -Database $db -Phase run `
            -Status fail -StepElapsed $stepSw.Elapsed -TotalElapsed $totalSw.Elapsed
        $failed += "$db run"
        continue
    }

    Write-SmokeProgress -Step $currentStep -TotalSteps $totalSteps -Database $db -Phase run `
        -Status done -StepElapsed $stepSw.Elapsed -TotalElapsed $totalSw.Elapsed
    $passed++
}

$totalSw.Stop()
$finalBar = Get-SmokeProgressBar -Current $totalSteps -Total $totalSteps

Write-Host ''
Write-Host '========================================' -ForegroundColor Cyan
Write-Host "[$finalBar] 冒烟测试结束" -ForegroundColor Cyan
Write-Host "  通过: $passed/$totalSteps  |  失败: $($failed.Count)  |  总用时 $($totalSw.Elapsed.ToString('mm\:ss'))" -ForegroundColor Cyan
Write-Host '========================================' -ForegroundColor Cyan

if ($failed.Count -gt 0) {
    Write-Host '失败项:' -ForegroundColor Red
    $failed | ForEach-Object { Write-Host "  - $_" -ForegroundColor Red }
    Write-Error "冒烟失败: $($failed -join ', ')"
    exit 1
}

Write-Host '[OK] 五库冒烟测试全部通过。' -ForegroundColor Green
exit 0
