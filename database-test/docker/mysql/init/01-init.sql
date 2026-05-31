-- MySQL 测试库初始化（由官方 entrypoint 在首次启动时执行）
CREATE DATABASE IF NOT EXISTS ycsb_test
  CHARACTER SET utf8mb4
  COLLATE utf8mb4_unicode_ci;

GRANT ALL PRIVILEGES ON ycsb_test.* TO 'ycsb'@'%';
FLUSH PRIVILEGES;
