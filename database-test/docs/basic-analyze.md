# 全量性能测试分析报告（按指标分类）

> **依据：** [`Agent.md`](Agent.md) 第 8 条、[`test-plan.md`](test-plan.md) §4  
> **执行命令：** `.\scripts\run-all.ps1`  
> **执行时间：** 2026-05-31 16:13:05 ~ 16:57:46（约 **45 分钟**）  
> **结论：** **35/35** 用例全部通过（5×load + 30×run）  
> **原始日志：** [`results/run-all-20260531-161305.log`](../results/run-all-20260531-161305.log)  
> **结构化指标：** [`results/analysis-metrics.json`](../results/analysis-metrics.json)

---

## 0. 测试配置（不变量）

| 参数 | 值 |
|------|-----|
| 工具 | YCSB 0.17.0 |
| `recordcount` / `operationcount` | **100000** |
| Workload A 并发档 | **1 / 10 / 50 / 100** |
| Workload B / F 并发 | **50** |
| 字段 | fieldcount=10, fieldlength=100（YCSB 默认） |
| 顺序 | MySQL → PostgreSQL → Redis → SQLite → LevelDB(RocksDB) |

---

# 一、并发数（Concurrency）

**对应设计：** test-plan §4.1 — 通过 YCSB `-threads` 改变客户端并发，在 Workload **A**（50% 读 / 50% 更新）下观察系统随并发变化的行为。

## 1.1 用例与变量

| 用例系列 | 变量（并发数） | 固定条件 |
|----------|----------------|----------|
| TC-*01~04 | threads = 1 / 10 / 50 / 100 | Workload A，10 万 ops |
| TC-*-B / TC-*-F | threads = 50 | Workload B（95% 读）或 F（RMW） |

## 1.2 Workload A 并发扩展（吞吐 ops/s）

| 数据库 | t=1 | t=10 | t=50 | t=100 | 峰值档位 |
|--------|----:|-----:|-----:|------:|----------|
| MySQL | 531 | 2,239 | **4,082** | 1,192 | t=50 |
| PostgreSQL | 1,980 | 6,430 | **9,756** | 8,161 | t=50 |
| Redis | 10,573 | 22,002 | 20,956 | **22,841** | t=100 |
| SQLite | **582** | 492 | 425 | 355 | t=1 |
| LevelDB (RocksDB) | 34,329 | 25,694 | 33,580 | **34,341** | t=100 |

## 1.3 并发维度分析

**MySQL**  
- 1→10→50 吞吐随并发近似线性上升（531→4082，约 **7.7×**）。  
- **t=100 回落至 1192 ops/s**，高并发下 InnoDB 锁竞争、连接与 redo 刷盘成为瓶颈，出现“扩展拐点”。

**PostgreSQL**  
- 扩展曲线最平滑：1→50 提升至约 **4.9×**（1980→9756）。  
- t=100 略降至 8161，仍远高于 MySQL 同档，MVCC 读与连接池在本环境中扩展性更好。

**Redis**  
- 低并发已具备高基线（t=1 即 **10573 ops/s**）。  
- t=10 后吞吐稳定在 **2.1~2.3 万 ops/s**；单线程模型下多客户端主要体现为排队，而非线性加速。

**SQLite**  
- **并发越高吞吐越低**（582→355），典型单写者锁 + `SQLITE_BUSY` 重试。  
- t=50/t=100 日志中大量 `database is locked`，说明多线程客户端与嵌入式锁模型不匹配。

**LevelDB (RocksDB binding)**  
- 各档维持 **2.6~3.4 万 ops/s**，对并发不敏感（LSM 顺序写 + 本地盘）。  
- 嵌入式 KV 在本 Docker 卷环境下扩展性最好。

## 1.4 小结（并发）

| 结论 | 说明 |
|------|------|
| 能线性扩展 | PostgreSQL（至 t=50）、Redis（低基数已高） |
| 中等扩展后回落 | MySQL（t=50 峰值，t=100 退化） |
| 反扩展 | SQLite（线程越多越慢） |
| 高并发不敏感 | LevelDB/RocksDB（吞吐平台化） |

---

# 二、吞吐量（Throughput）

**对应设计：** test-plan §4.1 — 采集 `[OVERALL] Throughput(ops/sec)`，用于横向对比与场景对比。

## 2.1 Load 阶段（INSERT，单线程）

| 数据库 | 吞吐 (ops/s) | 耗时 | 用例 |
|--------|-------------:|-----:|------|
| LevelDB | **61,425** | 1.6 s | TC-L00 |
| Redis | 4,818 | 20.8 s | TC-R00 |
| PostgreSQL | 1,432 | 69.8 s | TC-P00 |
| MySQL | 277 | 360.7 s | TC-M00 |
| SQLite | 228 | 438.0 s | TC-S00 |

