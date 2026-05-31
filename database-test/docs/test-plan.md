# 数据库性能测试计划

> **项目：** db-perf-test  
> **依据：** [`Agent.md`](Agent.md)、[`database-settings.md`](database-settings.md)、[`YCSB-settings.md`](YCSB-settings.md)  
> **版本：** v0.1（准备阶段）  
> **说明：** 本文仅定义测试方案、用例与脚本规划，**不包含可执行脚本实现**（脚本在后续阶段编写）。

---

## 1. 测试目标

### 1.1 作业要求对照

| 要求（`Agent.md`） | 本计划对应 |
|--------------------|------------|
| 对 ≥4 种数据库进行性能测试 | 覆盖 **MySQL、PostgreSQL、Redis、SQLite、LevelDB** 共 5 种 |
| 使用工业界/学术界广泛使用的工具 | 统一使用 **YCSB 0.17.0** |
| 尽可能用一种工具测多种系统 | 五种库均通过 YCSB 各 binding 或等价方案压测 |
| 指标含并发、吞吐量、时延 | 见 §4 场景设计；采集字段见 §7 |
| Docker 隔离，不与 Windows 宿主机冲突 | 数据库与 YCSB 均在 Compose 网络内运行 |
| 提交《测试计划》《测试报告》、测试脚本 | 本文档 + 后续 `test-report.md` + `scripts/` |

### 1.2 测试目的

1. **横向对比**：在相同 Workload、相同数据规模下，比较五种存储的吞吐量与时延差异。  
2. **并发扩展**：观察 `-threads` 从 1 → 100 变化时，吞吐是否线性扩展、时延如何恶化。  
3. **场景差异**：在读多（B）、混合（A）、读改写（F）场景下对比各库适用性。  
4. **原因分析（报告阶段）**：结合各库架构（InnoDB、WAL、内存 KV、嵌入式锁、LSM 等）解释结果并给出调优方向。

---

## 2. 测试范围

### 2.1 被测系统

| 编号 | 系统 | 类型 | YCSB 访问方式 | 配置文件（已规划） |
|------|------|------|---------------|-------------------|
| DB-1 | MySQL 8.0 | 关系型 OLTP | `jdbc` → `mysql:3306` | `scripts/mysql/ycsb.properties` |
| DB-2 | PostgreSQL 16 | 关系型 OLTP | `jdbc` → `postgres:5432` | `scripts/postgres/ycsb.properties` |
| DB-3 | Redis 7 | 内存 KV | `redis` → `redis:6379` | `scripts/redis/ycsb.properties` |
| DB-4 | SQLite 3 | 嵌入式 SQL | `jdbc`（SQLite JDBC）→ 卷 `/data/sqlite` | `scripts/sqlite/ycsb.properties` |
| DB-5 | LevelDB | 嵌入式 LSM-KV | `rocksdb`（见 §2.3）→ 卷 `/data/leveldb` | `scripts/leveldb/ycsb.properties` |

### 2.2 不在范围内

- 宿主机直接安装数据库或 YCSB  
- 多库同时压测（避免争抢 Docker 主机 CPU/IO）  
- 生产级高可用、分片、集群模式  
- 除 YCSB 标准 Workload A/B/C/F 外的自定义业务负载  

### 2.3 实现说明（与配置文档的差异）

经环境验证，YCSB **0.17.0 官方发行版不含独立 `sqlite` / `leveldb` binding**，本实验采用以下等价方案，并在报告中注明：

| 文档原 binding | 实际方案 | 理由 |
|----------------|----------|------|
| `sqlite` | `jdbc` + SQLite JDBC 驱动 | 仍属 YCSB 统一工具链，访问同一数据文件 |
| `leveldb` | `rocksdb` binding，数据目录挂载至 `/data/leveldb` | RocksDB 同为嵌入式 LSM-KV，行为接近 LevelDB 测试目标 |

---

## 3. 测试环境

### 3.1 架构

```
Windows 宿主机（Docker Desktop 27.x）
└── db-perf-test（Compose 项目）
    ├── db_test_net（172.28.0.0/16）
    │   ├── dbtest-mysql / postgres / redis     ← 常驻，healthy 后压测
    │   ├── dbtest-sqlite-data / leveldb-data   ← 数据卷占位容器
    │   └── dbtest-ycsb                         ← profiles: tools，按需 run --rm
    ├── 命名卷：mysql_data, postgres_data, redis_data, sqlite_data, leveldb_data
    └── 目录：database-test/scripts/、results/
```

YCSB 镜像构建目录：`../YCSB/`（与 `database-test/` 同级）。

