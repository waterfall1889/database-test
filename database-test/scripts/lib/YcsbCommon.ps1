# =============================================================================
# YcsbCommon.ps1 — YCSB 压测脚本公共库
# =============================================================================
# 依据：docs/test-plan.md
# 职责：
#   1. 定位 database-test 项目根目录
#   2. 检查 Docker / 数据库容器健康状态
#   3. 封装 docker compose --profile tools run ycsb 调用
#   4. 各库前置准备（JDBC 建表、SQLite/LevelDB 清数据）
#   5. 结果输出到 results/ 目录
#
# 用法：
#   . "$PSScriptRoot\..\lib\load-env.ps1"
#   . "$PSScriptRoot\..\lib\YcsbCommon.ps1"
#   Import-DbTestEnv
#   Invoke-DbYcsbLoad -Database mysql -SmokeTest
# =============================================================================

#Requires -Version 5.1

# -----------------------------------------------------------------------------
# 各数据库元数据：binding、密码环境变量、用例前缀、前置脚本等
# -----------------------------------------------------------------------------
$Script:DatabaseProfiles = @{
    mysql = @{
        Prefix         = 'M'           # 用例 ID 前缀：TC-M01
        Binding        = 'jdbc'        # YCSB -db 参数
        PropertiesFile = 'scripts/mysql/ycsb.properties'
        PasswordEnv    = 'MYSQL_PASSWORD'
        PasswordProp   = 'db.passwd'   # JDBC 密码属性名
        ContainerName  = 'dbtest-mysql'
        ComposeService = 'mysql'
        NeedsInitTable = $true
        InitSqlPath    = 'scripts/mysql/init-table.sql'
    }
    postgres = @{
        Prefix         = 'P'
        Binding        = 'jdbc'
        PropertiesFile = 'scripts/postgres/ycsb.properties'
        PasswordEnv    = 'POSTGRES_PASSWORD'
        PasswordProp   = 'db.passwd'
        ContainerName  = 'dbtest-postgres'
        ComposeService = 'postgres'
        NeedsInitTable = $true
        InitSqlPath    = 'scripts/postgres/init-table.sql'
    }
    redis = @{
        Prefix         = 'R'
        Binding        = 'redis'
        PropertiesFile = 'scripts/redis/ycsb.properties'
        PasswordEnv    = 'REDIS_PASSWORD'
        PasswordProp   = 'redis.password'
        ContainerName  = 'dbtest-redis'
        ComposeService = 'redis'
        NeedsInitTable = $false
    }
    sqlite = @{
        Prefix         = 'S'
        Binding        = 'jdbc'        # 官方无 sqlite binding，使用 JDBC + SQLite 驱动
        PropertiesFile = 'scripts/sqlite/ycsb.properties'
        PasswordEnv    = $null
        PasswordProp   = $null
        ContainerName  = 'dbtest-sqlite-data'
        ComposeService = 'sqlite-data'
        NeedsReset     = $true
        NeedsInitTable = $true
        InitSqlPath    = 'scripts/sqlite/init-table.sql'
    }
    leveldb = @{
        Prefix         = 'L'
        Binding        = 'rocksdb'     # 官方无 leveldb binding，使用 RocksDB 等价测试
        PropertiesFile = 'scripts/leveldb/ycsb.properties'
        PasswordEnv    = $null
        PasswordProp   = $null
        ContainerName  = 'dbtest-leveldb-data'
        ComposeService = 'leveldb-data'
        NeedsReset     = $true
    }
}

# 测试计划 §3.3 默认基准参数
$Script:DefaultRecordCount    = 100000
$Script:DefaultOperationCount = 100000
$Script:SmokeRecordCount        = 1000    # 冒烟测试用小数据集，加快验证
$Script:SmokeOperationCount     = 1000

# Workload 字母 → 容器内文件名
$Script:WorkloadFiles = @{
    a = 'workloads/workloada'
    b = 'workloads/workloadb'
    f = 'workloads/workloadf'
}

# threads → 用例序号（Workload A 并发扩展曲线）
$Script:ThreadsToCaseSuffix = @{
    1   = '01'
    10  = '02'
    50  = '03'
    100 = '04'
}

