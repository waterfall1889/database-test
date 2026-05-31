# =============================================================================
# analyze-results.ps1 — 从 results/ 解析 YCSB 指标（并发 / 吞吐 / 时延）
# =============================================================================
# 用法：
#   .\scripts\analyze-results.ps1
#   .\scripts\analyze-results.ps1 -MinRecordCount 100000
# =============================================================================

[CmdletBinding()]
param(
    [int]$MinRecordCount = 100000,
    [string]$ResultsDir = (Join-Path (Split-Path $PSScriptRoot -Parent) 'results')
)

$ErrorActionPreference = 'Stop'

function Read-YcsbResultFile {
    param([string]$Path)
    $c = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
    $m = [ordered]@{ File = Split-Path $Path -Leaf }

    if ($c -match '# CaseId: (TC-[^\r\n]+)') { $m.CaseId = $Matches[1].Trim() }
    if ($c -match '# Database: (\w+)') { $m.Database = $Matches[1].Trim() }
    if ($c -match '# Phase: (\w+)') { $m.Phase = $Matches[1].Trim() }
    if ($c -match '# Workload: (\w+)') { $m.Workload = $Matches[1].Trim().ToLower() }
    if ($c -match '# RecordCount: (\d+)') { $m.RecordCount = [int]$Matches[1] }

    if ($c -match '\[OVERALL\],\s*Throughput\(ops/sec\),\s*([\d\.Ee\+\-]+)') {
        $m.Throughput = [double]$Matches[1]
    }
    if ($c -match '\[OVERALL\],\s*RunTime\(ms\),\s*(\d+)') {
        $m.RunTimeMs = [int]$Matches[1]
    }

    foreach ($op in @('READ', 'UPDATE', 'INSERT')) {
        if ($c -match "\[$op\],\s*Operations,\s*(\d+)") { $m["${op}Ops"] = [int]$Matches[1] }
        if ($c -match "\[$op\],\s*AverageLatency\(us\),\s*([\d\.Ee\+\-]+)") {
            $m["${op}AvgUs"] = [double]$Matches[1]
        }
        if ($c -match "\[$op\],\s*95thPercentileLatency\(us\),\s*([\d\.Ee\+\-]+)") {
            $m["${op}P95Us"] = [double]$Matches[1]
        }
        if ($c -match "\[$op\],\s*99thPercentileLatency\(us\),\s*([\d\.Ee\+\-]+)") {
            $m["${op}P99Us"] = [double]$Matches[1]
        }
    }

    if ($c -match 'threads\s+(\d+)') { $m.Threads = [int]$Matches[1] }
    elseif ($m.CaseId -match '-t(\d+)$') { $m.Threads = [int]$Matches[1] }
    elseif ($m.File -match '-run-t(\d+)-') { $m.Threads = [int]$Matches[1] }

    return [PSCustomObject]$m
}

function Get-LatestResults {
    param([string]$Dir, [int]$MinRecords)
    $groups = Get-ChildItem -LiteralPath $Dir -Filter 'TC-*.txt' |
        ForEach-Object { Read-YcsbResultFile $_.FullName } |
        Where-Object { $_.RecordCount -ge $MinRecords -and $_.Throughput -ne $null }

    $latest = @{}
    foreach ($row in $groups) {
        $key = "$($row.CaseId)|$($row.Phase)|$($row.Workload)|$($row.Threads)"
        if (-not $latest.ContainsKey($key) -or $row.File -gt $latest[$key].File) {
            $latest[$key] = $row
        }
    }
    return $latest.Values | Sort-Object Database, Phase, Workload, Threads
}

function Format-Ms {
    param([double]$Us)
    if ($null -eq $Us -or [double]::IsNaN($Us)) { return '-' }
    return ([math]::Round($Us / 1000.0, 2)).ToString('0.##')
}

$dbOrder = @('mysql', 'postgres', 'redis', 'sqlite', 'leveldb')
$dbLabel = @{
    mysql    = 'MySQL'
    postgres = 'PostgreSQL'
    redis    = 'Redis'
    sqlite   = 'SQLite'
    leveldb  = 'LevelDB (RocksDB)'
}

$rows = Get-LatestResults -Dir $ResultsDir -MinRecords $MinRecordCount
if ($rows.Count -eq 0) {
    Write-Warning "未找到 RecordCount>=$MinRecordCount 的结果文件。"
    exit 1
}

$runA = $rows | Where-Object { $_.Phase -eq 'run' -and $_.Workload -eq 'a' }
$runBF = $rows | Where-Object { $_.Phase -eq 'run' -and $_.Workload -in @('b', 'f') }
$loads = $rows | Where-Object { $_.Phase -eq 'load' }

Write-Host "解析到 $($rows.Count) 条最新用例 (recordcount>=$MinRecordCount)" -ForegroundColor Green

# 导出 JSON 供文档引用
$jsonPath = Join-Path $ResultsDir 'analysis-metrics.json'
$rows | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $jsonPath -Encoding UTF8
Write-Host "指标 JSON: $jsonPath"

# --- 控制台摘要 ---
Write-Host "`n=== 并发扩展 (Workload A 吞吐 ops/s) ===" -ForegroundColor Cyan
foreach ($db in $dbOrder) {
    $line = ($runA | Where-Object Database -eq $db | Sort-Object Threads |
        ForEach-Object { "t$($_.Threads)=$([math]::Round($_.Throughput,0))" }) -join '  '
    if ($line) { Write-Host "$($dbLabel[$db]): $line" }
}

Write-Host "`n=== 时延 (Workload A, threads=50, ms) ===" -ForegroundColor Cyan
$t50 = $runA | Where-Object { $_.Threads -eq 50 }
foreach ($db in $dbOrder) {
    $r = $t50 | Where-Object Database -eq $db | Select-Object -First 1
    if ($r) {
        $ra = Format-Ms $r.READAvgUs
        $r9 = Format-Ms $r.READP99Us
        $ua = Format-Ms $r.UPDATEAvgUs
        $u9 = Format-Ms $r.UPDATEP99Us
        $thr = [math]::Round($r.Throughput, 0)
        Write-Host "$($dbLabel[$db]): READ avg/p99=$ra/$r9 ms  UPDATE avg/p99=$ua/$u9 ms  thr=$thr ops/s"
    }
}

return $rows