### 3.2 前置条件

| 检查项 | 命令/标准 |
|--------|-----------|
| Docker 可用 | `docker compose version` 正常 |
| 五库容器 healthy | `docker compose ps` 全部 `(healthy)` |
| YCSB 镜像已构建 | `docker compose --profile tools build ycsb` 成功 |
| `.env` 已配置 | 从 `.env.example` 复制，密码不入库 |
| JDBC 表已就绪 | MySQL/PostgreSQL 存在 `usertable`（见 §5.2） |

### 3.3 统一基准参数（横向对比不变量）

| 参数 | 值 | 说明 |
|------|-----|------|
| `recordcount` | 100000 | load 阶段预加载记录数 |
| `operationcount` | 100000 | run 阶段操作数 |
| `fieldcount` | 10 | 默认字段数 |
| `fieldlength` | 100 | 每字段 100 字节 |
| `insertorder` | hashed | YCSB 默认 |
| `-s` | 开启 | 输出分项统计 |

**对比规则：** 仅改变 `-threads` 或 Workload 类型时，方可横向比较；禁止同时改变数据规模与并发。

---

## 4. 指标与场景设计

### 4.1 三类核心指标

| 指标 | YCSB 参数 / 输出 | 测试场景 |
|------|------------------|----------|
| **并发数** | `-threads` | Workload **A**，固定 record/operation count，threads = **1 / 10 / 50 / 100** |
| **吞吐量** | `[OVERALL] Throughput(ops/sec)` | 同上，绘制 threads–ops/sec 曲线 |
| **时延** | `AverageLatency`、`95thPercentileLatency`、`99thPercentileLatency`（单位 **μs**，报告换算 ms） | Workload **A** 或 **F**，**threads=50**，记录 READ/UPDATE 分项 |

### 4.2 Workload 选用

| Workload | 读写比例 | 用途 |
|----------|----------|------|
| **A** | 50% 读 / 50% 更新 | 主对比场景；并发扩展曲线 |
| **B** | 95% 读 / 5% 更新 | 读多写少横向对比 |
| **F** | 50% 读 / 50% RMW | 读-改-写，时延敏感场景 |

Workload 定义文件：`$YCSB_HOME/workloads/workloada|b|f`（容器内自带）。

---

## 5. 测试流程

### 5.1 总体流程

```
环境检查 → 单库准备 → load → run（多组参数）→ 保存结果 → 下一库
```

每种数据库独立完成 **1 次 load + 多次 run** 后再切换下一库。

### 5.2 分库准备步骤

| 数据库 | 准备内容 |
|--------|----------|
| **MySQL** | 确认库 `ycsb_test`、用户 `ycsb`；创建 `usertable`（YCSB JDBC 不自动建表） |
| **PostgreSQL** | 同上；注意 PostgreSQL 字段名小写兼容 |
| **Redis** | 确认 `requirepass` 与 `.env` 一致；关注 `maxmemory 512mb`，load 失败时减小 `recordcount` |
| **SQLite** | 确认卷 `/data/sqlite/ycsb_test.db` 可写；完整重测前删除库文件重建 |
| **LevelDB/RocksDB** | 确认卷 `/data/leveldb` 可写；完整重测前清空目录 |

**MySQL / PostgreSQL 表结构（统一）：**

```sql
CREATE TABLE usertable (
  YCSB_KEY VARCHAR(255) PRIMARY KEY,
  FIELD0 TEXT, FIELD1 TEXT, FIELD2 TEXT, FIELD3 TEXT, FIELD4 TEXT,
  FIELD5 TEXT, FIELD6 TEXT, FIELD7 TEXT, FIELD8 TEXT, FIELD9 TEXT
);
```

### 5.3 单库执行阶段

| 阶段 | 命令形态 | 作用 |
|------|----------|------|
| **load** | `ycsb load <db> -P scripts/<db>/ycsb.properties -P workloads/workloada -p recordcount=100000` | 导入基准数据 |
| **run** | `ycsb run <db> ... -p operationcount=100000 -threads N -s` | 压测并输出指标 |

容器内执行入口（规划，脚本后续封装）：

```powershell
docker compose --profile tools run --rm --entrypoint sh ycsb -c '<ycsb 子命令>'
```

密码通过容器环境变量注入：`-p db.passwd=$MYSQL_PASSWORD`（或对应库密码变量），**不得写入 Git**。

### 5.4 推荐执行顺序

1. MySQL（JDBC，先验证链路）  
2. PostgreSQL（JDBC）  
3. Redis（网络 KV）  
4. SQLite（嵌入式 SQL）  
5. LevelDB/RocksDB（嵌入式 KV）  

