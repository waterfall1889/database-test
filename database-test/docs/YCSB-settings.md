# YCSB 配置方案

> 与 [`database-settings.md`](database-settings.md) 配套使用。数据库容器就绪后，按本文在 **Docker 内** 统一部署 YCSB，对 MySQL / PostgreSQL / Redis / SQLite / LevelDB 五种存储进行基准测试。  
> **本文仅定义配置方案与目录规划，测试脚本在后续阶段编写。**

---

## 是否需要单独配一个容器？

**结论：需要，建议单独一个 YCSB 容器；不必长期运行，测的时候再启动即可。**

| 方案 | 做法 | 是否推荐 |
|------|------|----------|
| **A. 独立 YCSB 容器（推荐）** | `docker-compose.yml` 里增加 `ycsb` 服务，用 `profiles: tools`；平时不启，执行 `docker compose --profile tools run --rm ycsb ...` 时临时跑 | ✅ 本实验采用 |
| B. 装进某个数据库容器 | 在 MySQL 等镜像里再装 Java + YCSB | ❌ 镜像臃肿，且 SQLite/LevelDB 仍需挂卷，不合理 |
| C. 装在 Windows 宿主机 | 本机装 JDK + 下载 YCSB，连 `127.0.0.1:13306` | ❌ 违反 `Agent.md`「不得与 Windows 宿主机环境冲突」 |
| D. 每次 `docker run` 临时容器 | 不写入 compose，手动指定网络与卷 | ⚠️ 可行但命令冗长，不如 compose 统一管理 |

**为什么要单独容器，而不是和 MySQL 等放一起？**

1. **职责分离** — 数据库容器只跑数据库；YCSB 是压测客户端，需要 Java、YCSB 包、JDBC 驱动，体积和依赖都不同。  
2. **网络** — YCSB 必须加入 `db_test_net`，用服务名 `mysql`、`postgres`、`redis` 访问；独立容器加入同一网络即可。  
3. **嵌入式库** — SQLite / LevelDB 没有端口，YCSB 要靠 **挂载同一命名卷** 读写 `/data/sqlite`、`/data/leveldb`；独立容器挂载这两个卷最清晰。  
4. **资源** — 压测时 CPU/内存开销在 YCSB 容器；与数据库分开，结果更好分析，也避免把 DB 容器打挂。  
5. **生命周期** — 用 `profiles: tools` 或 `run --rm`：**测完即退，不常驻**，不会多占一个一直运行的服务。

**和现有 5 个容器的关系：**

```
dbtest-mysql / postgres / redis / sqlite-data / leveldb-data  ← 常驻（数据库）
dbtest-ycsb                                                   ← 按需启动（压测客户端，不是第 6 个常驻 DB）
```

**一次压测时实际发生的事：**

```
docker compose up -d          # 5 个数据库容器已在跑
docker compose --profile tools run --rm ycsb run jdbc ...   # 临时起一个 YCSB 容器，跑完自动删除
```

所以：**要单独配一个 YCSB 容器定义，但不需要像数据库那样 7×24 开着。**

---

## 1. 目标与原则

| 要求（来自 `Agent.md`） | 本方案对应 |
|-------------------------|------------|
| 用一种工具测 ≥4 种数据库 | 统一使用 **YCSB** |
| 指标含并发、吞吐量、时延 | 通过 `-threads`、输出中的 Throughput / Latency 采集 |
| 不污染 Windows 宿主机 | YCSB 运行在 **独立 Docker 容器**，加入 `db_test_net` |
| 与宿主机数据库不冲突 | 容器内用服务名连接；JDBC 走容器端口 **3306 / 5432**，不走宿主机映射端口 |

**Binding 对照表：**

| 被测系统 | YCSB `-db` 参数 | 协议/访问方式 |
|----------|-----------------|---------------|
| MySQL | `jdbc` | MySQL JDBC |
| PostgreSQL | `jdbc` | PostgreSQL JDBC |
| Redis | `redis` | Redis 协议 |
| SQLite | `sqlite` | 本地文件 |
| LevelDB | `leveldb` | 本地目录 |

---

## 2. 部署架构