function Get-DbTestProjectRoot {
    <#
    .SYNOPSIS
        返回 database-test 项目根目录（含 docker-compose.yml 的目录）。
    #>
    # scripts/lib/YcsbCommon.ps1 → 上两级即为 database-test
    return (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
}

function Get-YcsbCounts {
    <#
    .SYNOPSIS
        根据是否冒烟测试返回 recordcount / operationcount。
    #>
    param(
        [switch]$SmokeTest,
        [int]$RecordCount = 0,
        [int]$OperationCount = 0
    )

    if ($RecordCount -gt 0) {
        $rc = $RecordCount
    }
    elseif ($SmokeTest) {
        $rc = $Script:SmokeRecordCount
    }
    else {
        $rc = $Script:DefaultRecordCount
    }

    if ($OperationCount -gt 0) {
        $oc = $OperationCount
    }
    elseif ($SmokeTest) {
        $oc = $Script:SmokeOperationCount
    }
    else {
        $oc = $Script:DefaultOperationCount
    }

    return @{ RecordCount = $rc; OperationCount = $oc }
}

function Test-DbTestEnvironment {
    <#
    .SYNOPSIS
        检查 Docker 可用且五个数据库相关容器均为 healthy。
    .OUTPUTS
        $true 表示可继续压测；失败时抛出异常。
    #>
    [CmdletBinding()]
    param(
        [string]$ProjectRoot = (Get-DbTestProjectRoot)
    )

    Push-Location $ProjectRoot
    try {
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        $null = docker compose version 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "docker compose unavailable. Start Docker Desktop first."
        }

        $requiredContainers = @(
            'dbtest-mysql'
            'dbtest-postgres'
            'dbtest-redis'
            'dbtest-sqlite-data'
            'dbtest-leveldb-data'
        )

        $failed = @()
        foreach ($name in $requiredContainers) {
            $health = docker inspect --format='{{.State.Health.Status}}' $name 2>$null
            if ($LASTEXITCODE -ne 0 -or $health -ne 'healthy') {
                $failed += "$name (status=$health)"
            }
        }
        $ErrorActionPreference = $prevEap

        if ($failed.Count -gt 0) {
            throw "以下容器未 healthy，请先执行 docker compose up -d：`n  - $($failed -join "`n  - ")"
        }

        Write-Host '[OK] Docker 环境检查通过，全部数据库容器 healthy。' -ForegroundColor Green
        return $true
    }
    finally {
        Pop-Location
    }
}

function Initialize-DbTestTable {
    <#
    .SYNOPSIS
        对 MySQL / PostgreSQL 执行 init-table.sql，创建 YCSB usertable。
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateSet('mysql', 'postgres', 'sqlite')]
        [string]$Database,
        [string]$ProjectRoot = (Get-DbTestProjectRoot)
    )

    $profile = $Script:DatabaseProfiles[$Database]
    $sqlPath = Join-Path $ProjectRoot $profile.InitSqlPath

    if (-not (Test-Path -LiteralPath $sqlPath)) {
        throw "建表 SQL 不存在: $sqlPath"
    }

    $sql = Get-Content -LiteralPath $sqlPath -Raw -Encoding UTF8

    switch ($Database) {
        'mysql' {
            $pwd = $env:MYSQL_PASSWORD
            if (-not $pwd) { throw '环境变量 MYSQL_PASSWORD 未设置，请先 Import-DbTestEnv。' }
            $prevEap = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'
            $sql | docker exec -i dbtest-mysql mysql -uycsb "-p$pwd" ycsb_test 2>&1 | Out-Null
            $ErrorActionPreference = $prevEap
        }
        'postgres' {
            $pwd = $env:POSTGRES_PASSWORD
            if (-not $pwd) { throw '环境变量 POSTGRES_PASSWORD 未设置。' }
            $prevEap = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'
            $sql | docker exec -i -e "PGPASSWORD=$pwd" dbtest-postgres psql -U ycsb -d ycsb_test 2>&1 | Out-Null
            $ErrorActionPreference = $prevEap
        }
        'sqlite' {
            # 通过 alpine + sqlite3 在命名卷上执行 DDL（无独立 SQLite 服务容器）
            Import-DbTestEnv -ErrorAction SilentlyContinue | Out-Null
            $projectName = if ($env:COMPOSE_PROJECT_NAME) { $env:COMPOSE_PROJECT_NAME } else { 'db-perf-test' }
            $volume = "${projectName}_sqlite_data"
            $prevEap = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'
            $sql | docker run --rm -i -v "${volume}:/data/sqlite" alpine:3.19 `
                sh -c 'apk add --no-cache sqlite >/dev/null 2>&1 && sqlite3 /data/sqlite/ycsb_test.db' 2>&1 | Out-Null
            $ErrorActionPreference = $prevEap
        }
    }

    if ($LASTEXITCODE -ne 0) {
        throw "${Database} 建表失败，退出码: $LASTEXITCODE"
    }

    Write-Host "[OK] ${Database} usertable 已就绪。" -ForegroundColor Green
}