同一时刻**只压一个库**。

---

## 6. 工具与职责

| 流程步骤 | 工具 | 功能 |
|----------|------|------|
| 环境编排 | **Docker Compose** | 启动/停止数据库容器；定义网络、卷、健康检查 |
| 镜像构建 | **Dockerfile**（`YCSB/`） | 编译 YCSB 0.17.0，打包 JDBC/Redis/RocksDB binding |
| 压测客户端 | **YCSB**（`bin/ycsb`） | 执行 load/run；输出 Throughput、Latency |
| 关系型连接 | **JDBC binding** + Connector/J、PostgreSQL JDBC、SQLite JDBC | MySQL/PostgreSQL/SQLite 读写 |
| KV 连接 | **Redis binding** | Hash 结构存储 YCSB 记录 |
| 嵌入式 KV | **RocksDB binding** | 本地目录读写（LevelDB 等价场景） |
| 配置管理 | **`scripts/*/ycsb.properties`** | 各库连接串、路径 |
| 变量与常量 | **`scripts/common.env`** | 公共基准参数、主机名、端口 |
| 结果落盘 | **`results/`** 目录 + 重定向 | 保存每次 run 的完整终端输出 |
| 连通性验证 | **`docker compose ps`**、临时 `mysql`/`redis-cli` 容器 | 压测前 health 检查 |
| 数据分析（报告阶段） | 表格 / 图表（Excel、Python 等） | 横向对比、曲线绘制 |

---

## 7. 测试用例

### 7.1 用例矩阵

| 用例 ID | 数据库 | Workload | threads | 阶段 | 目的 | 预期输出 |
|---------|--------|----------|---------|------|------|----------|
| **TC-M01** | MySQL | A | 1 | run | 单线程基线 | Throughput, Avg/P95/P99 |
| **TC-M02** | MySQL | A | 10 | run | 低并发 | 同上 |
| **TC-M03** | MySQL | A | 50 | run | 中并发 | 同上 |
| **TC-M04** | MySQL | A | 100 | run | 高并发 | 同上 |
| **TC-M00** | MySQL | A | — | load | 数据加载 | INSERT Return=OK |
| **TC-P01~P04** | PostgreSQL | A | 1/10/50/100 | run | 并发扩展 | 同 TC-M |
| **TC-P00** | PostgreSQL | A | — | load | 数据加载 | 同 TC-M00 |
| **TC-R01~R04** | Redis | A | 1/10/50/100 | run | 并发扩展 | 同 TC-M |
| **TC-R00** | Redis | A | — | load | 数据加载 | 同 TC-M00 |
| **TC-S01~S04** | SQLite | A | 1/10/50/100 | run | 嵌入式 SQL | 同 TC-M；高 threads 预期锁等待 |
| **TC-S00** | SQLite | A | — | load | 数据加载 | 同 TC-M00 |
| **TC-L01~L04** | LevelDB* | A | 1/10/50/100 | run | 嵌入式 KV | 同 TC-M |
| **TC-L00** | LevelDB* | A | — | load | 数据加载 | 同 TC-M00 |
| **TC-ALL-B** | 全部 | B | 50 | run | 读多场景对比 | 五库 Throughput 对比 |
| **TC-ALL-F** | 全部 | F | 50 | run | RMW 时延对比 | READ/UPDATE 分项时延 |

\* LevelDB 用例实际执行 `rocksdb` binding，数据目录为 `/data/leveldb`。

### 7.2 用例统计

| 类型 | 数量 |
|------|------|
| load 用例 | 5（每库 1 次） |
| run 用例（Workload A，4 档并发） | 5 × 4 = **20** |
| run 用例（Workload B/F，各 1 次/库） | 5 × 2 = **10** |
| **合计 run** | **30** |
| **合计 load+run 执行次数** | **35** |

### 7.3 通过准则（单用例）

| 准则 | 说明 |
|------|------|
| load 成功 | 无 ERROR；INSERT Return=OK 数量 = recordcount |
| run 成功 | 进程退出码 0；输出含 `[OVERALL] Throughput(ops/sec)` |
| 结果已保存 | `results/` 下存在对应用例 ID 命名的文本文件 |
| 环境未污染 | 未在宿主机安装额外 DB/YCSB；未修改 Windows 全局环境 |

---

## 8. 脚本规划（待实现）

> 以下仅为**规划路径与职责**，本阶段不编写代码。

