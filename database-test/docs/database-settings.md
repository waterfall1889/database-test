# 数据库性能测试 — 环境配置手册

> 依据 `Agent.md` 规划编写。本手册覆盖 Docker 环境搭建、五种数据库容器部署，以及测试连接方案。  
> **当前阶段不包含 YCSB 测试脚本**，仅完成基础设施与连通性验证方法。

---

## 1. 目标与范围

### 1.1 实验目标

- 在 **Docker 隔离环境** 中部署并测试以下数据库/存储系统（≥4 种）：
  - **MySQL** — 经典关系型 OLTP
  - **PostgreSQL** — 高级关系型 OLTP
  - **Redis** — 内存 KV / 缓存
  - **SQLite** — 嵌入式关系型（单文件，零配置）
  - **LevelDB** — 嵌入式 LSM-KV（本地文件系统）
- 后续统一使用 **YCSB** 作为基准测试工具，指标包含：并发数、吞吐量、时延。
- 容器环境与 **Windows 宿主机已安装的数据库服务互不冲突**（独立端口、独立网络、独立数据卷）。

### 1.2 本手册交付内容

| 交付物 | 路径 | 说明 |
|--------|------|------|
| Compose 编排 | `docker-compose.yml` | 一键启动全部数据库容器 |
| 环境变量模板 | `.env.example` | 复制为 `.env` 后修改密码 |
| MySQL 初始化 | `docker/mysql/init/` | 测试库与用户 |
| PostgreSQL 初始化 | `docker/postgres/init/` | 测试库扩展与权限 |
| 本手册 | `环境配置手册.md` | 安装、配置、连接、验证 |

---

## 2. Docker Desktop 配置（Windows）

当前已确认 Docker 版本：**27.1.1**。按以下步骤完成宿主机侧配置。

### 2.1 基础检查

```powershell
docker version
docker compose version
```

两者均能正常输出版本信息即可继续。

### 2.2 WSL 2 后端资源（可选，实际上可以完全不做）

> **说明：** Docker Desktop 27.x 在使用 **WSL 2 后端** 时，`Settings → Resources → Advanced` 页面**不会**出现 **Memory / CPUs** 滑块，页面会提示资源由 Windows 管理。  
> **Disk image location** 仅用于选择镜像存放路径；WSL 2 下虚拟磁盘会随使用自动扩展，**无需手动设置磁盘大小**。

#### 内存 / CPU / Swap（通过 `.wslconfig` 配置，可选）

WSL 2 后端的内存与 CPU **不在 Docker Desktop 界面里设置**，可按需编辑用户目录下的 `.wslconfig`：

```powershell
notepad $env:USERPROFILE\.wslconfig
```

写入或合并以下内容（按机器实际内存调整）：

```ini
[wsl2]
memory=8GB
processors=4
swap=2GB
localhostForwarding=true
```

保存后在 **PowerShell（管理员）** 中执行：

```powershell
wsl --shutdown
# 重新打开 Docker Desktop
```

#### Resource Saver（可选）

**Settings → Resources → Advanced** 中的 **Enable Resource Saver** 可在无容器运行时降低 CPU/内存占用；开始测试前执行 `docker compose up -d` 即可唤醒。

### 2.3 避免与宿主机冲突的策略

| 策略 | 实现方式 |
|------|----------|
| 端口隔离 | 所有映射端口通过 `.env` 配置；默认使用标准端口，若宿主机已占用则改为 `13306`、`15432` 等 |
| 网络隔离 | 自定义 bridge 网络 `db_test_net`（子网 `172.28.0.0/16`），容器间用服务名通信 |
| 数据隔离 | 全部数据存放在 Docker 命名卷，不挂载 Windows 业务目录 |
| 进程隔离 | 不在宿主机安装/启动被测数据库，仅通过 `localhost:<port>` 访问容器 |

### 2.4 端口占用检查（启动前）

