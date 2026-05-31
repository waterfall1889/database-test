# =============================================================================
# sqlite/reset-data.ps1 — 重置 SQLite 数据文件
# =============================================================================
# 依据：docs/test-plan.md §5.2、YCSB-settings.md §6.4
# 说明：完整重测前删除 ycsb_test.db 并创建空文件，与 sqlite-data 卷一致。
# =============================================================================

[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\lib\load-env.ps1"
. "$PSScriptRoot\..\lib\YcsbCommon.ps1"
Import-DbTestEnv
Reset-DbTestEmbeddedData -Database sqlite