function Reset-DbTestEmbeddedData {
    <#
    .SYNOPSIS
        清空 SQLite 库文件或 LevelDB/RocksDB 数据目录，保证 load 从干净状态开始。
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateSet('sqlite', 'leveldb')]
        [string]$Database,
        [string]$ProjectRoot = (Get-DbTestProjectRoot)
    )

    Import-DbTestEnv -ErrorAction SilentlyContinue | Out-Null
    $projectName = if ($env:COMPOSE_PROJECT_NAME) { $env:COMPOSE_PROJECT_NAME } else { 'db-perf-test' }

    switch ($Database) {
        'sqlite' {
            $volume = "${projectName}_sqlite_data"
            $prevEap = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'
            docker run --rm -v "${volume}:/data/sqlite" alpine:3.19 `
                sh -c "rm -f /data/sqlite/ycsb_test.db && touch /data/sqlite/ycsb_test.db" 2>&1 | Out-Null
            $ErrorActionPreference = $prevEap
        }
        'leveldb' {
            $volume = "${projectName}_leveldb_data"
            $prevEap = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'
            docker run --rm -v "${volume}:/data/leveldb" alpine:3.19 `
                sh -c "rm -rf /data/leveldb/* && mkdir -p /data/leveldb" 2>&1 | Out-Null
            $ErrorActionPreference = $prevEap
        }
    }

    if ($LASTEXITCODE -ne 0) {
        throw "${Database} 数据重置失败。"
    }

    Write-Host "[OK] ${Database} 嵌入式数据已重置。" -ForegroundColor Green
}

function Get-DbTestCaseId {
    <#
    .SYNOPSIS
        根据数据库、阶段、workload、threads 生成测试计划用例 ID。
    #>
    param(
        [Parameter(Mandatory)][string]$Database,
        [Parameter(Mandatory)][ValidateSet('load', 'run')][string]$Phase,
        [ValidateSet('a', 'b', 'f')][string]$Workload = 'a',
        [int]$Threads = 0
    )

    $prefix = $Script:DatabaseProfiles[$Database].Prefix

    if ($Phase -eq 'load') {
        return "TC-${prefix}00"
    }

    if ($Workload -eq 'b') {
        return "TC-${prefix}-B"
    }
    if ($Workload -eq 'f') {
        return "TC-${prefix}-F"
    }

    if ($Script:ThreadsToCaseSuffix.ContainsKey($Threads)) {
        return "TC-${prefix}$($Script:ThreadsToCaseSuffix[$Threads])"
    }

    return "TC-${prefix}-t${Threads}"
}

function Get-DbTestResultPath {
    <#
    .SYNOPSIS
        生成 results/ 下的结果文件路径（含时间戳）。
    #>
    param(
        [Parameter(Mandatory)][string]$CaseId,
        [Parameter(Mandatory)][ValidateSet('load', 'run')][string]$Phase,
        [int]$Threads = 0,
        [string]$ProjectRoot = (Get-DbTestProjectRoot)
    )

    $timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $resultsDir = Join-Path $ProjectRoot 'results'
    if (-not (Test-Path $resultsDir)) {
        New-Item -ItemType Directory -Path $resultsDir | Out-Null
    }

    if ($Phase -eq 'load') {
        $name = "${CaseId}-load-${timestamp}.txt"
    }
    elseif ($Threads -gt 0) {
        $name = "${CaseId}-run-t${Threads}-${timestamp}.txt"
    }
    else {
        $name = "${CaseId}-run-${timestamp}.txt"
    }

    return Join-Path $resultsDir $name
}