```powershell
# 检查默认端口是否被 Windows 上的服务占用
netstat -ano | findstr ":3306 :5432 :6379"
```

若某端口被占用，编辑 `.env` 中对应 `*_PORT` 变量，例如：

```env
MYSQL_PORT=13306
POSTGRES_PORT=15432
```

---

## 3. 项目部署步骤

### 3.1 目录结构

```
database-test/
├── Agent.md
├── 环境配置手册.md          ← 本文件
├── docker-compose.yml
├── .env.example
├── .env                       ← 本地创建，勿提交版本库
└── docker/
    ├── mysql/
    │   ├── conf.d/custom.cnf
    │   └── init/01-init.sql
    ├── postgres/
    │   └── init/01-init.sql
    └── （SQLite / LevelDB 使用命名卷，无需 init SQL）
```

### 3.2 初始化环境变量

在项目根目录执行：

```powershell
cd d:\database-test
copy .env.example .env
notepad .env   # 修改所有 *_PASSWORD 为强密码
```

### 3.3 拉取镜像并启动

```powershell
docker compose pull
docker compose up -d
```

首次启动 MySQL / PostgreSQL 会自动执行 `docker/*/init/` 下的 SQL。  
SQLite / LevelDB 在容器启动时自动创建数据目录，无需额外初始化。

### 3.4 查看运行状态

```powershell
docker compose ps
docker compose logs -f --tail=50
```

所有服务 `STATE` 为 `running`，且 `health` 为 `healthy` 即表示就绪。

### 3.5 停止与清理

```powershell
# 停止容器（保留数据）
docker compose stop

# 停止并删除容器（保留命名卷）
docker compose down

# 完全清理（含所有测试数据，慎用）
docker compose down -v
docker system prune -f
```

---

## 4. 数据库配置与测试连接方案

### 4.1 连接架构总览

```
┌─────────────────────────────────────────────────────────────┐
│  Windows 宿主机                                              │
│  ┌──────────────┐     localhost:PORT                       │
│  │ 测试客户端    │ ──────────────────────────────┐           │
│  │ (mysql-cli / │                               │           │
│  │  psql /      │                               ▼           │
│  │  redis-cli / │                    ┌──────────────────┐  │
│  │  后续 YCSB)  │                    │  Docker Bridge   │  │
│  └──────────────┘                    │  db_test_net     │  │
│                                       │  172.28.0.0/16   │  │
│                                       └────────┬─────────┘  │
└────────────────────────────────────────────────┼────────────┘
                                                 │
     ┌───────────┬───────────┬──────────┬──────────┬──────────┐
     ▼           ▼           ▼          ▼          ▼
  mysql:3306 postgres:5432 redis:6379 sqlite-data leveldb-data
  .0.10        .0.11        .0.12     .0.20       .0.30
                                    (volume only) (volume only)
```

**两类连接方式：**

| 场景 | 主机名 | 端口 | 说明 |
|------|--------|------|------|
| 宿主机手动验证 | `127.0.0.1` | `.env` 中映射端口 | 开发调试 |
| 容器内互连（后续 YCSB） | 服务名 | 容器内端口 | 如 `mysql:3306` |

### 4.2 MySQL

| 配置项 | 值 |
|--------|-----|
| 容器名 | `dbtest-mysql` |
| 服务名（容器内） | `mysql` |
| 宿主机端口 | `${MYSQL_PORT}` 默认 `3306` |
| 测试数据库 | `ycsb_test` |
| 测试用户 | `ycsb` / `${MYSQL_PASSWORD}` |
| Root | `root` / `${MYSQL_ROOT_PASSWORD}` |

**连接字符串示例：**

```
mysql://ycsb:<MYSQL_PASSWORD>@127.0.0.1:3306/ycsb_test
```

**连通性验证（手动，非测试脚本）：**

```powershell
docker exec -it dbtest-mysql mysql -uycsb -p -e "SELECT 1 AS ok;"
# 或从宿主机（需本地安装 mysql 客户端）
mysql -h 127.0.0.1 -P 3306 -uycsb -p ycsb_test -e "SELECT VERSION();"
```

