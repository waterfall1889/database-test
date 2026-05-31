-- =============================================================================
-- init-table.sql — PostgreSQL YCSB 标准表结构
-- =============================================================================
-- 依据：docs/test-plan.md §5.2
-- 说明：PostgreSQL 未加引号的标识符会转小写，与 YCSB JDBC 默认行为兼容。
-- =============================================================================

DROP TABLE IF EXISTS usertable;

CREATE TABLE usertable (
    ycsb_key VARCHAR(255) PRIMARY KEY,
    field0   TEXT,
    field1   TEXT,
    field2   TEXT,
    field3   TEXT,
    field4   TEXT,
    field5   TEXT,
    field6   TEXT,
    field7   TEXT,
    field8   TEXT,
    field9   TEXT
);