```
┌─────────────────────────────────────────────────────────────┐
│  db_test_net (172.28.0.0/16)                               │
│                                                             │
│  ┌─────────┐ ┌──────────┐ ┌───────┐                        │
│  │  mysql  │ │ postgres │ │ redis │  ← 网络型，服务名访问   │
│  └────▲────┘ └────▲─────┘ └───▲───┘                        │
│       │           │           │                             │
│       └───────────┴───────────┘                             │
│                   │ JDBC / Redis                             │
│            ┌──────┴──────┐                                  │
│            │    ycsb     │  挂载 sqlite_data / leveldb_data  │
│            └──────┬──────┘                                  │
│       ┌───────────┴───────────┐                             │
│  sqlite_data:/data/sqlite     leveldb_data:/data/leveldb    │
│  (dbtest-sqlite-data)         (dbtest-leveldb-data)         │
└─────────────────────────────────────────────────────────────┘
```

**要点：**

- YCSB 容器与数据库容器 **同一 Compose 网络**，JDBC URL 使用 `mysql:3306`、`postgres:5432`（**不是** `.env` 里的 `13306` / `15432`）。
- SQLite / LevelDB 无端口，YCSB 容器 **挂载同名命名卷** 访问数据路径。
- 密码、库名从项目根目录 `.env` 注入，不在文档或脚本中硬编码。

---

## 3. 目录规划

建议在项目根目录新增：

```
database-test/
├── ycsb/
│   ├── Dockerfile                 # YCSB 运行镜像
│   ├── lib/                       # JDBC 驱动（需手动放入）
│   │   ├── mysql-connector-j-8.3.0.jar
│   │   └── postgresql-42.7.3.jar
│   └── workloads/                 # 自定义 workload 属性（可选）
│       └── workload_template.properties
├── scripts/                       # 后续：各库 load/run 脚本
│   ├── common.env                 # 从 ../.env 读取的公共变量
│   ├── mysql/
│   ├── postgres/
│   ├── redis/
│   ├── sqlite/
│   └── leveldb/
└── results/                       # 测试输出（加入 .gitignore）
    └── .gitkeep
```

`docker-compose.yml` 后续增加 `ycsb` 服务（见 §4），平时可用 `profiles: ["tools"]` 按需启动，避免常驻占用资源。

---

## 4. YCSB 容器安装

### 4.1 Dockerfile（`ycsb/Dockerfile`）

```dockerfile
FROM eclipse-temurin:17-jdk-jammy

ARG YCSB_VERSION=0.17.0
WORKDIR /opt

RUN apt-get update && apt-get install -y git maven curl \
    && git clone --branch ${YCSB_VERSION} --depth 1 \
       https://github.com/brianfrankcooper/YCSB.git \
    && cd YCSB && mvn -pl site.ycsb -am package -DskipTests -q \
    && apt-get clean && rm -rf /var/lib/apt/lists/*

# 额外 JDBC 驱动（MySQL / PostgreSQL binding 需要）
COPY lib/*.jar /opt/YCSB/jdbc-binding/lib/

ENV YCSB_HOME=/opt/YCSB
WORKDIR /opt/YCSB
ENTRYPOINT ["bin/ycsb"]
CMD ["-help"]
```

### 4.2 Compose 服务片段（待合并入 `docker-compose.yml`）

```yaml
  ycsb:
    build: ./ycsb
    container_name: dbtest-ycsb
    profiles: ["tools"]
    networks:
      - db_test_net
    volumes:
      - sqlite_data:/data/sqlite
      - leveldb_data:/data/leveldb
      - ./results:/opt/YCSB/results
    env_file: .env
    depends_on:
      mysql:
        condition: service_healthy
      postgres:
        condition: service_healthy
      redis:
        condition: service_healthy
    entrypoint: ["bin/ycsb"]
```

### 4.3 JDBC 驱动

从官网下载后放入 `ycsb/lib/`：