### 4.3 PostgreSQL

| 配置项 | 值 |
|--------|-----|
| 容器名 | `dbtest-postgres` |
| 服务名 | `postgres` |
| 宿主机端口 | `${POSTGRES_PORT}` 默认 `5432` |
| 测试数据库 | `ycsb_test` |
| 测试用户 | `ycsb` / `${POSTGRES_PASSWORD}` |

**连接字符串示例：**

```
postgresql://ycsb:<POSTGRES_PASSWORD>@127.0.0.1:5432/ycsb_test
```

**连通性验证：**

```powershell
docker exec -it dbtest-postgres psql -U ycsb -d ycsb_test -c "SELECT version();"
```

### 4.4 Redis

| 配置项 | 值 |
|--------|-----|
| 容器名 | `dbtest-redis` |
| 服务名 | `redis` |
| 宿主机端口 | `${REDIS_PORT}` 默认 `6379` |
| 认证 | `${REDIS_PASSWORD}` |
| 逻辑库 | 建议使用 **DB 0** 作为 YCSB 测试库 |

**连接字符串示例：**

```
redis://:<REDIS_PASSWORD>@127.0.0.1:6379/0
```

**连通性验证：**

```powershell
docker exec -it dbtest-redis redis-cli -a <REDIS_PASSWORD> ping
# 期望返回 PONG
```

### 4.5 SQLite

SQLite 是 **嵌入式关系型数据库**，无 TCP 端口，数据保存在单个文件。本方案通过 **`sqlite-data` 容器 + 命名卷 `sqlite_data`** 提供统一数据路径，与 LevelDB 模式相同，配置更简单。

| 配置项 | 值 |
|--------|-----|
| 容器名 | `dbtest-sqlite-data` |
| 服务名 | `sqlite-data` |
| 数据路径（卷内） | `/data/sqlite` |
| 数据库文件 | `ycsb_test.db`（对应 `.env` 中 `SQLITE_DB_FILE`） |
| 完整路径 | `/data/sqlite/ycsb_test.db` |
| 访问方式 | 后续 YCSB 容器挂载同一 volume，使用 sqlite binding |

**连通性验证（临时挂载卷执行 sqlite3）：**

```powershell
# 确认数据文件存在
docker exec dbtest-sqlite-data ls -la /data/sqlite

# 使用临时容器执行 SQL（无需在宿主机安装 sqlite3）
docker run --rm -v db-perf-test_sqlite_data:/data/sqlite nouchka/sqlite3:latest `
  /data/sqlite/ycsb_test.db "SELECT sqlite_version();"