function Invoke-DbYcsbCommand {
    <#
    .SYNOPSIS
        在 YCSB 容器内执行 bin/ycsb 子命令，并将 stdout/stderr 写入结果文件。

    .DESCRIPTION
        - 使用 docker compose --profile tools run --rm
        - 密码在容器内通过 $ENV_VAR 展开（单引号包裹 sh -c，避免宿主机泄露）
        - 返回 @{ ExitCode; ResultFile; Output }
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateSet('load', 'run')][string]$Phase,
        [Parameter(Mandatory)][ValidateSet('mysql', 'postgres', 'redis', 'sqlite', 'leveldb')]
        [string]$Database,
        [ValidateSet('a', 'b', 'f')][string]$Workload = 'a',
        [int]$Threads = 1,
        [switch]$SmokeTest,
        [int]$RecordCount = 0,
        [int]$OperationCount = 0,
        [string]$CaseId,
        [string]$ProjectRoot = (Get-DbTestProjectRoot)
    )

    $profile = $Script:DatabaseProfiles[$Database]
    $counts = Get-YcsbCounts -SmokeTest:$SmokeTest -RecordCount $RecordCount -OperationCount $OperationCount

    if (-not $CaseId) {
        $CaseId = Get-DbTestCaseId -Database $Database -Phase $Phase -Workload $Workload -Threads $Threads
    }

    $resultFile = Get-DbTestResultPath -CaseId $CaseId -Phase $Phase -Threads $(if ($Phase -eq 'run') { $Threads } else { 0 })

    $workloadFile = $Script:WorkloadFiles[$Workload]
    $props = $profile.PropertiesFile
    $binding = $profile.Binding

    # 组装 YCSB 参数（容器内路径：scripts 挂载于 /opt/YCSB/scripts）
    $ycsbArgs = @(
        $Phase
        $binding
        "-P $props"
        "-P $workloadFile"
        "-p recordcount=$($counts.RecordCount)"
        "-s"
    )

    if ($Phase -eq 'run') {
        $ycsbArgs += @(
            "-p operationcount=$($counts.OperationCount)"
            "-threads $Threads"
        )
    }

    # 密码参数：拼接字面量 $MYSQL_PASSWORD，供容器内 sh 展开（勿在宿主机 PowerShell 中展开）
    if ($profile['PasswordEnv'] -and $profile['PasswordProp']) {
        $ycsbArgs += ("-p {0}=`${1}" -f $profile['PasswordProp'], $profile['PasswordEnv'])
    }

    $ycsbCmdLine = "bin/ycsb $($ycsbArgs -join ' ')"

    Write-Host "========================================" -ForegroundColor Cyan
    Write-Host "用例: $CaseId | 数据库: $Database | 阶段: $Phase" -ForegroundColor Cyan
    Write-Host "Binding: $binding | Workload: $Workload | recordcount=$($counts.RecordCount)" -ForegroundColor Cyan
    if ($Phase -eq 'run') {
        Write-Host "threads=$Threads | operationcount=$($counts.OperationCount)" -ForegroundColor Cyan
    }
    Write-Host "结果文件: $resultFile" -ForegroundColor Cyan
    Write-Host "========================================" -ForegroundColor Cyan

    Push-Location $ProjectRoot
    try {
        # 单引号包裹 -c 内容，使 $MYSQL_PASSWORD 在容器内由 sh 展开
        $header = @(
            "# CaseId: $CaseId"
            "# Database: $Database"
            "# Phase: $Phase"
            "# Workload: $Workload"
            "# RecordCount: $($counts.RecordCount)"
            "# Timestamp: $(Get-Date -Format 'o')"
            "# Command: $ycsbCmdLine"
            ""
        ) -join "`n"

        Set-Content -LiteralPath $resultFile -Value $header -Encoding UTF8

        # docker compose 会向 stderr 输出 "Container Running"，需暂时放宽 ErrorAction
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        $outputLines = docker compose --profile tools run --rm --entrypoint sh ycsb -c $ycsbCmdLine 2>&1
        $exitCode = $LASTEXITCODE
        $ErrorActionPreference = $prevEap

        $body = ($outputLines | Out-String)
        [System.IO.File]::AppendAllText($resultFile, $body, [System.Text.UTF8Encoding]::new($false))
        if ($outputLines) { $outputLines | ForEach-Object { Write-Host $_ } }
    }
    finally {
        Pop-Location
    }

    $output = Get-Content -LiteralPath $resultFile -Raw -Encoding UTF8

    if ($exitCode -ne 0) {
        Write-Host "[FAIL] $CaseId 退出码: $exitCode" -ForegroundColor Red
    }
    else {
        Write-Host "[OK] $CaseId 完成。" -ForegroundColor Green
    }

    return @{
        ExitCode   = $exitCode
        CaseId     = $CaseId
        ResultFile = $resultFile
        Output     = $output
    }
}

