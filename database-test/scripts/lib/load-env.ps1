# =============================================================================
# load-env.ps1 — 从项目根目录 .env 加载环境变量到当前 PowerShell 进程
# =============================================================================
# 用途：
#   宿主机脚本（load.ps1 / run.ps1）需要读取数据库密码、Compose 项目名等敏感或
#   本地配置，但 .env 不应提交 Git。本脚本在运行时解析 database-test/.env。
#
# 用法（在其他脚本顶部）：
#   . "$PSScriptRoot\..\lib\load-env.ps1"
#   Import-DbTestEnv
#
# 注意：
#   - 仅加载 KEY=VALUE 行，忽略空行与 # 注释
#   - 已存在的环境变量不会被覆盖（便于临时覆盖测试参数）
# =============================================================================

function Import-DbTestEnv {
    [CmdletBinding()]
    param(
        # .env 文件路径；默认定位到 database-test/.env
        [string]$EnvFile = (Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) '.env')
    )

    if (-not (Test-Path -LiteralPath $EnvFile)) {
        throw ".env 不存在: $EnvFile`n请先复制 .env.example 为 .env 并填写密码。"
    }

    Write-Verbose "加载环境变量: $EnvFile"

    Get-Content -LiteralPath $EnvFile -Encoding UTF8 | ForEach-Object {
        $line = $_.Trim()
        # 跳过空行与注释
        if ($line -eq '' -or $line.StartsWith('#')) { return }

        if ($line -match '^\s*([^#=\s][^=]*?)\s*=\s*(.*)$') {
            $name = $matches[1].Trim()
            $value = $matches[2].Trim()
            # 不覆盖已有环境变量
            if (-not (Get-Item -Path "Env:$name" -ErrorAction SilentlyContinue)) {
                Set-Item -Path "Env:$name" -Value $value
            }
        }
    }
}