```

**后续 YCSB 集成要点（规划，暂不实施）：**

- 启动独立 `ycsb` 容器，挂载 `sqlite_data:/data/sqlite`。
- YCSB 参数：`sqlite.url=/data/sqlite/ycsb_test.db`。
- 测试前可在 load 阶段由 YCSB 自动建表；无需手动创建用户或库。

### 4.6 LevelDB

LevelDB 是 **嵌入式库**，无 TCP 端口。本方案通过 **`leveldb-data` 容器 + 命名卷 `leveldb_data`** 提供统一数据目录：

| 配置项 | 值 |
|--------|-----|
| 容器名 | `dbtest-leveldb-data` |
| 数据路径（卷内） | `/data/leveldb` |
| 访问方式 | 后续 YCSB 容器挂载同一 volume，使用 leveldb binding |

**目录验证：**

```powershell
docker exec dbtest-leveldb-data ls -la /data/leveldb
```

**后续 YCSB 集成要点（规划，暂不实施）：**

- 启动独立 `ycsb` 容器，挂载 `leveldb_data:/data/leveldb`。
- YCSB 参数：`leveldb.client.path=/data/leveldb`。
- 与网络型数据库不同，LevelDB 测试侧重 **本地 I/O 与 LSM Compaction**，无需 hostname/port。

---

## 5. 统一连接参数表（供后续 YCSB 使用）

后续编写测试脚本时，建议从 `.env` 读取并映射为 YCSB 属性：

| 数据库 | YCSB DB 名 | 关键属性 | 值 |
|--------|------------|----------|-----|
| MySQL | `jdbc` | `db.url` | `jdbc:mysql://mysql:3306/ycsb_test?useSSL=false&allowPublicKeyRetrieval=true` |
| MySQL | `jdbc` | `db.user` / `db.passwd` | `ycsb` / `${MYSQL_PASSWORD}` |
| PostgreSQL | `jdbc` | `db.url` | `jdbc:postgresql://postgres:5432/ycsb_test` |
| PostgreSQL | `jdbc` | `db.user` / `db.passwd` | `ycsb` / `${POSTGRES_PASSWORD}` |
| Redis | `redis` | `redis.host` / `redis.port` | `redis` / `6379` |
| Redis | `redis` | `redis.password` | `${REDIS_PASSWORD}` |
| SQLite | `sqlite` | `sqlite.url` | `/data/sqlite/ycsb_test.db` |
| LevelDB | `leveldb` | `leveldb.client.path` | `/data/leveldb` |

> 容器内 YCSB 应使用 **服务名**（`mysql`、`postgres` 等），宿主机调试时使用 `127.0.0.1` 与映射端口。

---

## 6. 健康检查与故障排查

### 6.1 一键健康巡检

```powershell
docker compose ps
docker inspect --format='{{.Name}} {{.State.Health.Status}}' dbtest-mysql dbtest-postgres dbtest-redis dbtest-sqlite-data dbtest-leveldb-data
```

### 6.2 常见问题

| 现象 | 可能原因 | 处理 |
|------|----------|------|
| 端口 bind 失败 | 宿主机已占用同端口 | 修改 `.env` 端口后 `docker compose up -d` |
| MySQL 反复重启 | 密码变更但旧卷残留 | `docker compose down -v` 后重建（会丢数据） |
| SQLite 文件无法创建 | 命名卷权限异常 | 检查 `docker compose logs sqlite-data` |

### 6.3 日志查看

```powershell
docker compose logs mysql --tail=100
docker compose logs sqlite-data --tail=50
```

---

## 7. 安全与版本管理建议

1. **勿将 `.env` 提交到 Git** — 已在 `.gitignore` 建议中；仅提交 `.env.example`。
2. **测试环境密码** — 可使用简单密码，但应与宿主机生产/个人数据库密码不同。
3. **镜像版本锁定** — `docker-compose.yml` 已固定主版本号（如 `mysql:8.0`、`postgres:16-alpine`），复现实验时请记录 `docker compose images` 输出。

---

## 8. 后续阶段预览（本阶段不实施）

按 `Agent.md` 要求，环境就绪后将进入：

1. 安装 YCSB 容器或 Java 运行环境（同样放入 Docker，避免污染宿主机）。
2. 编写各库 **load / run** 测试脚本（Workload A–F 等）。
3. 采集 **并发数、吞吐量（ops/sec）、时延（p50/p95/p99）**。
4. 输出《测试计划》《测试报告》及横向对比分析。

当前手册完成后，请先完成 **§3 部署** 与 **§4 手动连通性验证**，确认五种存储均可访问，再进入测试脚本开发阶段。

---

## 9. 快速参考命令

```powershell
# 进入项目目录
cd d:\database-test

# 首次部署
copy .env.example .env
docker compose up -d

# 查看状态
docker compose ps

# SQLite 连通性抽查（可选）
docker run --rm -v db-perf-test_sqlite_data:/data/sqlite nouchka/sqlite3:latest /data/sqlite/ycsb_test.db "SELECT 1;"

# 停止
docker compose down
```

---

*文档版本：v1.3 | 对应 Compose 项目名：`db-perf-test`*