| 驱动 | 用途 | 下载 |
|------|------|------|
| MySQL Connector/J 8.x | MySQL binding | [MySQL 官网](https://dev.mysql.com/downloads/connector/j/) |
| PostgreSQL JDBC 42.x | PostgreSQL binding | [PostgreSQL 官网](https://jdbc.postgresql.org/download/) |

构建镜像：

```powershell
cd D:\database-test
docker compose --profile tools build ycsb
```

---

## 5. 工作负载与测试场景

YCSB 标准 Workload 位于 `$YCSB_HOME/workloads/`，本实验建议选用以下组合覆盖 **读/写/混合/扫描**：

| Workload | 读写特征 | 建议用途 |
|----------|----------|----------|
| **A** | 50% 读 / 50% 更新 | 混合 OLTP（主对比场景） |
| **B** | 95% 读 / 5% 更新 | 读多写少 |
| **C** | 100% 读 | 只读、缓存命中类 |
| **F** | 50% 读 / 50% RMW | 读-改-写，时延敏感 |

### 5.1 三类指标对应的参数设计

| 指标 | YCSB 参数 / 输出字段 | 场景设计 |
|------|----------------------|----------|
| **并发数** | `-threads` | 固定 `-recordcount` / `-operationcount`，依次取 **1 / 10 / 50 / 100** |
| **吞吐量** | 输出 `[OVERALL] Throughput(ops/sec)` | 同上，对比不同 `-threads` 下的 ops/sec |
| **时延** | `AverageLatency(us)`、`95thPercentileLatency(us)`、`99thPercentileLatency(us)` | Workload A 或 F，`-threads=50`，输出 READ/UPDATE 分项时延 |

### 5.2 统一基准参数（横向对比时保持不变）

| 参数 | 建议值 | 说明 |
|------|--------|------|
| `-recordcount` | `100000` | 预加载记录数（load 阶段） |
| `-operationcount` | `100000` | run 阶段操作数 |
| `-fieldcount` | `10` | 与默认 usertable 字段一致 |
| `-fieldlength` | `100` | 每字段 100 字节 |
| `-insertorder` | `hashed` | 默认 |
| `-s` | 开启 | 输出各操作分项统计 |

**对比规则：** 同一 Workload、同一 `-recordcount` / `-operationcount` 下，仅改变 `-threads` 或 Workload 类型，方可横向比较五种数据库。

---

## 6. 各数据库 Binding 配置

公共属性文件建议放在 `scripts/<db>/ycsb.properties`，通过 `-P` 传入。

### 6.1 MySQL（`jdbc`）

```properties
# scripts/mysql/ycsb.properties
db.driver=com.mysql.cj.jdbc.Driver
db.url=jdbc:mysql://mysql:3306/ycsb_test?useSSL=false&allowPublicKeyRetrieval=true&serverTimezone=Asia/Shanghai
db.user=ycsb
db.passwd=${MYSQL_PASSWORD}
```

**表结构：** load 阶段 YCSB 自动创建 `usertable`（`YCSB_KEY`, `FIELD0`…`FIELD9`）。无需事先建表。

### 6.2 PostgreSQL（`jdbc`）

```properties
# scripts/postgres/ycsb.properties
db.driver=org.postgresql.Driver
db.url=jdbc:postgresql://postgres:5432/ycsb_test
db.user=ycsb
db.passwd=${POSTGRES_PASSWORD}
```

PostgreSQL 会将字段名转为小写；YCSB JDBC binding 默认兼容，一般无需额外配置。

### 6.3 Redis（`redis`）

```properties
# scripts/redis/ycsb.properties
redis.host=redis
redis.port=6379
redis.password=${REDIS_PASSWORD}
# 可选：redis.cluster=false
```

Redis binding 使用 **Hash** 结构存储记录，key 形如 `user:userid`，与 JDBC 表结构不同，属正常行为。

### 6.4 SQLite（`sqlite`）

```properties
# scripts/sqlite/ycsb.properties
sqlite.url=/data/sqlite/ycsb_test.db
```

**前提：** YCSB 容器已挂载卷 `sqlite_data:/data/sqlite`（与 `dbtest-sqlite-data` 相同卷）。

**注意：** 每次完整 load 前若需干净环境，删除库文件后重建：

```powershell
docker compose stop sqlite-data
docker run --rm -v db-perf-test_sqlite_data:/data/sqlite alpine sh -c "rm -f /data/sqlite/ycsb_test.db && touch /data/sqlite/ycsb_test.db"
docker compose start sqlite-data
```

### 6.5 LevelDB（`leveldb`）

```properties
# scripts/leveldb/ycsb.properties
leveldb.client.path=/data/leveldb
```

**前提：** 挂载卷 `leveldb_data:/data/leveldb`。

**注意：** LevelDB 无 SQL 层，load 会直接写 SST；重新测试前清空目录：

```powershell
docker run --rm -v db-perf-test_leveldb_data:/data/leveldb alpine sh -c "rm -rf /data/leveldb/*"
```

---

## 7. 执行流程

每种数据库均遵循 **两阶段**：

```
┌──────────┐     ┌──────────┐     ┌──────────────┐
│ 1. load  │ ──► │ 2. run   │ ──► │ 3. 保存结果  │
│ 写入数据  │     │ 执行 workload │  results/   │
└──────────┘     └──────────┘     └──────────────┘
```

| 阶段 | 命令形式 | 作用 |
|------|----------|------|
| **load** | `bin/ycsb load <db> -P ... -P workloads/workloada` | 导入 `-recordcount` 条记录 |
| **run** | `bin/ycsb run <db> -P ... -P workloads/workloada -threads N` | 执行压测并输出指标 |

**推荐顺序：** 单库完整跑通 load → run 后再换下一库；避免同时压测多个数据库。

---

## 8. 命令模板（Docker 内执行）

以下在 **YCSB 容器内** 执行。构建完成后可用：

```powershell
docker compose --profile tools run --rm ycsb <子命令>
```

密码请在本机通过环境变量传入，**不要写进文档或提交 Git**：

```powershell
# PowerShell：从 .env 加载（示例）
Get-Content D:\database-test\.env | ForEach-Object {
  if ($_ -match '^\s*([^#][^=]+)=(.*)$') { Set-Item -Path "env:$($matches[1].Trim())" -Value $matches[2].Trim() }
}
```

### 8.1 MySQL 示例

```powershell
# load
docker compose --profile tools run --rm ycsb load jdbc `
  -P scripts/mysql/ycsb.properties `
  -P workloads/workloada `
  -p recordcount=100000

# run（并发 50，Workload A）
docker compose --profile tools run --rm ycsb run jdbc `
  -P scripts/mysql/ycsb.properties `
  -P workloads/workloada `
  -p recordcount=100000 -p operationcount=100000 `
  -threads 50 -s
```

### 8.2 PostgreSQL 示例

```powershell
docker compose --profile tools run --rm ycsb load jdbc `
  -P scripts/postgres/ycsb.properties `
  -P workloads/workloada `
  -p recordcount=100000

docker compose --profile tools run --rm ycsb run jdbc `
  -P scripts/postgres/ycsb.properties `
  -P workloads/workloada `
  -p recordcount=100000 -p operationcount=100000 `
  -threads 50 -s
```

### 8.3 Redis 示例

```powershell
docker compose --profile tools run --rm ycsb load redis `
  -P scripts/redis/ycsb.properties `
  -P workloads/workloada `
  -p recordcount=100000

docker compose --profile tools run --rm ycsb run redis `
  -P scripts/redis/ycsb.properties `
  -P workloads/workloada `
  -p recordcount=100000 -p operationcount=100000 `
  -threads 50 -s
```

### 8.4 SQLite 示例

```powershell
docker compose --profile tools run --rm ycsb load sqlite `
  -P scripts/sqlite/ycsb.properties `
  -P workloads/workloada `
  -p recordcount=100000

docker compose --profile tools run --rm ycsb run sqlite `
  -P scripts/sqlite/ycsb.properties `
  -P workloads/workloada `
  -p recordcount=100000 -p operationcount=100000 `
  -threads 50 -s
```

### 8.5 LevelDB 示例

```powershell
docker compose --profile tools run --rm ycsb load leveldb `
  -P scripts/leveldb/ycsb.properties `
  -P workloads/workloada `
  -p recordcount=100000

docker compose --profile tools run --rm ycsb run leveldb `
  -P scripts/leveldb/ycsb.properties `
  -P workloads/workloada `
  -p recordcount=100000 -p operationcount=100000 `
  -threads 50 -s
```

### 8.6 结果落盘

```powershell
docker compose --profile tools run --rm ycsb run jdbc `
  -P scripts/mysql/ycsb.properties `
  -P workloads/workloada `
  -p recordcount=100000 -p operationcount=100000 `
  -threads 10 -s `
  > results/mysql-workloada-t10.txt
```

---

## 9. 输出指标解读

run 完成后，终端典型输出（节选）：

```
[OVERALL], Throughput(ops/sec), 1234.5
[OVERALL], AverageLatency(us), 812.3
[OVERALL], MinLatency(us), ...
[OVERALL], MaxLatency(us), ...
[OVERALL], 95thPercentileLatency(us), 2100.0
[OVERALL], 99thPercentileLatency(us), 3500.0
[READ], Operations, ...
[UPDATE], AverageLatency(us), ...
```

| 报告字段 | 含义 | 单位 |
|----------|------|------|
| `Throughput(ops/sec)` | 吞吐量 | ops/s |
| `-threads` | 并发线程数 | 个 |
| `AverageLatency` | 平均时延 | **微秒 (us)**，报告时需换算为 ms |
| `95thPercentileLatency` | P95 时延 | us |
| `99thPercentileLatency` | P99 时延 | us |

**《测试报告》建议记录：** 数据库名、Workload、`-threads`、`-recordcount`、Throughput、Avg/P95/P99，并附 `[READ]` / `[UPDATE]` 分项。

---

## 10. 建议测试用例矩阵（供《测试计划》引用）

| 用例 ID | 数据库 | Workload | threads | 目的 |
|---------|--------|----------|---------|------|
| TC-M01 | MySQL | A | 1/10/50/100 | 并发扩展曲线 |
| TC-P01 | PostgreSQL | A | 1/10/50/100 | 同上 |
| TC-R01 | Redis | A | 1/10/50/100 | 同上 |
| TC-S01 | SQLite | A | 1/10/50/100 | 嵌入式 SQL |
| TC-L01 | LevelDB | A | 1/10/50/100 | 嵌入式 KV |
| TC-ALL-B | 全部 | B | 50 | 读多场景对比 |
| TC-ALL-F | 全部 | F | 50 | 读改写时延对比 |

每种数据库：**1 次 load + 4~6 次 run**（不同 threads 或 workload）。

---

## 11. 注意事项

1. **先起数据库，再跑 YCSB：** `docker compose up -d` 确认全部 `healthy` 后再 `--profile tools run ycsb`。
2. **JDBC 端口：** 容器内固定 `3306` / `5432`；宿主机映射 `13306` / `15432` 仅用于本机客户端，**YCSB 不使用**。
3. **密码：** 属性文件中使用 `${MYSQL_PASSWORD}` 等占位；实际脚本从 `.env` 注入，勿提交真实密码。
4. **Redis 内存：** 当前 Redis 限制 `maxmemory 512mb`，`-recordcount` 过大可能触发 evict；若 load 失败，减小 `recordcount` 或临时调大 compose 中 Redis 内存。
5. **SQLite / LevelDB 单写者：** 并发写能力弱于服务端数据库，threads 过高时可能出现锁等待，属预期现象，需在报告中分析。
6. **LevelDB binding：** YCSB 0.17.0 含 leveldb binding，依赖 JNI；若镜像构建失败，需在 Dockerfile 中安装 `leveldb` 开发库或改用已编译好的 binding 包。
7. **负载隔离：** 一次只压一个库；测完再测下一个，避免争抢 Docker 主机 CPU/IO。

---

## 12. 实施 checklist

- [ ] 数据库容器全部 `healthy`（见 `database-settings.md` §6）
- [ ] 创建 `ycsb/Dockerfile` 与 `ycsb/lib/` 驱动
- [ ] 合并 `ycsb` 服务到 `docker-compose.yml`（`profiles: tools`）
- [ ] 编写 `scripts/*/ycsb.properties` 与 load/run 脚本
- [ ] 创建 `results/` 并加入 `.gitignore`
- [ ] 单库试跑：load 成功 → run 输出 Throughput / Latency
- [ ] 按 §10 矩阵执行完整实验并撰写《测试计划》《测试报告》

---

*文档版本：v1.0 | YCSB 0.17.0 | 项目：db-perf-test*