function Invoke-DbYcsbLoad {
    <#
    .SYNOPSIS
        执行单库 load 全流程：环境检查 → 前置准备 → YCSB load。
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateSet('mysql', 'postgres', 'redis', 'sqlite', 'leveldb')]
        [string]$Database,
        [switch]$SmokeTest,
        [switch]$SkipEnvCheck,
        [switch]$SkipPrepare,
        [switch]$SkipReset,
        [int]$RecordCount = 0,
        [string]$CaseId
    )

    . "$PSScriptRoot\load-env.ps1"
    Import-DbTestEnv

    if (-not $SkipEnvCheck) {
        Test-DbTestEnvironment | Out-Null
    }

    $profile = $Script:DatabaseProfiles[$Database]

    if (-not $SkipPrepare) {
        # 嵌入式库须先清空数据文件/目录，再建表（SQLite JDBC 不自动 DDL）
        if ($profile.NeedsReset -and -not $SkipReset) {
            $null = Reset-DbTestEmbeddedData -Database $Database
        }
        if ($profile.NeedsInitTable) {
            $null = Initialize-DbTestTable -Database $Database
        }
    }

    $cmdResult = Invoke-DbYcsbCommand -Phase load -Database $Database -SmokeTest:$SmokeTest `
        -RecordCount $RecordCount -CaseId $CaseId
    return $cmdResult
}

function Invoke-DbYcsbRun {
    <#
    .SYNOPSIS
        执行单库 run：环境检查 → YCSB run（需先 load）。
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateSet('mysql', 'postgres', 'redis', 'sqlite', 'leveldb')]
        [string]$Database,
        [Parameter(Mandatory)][int]$Threads,
        [ValidateSet('a', 'b', 'f')][string]$Workload = 'a',
        [switch]$SmokeTest,
        [switch]$SkipEnvCheck,
        [int]$RecordCount = 0,
        [int]$OperationCount = 0,
        [string]$CaseId
    )

    . "$PSScriptRoot\load-env.ps1"
    Import-DbTestEnv

    if (-not $SkipEnvCheck) {
        Test-DbTestEnvironment | Out-Null
    }

    return (Invoke-DbYcsbCommand -Phase run -Database $Database -Workload $Workload `
        -Threads $Threads -SmokeTest:$SmokeTest -RecordCount $RecordCount `
        -OperationCount $OperationCount -CaseId $CaseId)
}

function Test-YcsbResultSuccess {
    <#
    .SYNOPSIS
        按测试计划 §7.3 判断单次 load/run 是否通过。
    #>
    param(
        [Parameter(Mandatory)][hashtable]$Result,
        [Parameter(Mandatory)][ValidateSet('load', 'run')][string]$Phase,
        [int]$ExpectedRecordCount = 0
    )

    if ($Result.ExitCode -ne 0) {
        return $false
    }

    $text = $Result.Output

    if ($Phase -eq 'run') {
        return ($text -match '\[OVERALL\],\s*Throughput\(ops/sec\)')
    }

    # load：检查 INSERT Return=OK
    if ($text -match '\[INSERT\],\s*Return=OK,\s*(\d+)') {
        $ok = [int]$Matches[1]
        if ($ExpectedRecordCount -gt 0 -and $ok -ne $ExpectedRecordCount) {
            Write-Warning "INSERT OK 数量 ($ok) 与预期 ($ExpectedRecordCount) 不符。"
            return $false
        }
        return $true
    }

    return $false
}