```
database-test/scripts/
├── common.env                 # 公共变量（已有）
├── lib/
│   └── load-env.ps1           # 从 ../.env 加载环境变量（规划）
├── mysql/
│   ├── ycsb.properties        # 已有
│   ├── init-table.sql         # usertable DDL（规划）
│   ├── load.ps1               # 封装 load（规划）
│   └── run.ps1                # 封装 run，参数：threads、workload（规划）
├── postgres/
│   ├── ycsb.properties
│   ├── init-table.sql
│   ├── load.ps1
│   └── run.ps1
├── redis/
│   ├── ycsb.properties
│   ├── load.ps1
│   └── run.ps1
├── sqlite/
│   ├── ycsb.properties
│   ├── reset-data.ps1         # 清空库文件（规划）
│   ├── load.ps1
│   └── run.ps1
├── leveldb/
│   ├── ycsb.properties
│   ├── reset-data.ps1         # 清空目录（规划）
│   ├── load.ps1
│   └── run.ps1
└── run-all.ps1                # 按 §5.4 顺序批量执行（规划，可选）
```

**脚本设计原则：**

1. 所有 YCSB 命令经 `docker compose --profile tools run --rm` 执行。  
2. 密码从 `.env` 注入，脚本内 `-p db.passwd=$ENV:...`。  
3. run 输出重定向至 `results/<用例ID>-<时间戳>.txt`。  
4. 脚本顶部检查 `docker compose ps` 健康状态，不健康则退出。

---

## 9. 数据采集与记录

### 9.1 每次 run 必须记录

| 字段 | 来源 |
|------|------|
| 用例 ID | 测试计划 |
| 数据库 / binding | 配置 |
| Workload | workloada/b/f |
| threads | 命令行 |
| recordcount / operationcount | 命令行 |
| Throughput (ops/sec) | `[OVERALL]` |
| Avg / P95 / P99 Latency (μs) | `[OVERALL]` 或 `[READ]`/`[UPDATE]` |
| RunTime (ms) | `[OVERALL]` |
| 原始日志路径 | `results/` 文件名 |

### 9.2 结果文件命名（规划）

```
results/
├── TC-M00-load-20260530.txt
├── TC-M01-run-t1-20260530.txt
├── TC-M02-run-t10-20260530.txt
└── ...
```

---

## 10. 风险与应对

| 风险 | 影响 | 应对 |
|------|------|------|
| Redis 内存不足导致 evict | load 失败 | 减小 recordcount 或临时调大 compose 中 maxmemory |
| SQLite 写锁竞争 | 高 threads 吞吐不升反降 | 报告中作为嵌入式特性分析，不视为失败 |
| Docker 资源争用 | 结果波动大 | 单库压测；压测前关闭无关容器 |
| JDBC 表未创建 | load INSERT 失败 | 执行 `init-table.sql` 纳入脚本前置步骤 |
| LevelDB 无官方 binding | 与文档描述不一致 | 使用 RocksDB binding，报告中说明等价关系 |
| 网络拉取镜像失败 | 构建中断 | 使用 MCR 基础镜像 + Maven 阿里云镜像（已实现于 Dockerfile） |

---

## 11. 进度安排（建议）

| 阶段 | 内容 | 产出 |
|------|------|------|
| **阶段 0**（已完成） | Docker 五库 + YCSB 镜像 + properties | 环境可试跑 |
| **阶段 1** | 编写各库 load/run 脚本、init-table | 可重复执行用例 |
| **阶段 2** | 按 §7 矩阵执行全部用例 | `results/` 原始数据 |
| **阶段 3** | 撰写《测试报告》 | 对比分析、调优建议、成员贡献 |

---

## 12. 与《测试报告》的衔接

《测试报告》将基于本文档用例，包含：

1. 各用例 **实际运行结果**（表格 + 曲线）；  
2. **横向对比**（五库 × 并发 / Workload）；  
3. **差异原因分析**（架构、IO、锁、内存策略等）；  
4. **可能的调优方案**（如 MySQL buffer pool、Redis maxmemory、SQLite WAL 等）；  
5. **小组成员贡献与比例**。

---

## 13. 参考文档

- [`Agent.md`](Agent.md) — 作业要求与交付物  
- [`database-settings.md`](database-settings.md) — 数据库容器部署与验证  
- [`YCSB-settings.md`](YCSB-settings.md) — YCSB 容器、binding、命令模板  
- [YCSB Core Properties](https://github.com/brianfrankcooper/YCSB/wiki/Core-Properties)  
- [YCSB Workloads](https://github.com/brianfrankcooper/YCSB/wiki/Core-Workloads)

---

*文档版本：v0.1 | 状态：测试方案（脚本未实现） | 项目：db-perf-test*