**分析：** Load 为纯写入。RocksDB LSM 批量写入最快；Redis 内存 INSERT 次之；JDBC 关系型与 SQLite 受 SQL 解析、事务与 Docker 卷 IO 限制，MySQL/SQLite 加载 **10 万条约 6~7 分钟**。

## 2.2 Run 阶段 — Workload A（混合读写，取各库峰值）

| 排名 | 数据库 | 峰值吞吐 (ops/s) | 档位 |
|------|--------|------------------:|------|
| 1 | LevelDB | 34,341 | t=100 |
| 2 | Redis | 22,841 | t=100 |
| 3 | PostgreSQL | 9,756 | t=50 |
| 4 | MySQL | 4,082 | t=50 |
| 5 | SQLite | 582 | t=1 |

## 2.3 Run 阶段 — 分场景对比（threads=50）

| 数据库 | Workload A (50/50) | Workload B (95/5 读) | Workload F (RMW) |
|--------|-------------------:|---------------------:|-----------------:|
| MySQL | 4,082 | **13,224** | 3,798 |
| PostgreSQL | 9,756 | **21,053** | 9,099 |
| Redis | 20,956 | 18,904 | 13,812 |
| SQLite | 425 | **2,770** | 475 |
| LevelDB | 33,580 | **75,758** | 31,427 |

**分析：**

- **读多场景 (B)** 所有库吞吐均高于混合场景 A（写比例下降），PostgreSQL B 达 **21053 ops/s**，LevelDB B 达 **75758 ops/s**。
- **RMW 场景 (F)** Redis/LevelDB 仍维持万级；MySQL F 仅 **3798**；SQLite F **475**，写放大 + 锁等待严重。
- **Redis** 在 B 与 A 接近，F 略降，符合“读改写”多一次内存访问的开销。

## 2.4 小结（吞吐）

| 类型 | 领先者 | 落后者 |
|------|--------|--------|
| 纯写入 Load | LevelDB >> Redis >> PG >> MySQL ≈ SQLite | SQLite/MySQL JDBC |
| 混合 Run | LevelDB、Redis | SQLite |
| 读多 Run | LevelDB B、PostgreSQL B | SQLite |
| 同盘横向 | PG 约为 MySQL 的 **2.4×**（A, t=50） | — |

---

# 三、时延（Latency）

**对应设计：** test-plan §4.1 — 使用 `AverageLatency`、`95thPercentileLatency`、`99thPercentileLatency`（μs，报告换算 ms），分项 READ / UPDATE。

## 3.1 Workload A，threads=50（标准对比点）

单位：**ms**（由 μs ÷ 1000）

| 数据库 | READ avg | READ P99 | UPDATE avg | UPDATE P99 | 吞吐 (ops/s) |
|--------|---------:|---------:|-----------:|-----------:|-------------:|
| LevelDB | 0.05 | 0.26 | 2.25 | 6.33 | 33,580 |
| Redis | 2.28 | 5.90 | 2.26 | 5.86 | 20,956 |
| PostgreSQL | 0.66 | 2.91 | 7.25 | 102.66 | 9,756 |
| MySQL | 1.09 | 7.69 | 21.37 | **217.98** | 4,082 |
| SQLite | **27.47** | **1131.52** | **51.72** | **2039.81** | 425 |

## 3.2 Workload B / F，threads=50（场景化时延）

### READ 平均时延 (ms)

| 数据库 | A | B (95% 读) | F (RMW) |
|--------|--:|-----------:|--------:|
| MySQL | 1.09 | 1.78 | 1.13 |
| PostgreSQL | 0.66 | 1.07 | 0.69 |
| Redis | 2.28 | 2.55 | 2.35 |
| SQLite | 27.47 | 8.24 | 16.38 |
| LevelDB | 0.05 | 0.12 | 0.07 |

### UPDATE 平均时延 (ms)

| 数据库 | A | B | F |
|--------|--:|--:|--:|
| MySQL | 21.37 | 29.73 | 22.12 |
| PostgreSQL | 7.25 | 11.49 | 7.06 |
| Redis | 2.26 | 2.57 | 2.34 |
| SQLite | 51.72 | 51.43 | 38.21 |
| LevelDB | 2.25 | 4.73 | 2.71 |

## 3.3 尾延迟（P99）关注点

