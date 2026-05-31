-- PostgreSQL 测试库初始化（由官方 entrypoint 在首次启动时执行）
-- POSTGRES_DB 已创建主库；此处确保扩展与权限就绪
\c ycsb_test

CREATE EXTENSION IF NOT EXISTS pg_stat_statements;

GRANT ALL PRIVILEGES ON DATABASE ycsb_test TO ycsb;
GRANT ALL ON SCHEMA public TO ycsb;
