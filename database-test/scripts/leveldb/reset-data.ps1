# =============================================================================
# leveldb/reset-data.ps1 — 清空 LevelDB/RocksDB 数据目录
# =============================================================================
# 说明：YCSB 使用 rocksdb binding，数据写入卷 /data/leveldb（见 leveldb/ycsb.properties）
# =============================================================================

[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\lib\load-env.ps1"
. "$PSScriptRoot\..\lib\YcsbCommon.ps1"
Import-DbTestEnv
Reset-DbTestEmbeddedData -Database leveldb