| 现象 | 代表数据 | 可能原因 |
|------|----------|----------|
| MySQL UPDATE P99 极高 | A,t=50: **218 ms**；t=100: **1788 ms** | InnoDB 行锁、刷盘、100 线程锁等待 |
| PostgreSQL UPDATE P99  spike | A,t=50: **103 ms**；t=100: **351 ms** |  Checkpoint / WAL 与并发 UPDATE |
| SQLite READ/UPDATE P99 秒级 | A,t=100: READ **2232 ms**, UPDATE **2537 ms** | 单写锁、busy 重试队列 |
| Redis / LevelDB P99 可控 | 多数 < **11 ms** | 内存或本地 LSM，无网络 SQL 栈 |

## 3.4 时延维度分析

1. **读路径：** PostgreSQL / LevelDB 平均 READ **< 1 ms**；Redis ~2 ms；MySQL ~1 ms；SQLite 在并发下 READ 平均被锁等待拉高至 **27 ms**（P99 更极端）。
2. **写路径：** UPDATE 是关系型与 SQLite 的主要成本；MySQL UPDATE 平均约为 PostgreSQL 的 **3×**，P99 约为 **2× 以上**。
3. **读写比影响：** Workload B 下 SQLite READ 平均降至 **8.2 ms**（仍高于其他库），说明读多可缓解但无法消除锁竞争。
4. **RMW (F)：** 与 A 相比，Redis/LevelDB 时延变化不大；MySQL/PostgreSQL UPDATE 时延与 A 同级，说明瓶颈仍在写路径而非读。

## 3.5 小结（时延）

| 结论 | 详情 |
|------|------|
| 最低延迟 | LevelDB（亚 ms 级 READ） |
| 均衡 | Redis（读写 ~2 ms 对称） |
| OLTP 可用 | PostgreSQL（读快、写可接受） |
| 写敏感 | MySQL（高并发 UPDATE 尾延迟陡升） |
| 不可用高并发写 | SQLite（P99 达秒级） |

---

# 四、综合对照（Agent.md 第 8 条）

| 指标 | 是否覆盖 | 证据 |
|------|----------|------|
| **并发数** | ✅ | Workload A：1/10/50/100 四档；B/F @50 |
| **吞吐量** | ✅ | 全部 35 用例含 `[OVERALL] Throughput` |
| **时延** | ✅ | READ/UPDATE 的 avg / P95 / P99（`-s` 分项） |
| **分场景** | ✅ | A=混合+扩展，B=读多吞吐，F=RMW 时延 |

---

# 五、横向差异与调优方向（简要）

| 数据库 | 主要特征 | 可能原因 | 调优方向 |
|--------|----------|----------|----------|
| **MySQL** | t=50 吞吐峰值，t=100 回落；UPDATE P99 高 | InnoDB 锁、redo、Docker IO | 调 `innodb_buffer_pool`、刷盘策略；降低 threads 或分区 |
| **PostgreSQL** | 扩展性与吞吐均衡最佳（关系型） | MVCC、高效 WAL | 继续优化 shared_buffers、checkpoint |
| **Redis** | 万级 ops/s，低 ms 时延 | 纯内存 | 关注 maxmemory/eviction；持久化未开时延迟最低 |
| **SQLite** | 反扩展、秒级 P99 | 单写锁、JDBC 嵌入式 | 仅低并发；WAL 模式、批量事务、或减少 threads |
| **LevelDB/RocksDB** | 吞吐/时延双优 | 本地 LSM | 正式 LevelDB 场景注意 binding 差异说明 |

---

# 六、附录

## 6.1 用例清单（本次 run-all）

| 库 | Load | Run A (t=1/10/50/100) | Run B | Run F |
|----|------|------------------------|-------|-------|
| MySQL | TC-M00 | TC-M01~04 | TC-M-B | TC-M-F |
| PostgreSQL | TC-P00 | TC-P01~04 | TC-P-B | TC-P-F |
| Redis | TC-R00 | TC-R01~04 | TC-R-B | TC-R-F |
| SQLite | TC-S00 | TC-S01~04 | TC-S-B | TC-S-F |
| LevelDB | TC-L00 | TC-L01~04 | TC-L-B | TC-L-F |

结果文件命名：`results/TC-*-20260531-16*.txt`（同批次时间戳 161307~165746）。

## 6.2 已知限制

- Windows + Docker Desktop 虚拟化与卷 IO 影响绝对值，宜作**相对横向对比**。
- SQLite 高并发出现大量 `SQLITE_BUSY`，属预期行为，不应与 Redis/LevelDB 直接比绝对吞吐。
- LevelDB 使用 **RocksDB binding**，报告与 plan 中需保持一致表述。

## 6.3 复现与分析命令

```powershell
cd D:\DBTest\database-test
.\scripts\run-all.ps1                    # 全量（约 45 min）
.\scripts\analyze-results.ps1            # 解析 results/ → analysis-metrics.json
```

---

*报告生成自 `run-all.ps1` 全量执行结果；冒烟测试见历史版本说明（1000 条快速验证）。*
