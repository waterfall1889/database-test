-- =============================================================================
-- init-table.sql — MySQL YCSB 标准表结构
-- =============================================================================
-- 依据：docs/test-plan.md §5.2
-- 说明：
--   YCSB JDBC binding 不会自动建表，load 前必须执行本脚本。
--   先 DROP 再 CREATE，保证重复 load 时从干净状态开始。
-- =============================================================================

DROP TABLE IF EXISTS usertable;

CREATE TABLE usertable (
    YCSB_KEY VARCHAR(255) PRIMARY KEY,
    FIELD0   TEXT,
    FIELD1   TEXT,
    FIELD2   TEXT,
    FIELD3   TEXT,
    FIELD4   TEXT,
    FIELD5   TEXT,
    FIELD6   TEXT,
    FIELD7   TEXT,
    FIELD8   TEXT,
    FIELD9   TEXT
);
