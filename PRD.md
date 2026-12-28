# Pomodoro408 产品需求文档（PRD）

## 1. 项目概述与目标

**Pomodoro408** 是一款面向个人 408（计算机学科专业基础综合）备考场景的 **iOS 原生番茄钟与学习时间管理系统**。

核心目标：
1. **iOS 本地优先**：专注计时、记录、复盘完全离线可用，数据持久化保存在本地（SwiftData），锁屏/切后台/杀进程恢复不丢时、不重复入账，支持灵动岛与锁屏 Live Activity。
2. **云端自动备份与双向同步**：自动将本地学习记录与备考任务同步至自建云端服务器（Java Spring Boot），换机可恢复，且能拉取云端变更。
3. **后端原生 MCP（读写完整版）**：后端直接暴露标准 Streamable HTTP MCP 端点，让 AI Agent 可以读取 408 各科学习数据做复盘分析，也能直接补录/修改学习记录、增删改查 408 备考计划，并同步回 iOS 端。

## 2. 范围边界（MVP）

### 2.1 包含范围
- 单用户个人自用（静态 Bearer Token 鉴权，不建设注册/登录/OAuth/多租户系统）。
- 408 专属科目分类体系与知识点标签。
- 番茄钟倒计时 + 正计时双模式，支持暂停、中断记录、提前完成、后台与杀进程精确校时。
- 锁屏 Live Activity 与灵动岛展示。
- 本地 SwiftData 离线存储 + 基于单调修订号的幂等增量双向同步引擎。
- 408 学习统计看板（日/周/近30天/总计、四科分布、中断率、每日趋势）。
- 408 备考待办任务管理（关联科目与预计番茄数，支持从任务一键开番茄）。
- Java Spring Boot 后端 REST API + 原生读写 MCP Server + SQLite 持久化 + Docker 部署文件。

### 2.2 明确不做（Out of Scope）
- 多用户账号系统、社交排行榜、好友联机自习室。
- iCloud / CloudKit 同步（统一走自建云端后端）。
- 软删除记录的“回收站恢复”功能（软删除墓碑永久保留，不复活）。
- 付费订阅、广告、营销推送、复杂主题商店。

---

## 3. 核心领域模型

### 3.1 408 科目枚举（Subject）
固定 5 个内置枚举值：
- `DS`：数据结构（Data Structures）
- `CO`：计算机组成原理（Computer Organization）
- `OS`：操作系统（Operating Systems）
- `CN`：计算机网络（Computer Networks）
- `GENERAL`：综合 / 真题 / 复盘

### 3.2 时间编码与时区规范
- 所有持久化与网络传输的时间戳统一为 **固定宽度 24 字符 UTC 毫秒格式**：`yyyy-MM-dd'T'HH:mm:ss.SSS'Z'`（确保 SQLite `TEXT` 字典序与时间序严格一致）。
- `dueDate` 为当地日历日期 `yyyy-MM-dd`。
- 统计接口统一使用左闭右开自然日区间 `[fromDate 00:00:00, (toDate + 1天) 00:00:00)`（默认时区 `Asia/Shanghai`），跨午夜记录按 `startedAt` 归属开始日；每周从周一开始（ISO-8601）。

### 3.3 学习记录（StudySession）
| 字段 | 类型 | 说明 |
| :--- | :--- | :--- |
| `id` | UUID String | 全局唯一主键（创建端生成，用于幂等去重） |
| `subject` | Subject Enum | 所属 408 科目 |
| `topicTag` | String (可选, ≤64字) | 二级知识点标签 |
| `taskId` | UUID String (可选) | 关联的备考任务 ID（任务软删除后保留该历史关联） |
| `mode` | Enum (`POMODORO`, `STOPWATCH`) | 倒计时番茄 / 正计时 |
| `status` | Enum (`COMPLETED`, `INTERRUPTED`, `MANUAL`) | 正常完成 / 中途打断 / 手动或 Agent 补录 |
| `plannedMinutes` | Int (≥0) | 计划时长（分钟；正计时或补录固定为 `0`） |
| `actualSeconds` | Int (≥1) | 实际有效专注秒数（扣除暂停时长） |
| `startedAt` | UTC 毫秒串 | 开始时间 |
| `endedAt` | UTC 毫秒串 | 结束时间（需满足 `endedAt >= startedAt`） |
| `interruptReason` | String (可选, ≤128字) | 中断原因（仅 `INTERRUPTED` 有意义） |
| `note` | String (可选, ≤500字) | 本次学习复盘备注 |
| `source` | Enum (`IOS`, `MCP`, `API`) | 记录来源 |
| `createdAt` | UTC 毫秒串 | 创建时间 |
| `updatedAt` | UTC 毫秒串 | 最后修改时间（LWW 冲突解决依据） |
| `deletedAt` | UTC 毫秒串 (可选) | 软删除时间，非空表示已删除（墓碑不可复活） |

### 3.4 备考任务（StudyTask）与番茄计数规则
| 字段 | 类型 | 说明 |
| :--- | :--- | :--- |
| `id` | UUID String | 全局唯一主键 |
| `title` | String (1~120字) | 任务名称 |
| `subject` | Subject Enum | 所属 408 科目 |
| `topicTag` | String (可选, ≤64字) | 章节/知识点标签 |
| `status` | Enum (`TODO`, `IN_PROGRESS`, `DONE`) | 任务状态 |
| `estimatedPomodoros` | Int (≥0) | 预计所需番茄数 |
| `manualPomodoroAdjustment` | Int (可正可负, 默认 0) | 人工/MCP 调整偏移量（可同步） |
| `completedPomodoros` | Int (派生只读, ≥0) | `max(0, autoCompletedPomodoros + manualPomodoroAdjustment)`，不直接作为可写同步字段，避免多端并发覆盖或重复计数 |
| `dueDate` | YYYY-MM-DD (可选) | 目标完成日期 |
| `note` | String (可选, ≤500字) | 备注 |
| `createdAt` | UTC 毫秒串 | 创建时间 |
| `updatedAt` | UTC 毫秒串 | 最后修改时间 |
| `deletedAt` | UTC 毫秒串 (可选) | 软删除时间（墓碑不可复活） |

**任务自动贡献计数规则表（`autoCompletedPomodoros`）**：
按所有 `taskId == task.id` 且 `deletedAt == null` 的唯一 `StudySession` 当前状态实时/汇总计算：
- `POMODORO` + `COMPLETED` → 计 **1**
- `STOPWATCH` + `COMPLETED` → 计 **1**
- `IOS` / `MCP` / `API` + `MANUAL` → 计 **1**
- 任意模式 + `INTERRUPTED` → 计 **0**
- 记录被软删除、改绑其他 `taskId`、或改为 `INTERRUPTED` → 自动减少对应贡献，无需人工维护计数。

---

## 4. 功能需求

### 4.1 后端服务与持久化
1. **统一鉴权**：
   - 公开健康检查：`GET /actuator/health`（不校验 Token）。
   - 受保护连通测试：`GET /api/v1/ping`（校验 Token，返回 `{"status":"ok","serverTime":"..."}`，供设置页验证连通性与 Token 正确性）。
   - 所有 `/api/v1/**` 与 `/mcp`（及 `/mcp/**`）均校验 `Authorization: Bearer <APP_API_TOKEN>`，失败返回 `401 Unauthorized`。
2. **增量双向同步（`POST /api/v1/sync`）**：
   - 服务端使用数据库持久化的全局单调递增修订号 `syncSeq`（`study_sessions` 与 `study_tasks` 共用同一序列），REST、MCP、Sync 每次有效写事务统一递增取号。
   - 客户端提交 `lastSyncSeq`（整数，首次同步传 `0`）以及本次待上传的 `tasks`、`sessions` 变更列表。
   - 服务端在单个事务内**先处理 `tasks` 再处理 `sessions`**，执行规则：
     - 校验客户端 `updatedAt` 不得超过服务端当前时间 + 5 分钟（否则整批报错 `400 CLOCK_SKEW_TOO_LARGE`）。
     - 已软删除的 UUID 为永久墓碑，普通 upsert 不得复活（返回服务端墓碑行覆盖客户端）。
     - LWW 规则：仅当 `incoming.updatedAt > existing.updatedAt` 时覆盖并分配新 `syncSeq`；若服务端更新更晚或相等，保留服务端权威行并将其放入响应返回给客户端。
   - 同一事务快照内返回 `(lastSyncSeq, latestSyncSeq]` 的全部变更（含软删除墓碑）以及上传冲突的权威行；响应中的 `serverTime` 仅用于展示。
3. **REST CRUD 与统计接口**：
   - `GET /api/v1/sessions`（稳定排序 `startedAt DESC, id ASC`，分页 `limit`/`offset`，过滤 `subject`/`status`/`fromDate`/`toDate`）、`POST /api/v1/sessions`、`PATCH /api/v1/sessions/{id}`、`DELETE /api/v1/sessions/{id}`（软删除）。
   - `GET /api/v1/tasks`（排序：`dueDate IS NULL ASC, dueDate ASC, updatedAt DESC, id ASC`）、`POST /api/v1/tasks`、`PATCH /api/v1/tasks/{id}`、`DELETE /api/v1/tasks/{id}`（软删除）。
   - `PATCH` 语义：可空字段**省略即保留原值，显式传 `null` 即清空**。
   - `GET /api/v1/stats/summary`：按 `fromDate`、`toDate`、`timezone` 返回总有效时长、完成番茄数、中断次数、中断率、408 四科（`DS`/`CO`/`OS`/`CN`）各自时长与占四科总时长比例、单独列出的 `GENERAL` 时长、按日汇总数组。
     - 中断率定义：`INTERRUPTED 次数 / (COMPLETED 次数 + INTERRUPTED 次数)`；`MANUAL` 不计入分母；分母为 0 时返回 `0.0`。
   - `GET /api/v1/stats/weakness`：按近 `days` 天（默认 14，范围 1~365）输出 408 四科投入时长、占比、平均单次时长、中断率、未完成任务数与已逾期任务数，并指出投入最少科目。

### 4.2 原生 MCP Server（读写完整版）
后端在同一 Spring Boot 进程内原生暴露 Streamable HTTP MCP 端点 `/mcp`，提供 9 个 Tools 与 1 个 Resource：

1. `get_study_summary`
   - 入参：`fromDate`（可选，默认今天）、`toDate`（可选，默认今天）、`timezone`（可选，默认 `Asia/Shanghai`）。
   - 返回：与 `/api/v1/stats/summary` 口径完全一致的结构化统计。
2. `list_study_sessions`
   - 入参：`subject`、`status`、`fromDate`、`toDate`、`limit`（默认 20，最大 100）、`offset`（默认 0）。
   - 返回：未软删除记录列表（`startedAt DESC, id ASC`）与总数。
3. `log_study_session`
   - 入参：`subject`（必填）、`actualMinutes`（必填，≥1）、`startedAt`（可选，默认 `now - actualMinutes`）、`topicTag`（可选）、`taskId`（可选）、`note`（可选）、`clientRequestId`（可选 UUID）。
   - 落库映射：`mode=POMODORO`、`status=MANUAL`、`source=MCP`、`plannedMinutes=0`、`actualSeconds=actualMinutes*60`、`endedAt=startedAt+actualSeconds`。
   - 幂等语义：若传 `clientRequestId` 则直接作为 `session.id`；相同参数重放返回原记录；同 ID 参数不同返回业务错误 `IDEMPOTENCY_CONFLICT`；重放已软删除记录返回错误且不复活。
   - 若关联有效 `taskId`，自动贡献计入该任务的 `completedPomodoros`（由统一计数规则计算，并推进 `syncSeq`）。
4. `update_study_session`
   - 入参：`id`（必填）、`subject` / `topicTag` / `actualMinutes` / `note`（可选，仅更新传入字段）。
   - 修改 `actualMinutes` 时同步重算 `actualSeconds = actualMinutes * 60` 与 `endedAt = startedAt + actualSeconds`。记录不存在或已软删除返回明确错误。
5. `delete_study_session`
   - 入参：`id`（必填）。软删除该记录并推进 `syncSeq`。
6. `list_study_tasks`
   - 入参：`subject`（可选）、`status`（可选）。返回未软删除任务列表（含实时计算后的 `completedPomodoros`）。
7. `create_study_task`
   - 入参：`title`（必填）、`subject`（必填）、`topicTag`（可选）、`estimatedPomodoros`（可选，默认 1）、`dueDate`（可选）、`note`（可选）。
8. `update_study_task`
   - 入参：`id`（必填）、`title` / `subject` / `topicTag` / `status` / `estimatedPomodoros` / `manualPomodoroAdjustment` / `dueDate` / `note` / `deleted`（布尔，true 表示软删除）。
9. `get_subject_weakness_report`
   - 入参：`days`（默认 14，范围 1~365）、`timezone`（默认 `Asia/Shanghai`）。

只读 MCP Resource：
- `pomodoro408://subjects`：返回 408 科目枚举、中文名称及常用章节参考字典（JSON）。

### 4.3 iOS 客户端功能
1. **专注计时页（TimerTab）**：
   - 选择 408 科目（记住上次选择）、可选知识点标签、可选关联未完成任务。
   - 模式切换：番茄倒计时（25 / 45 / 50 分钟快捷预设 + 自定义 1~180 分钟）和正计时（Stopwatch）。
   - **持久化活动状态（`ActiveTimerState`）与杀进程恢复**：
     - 每次开始、暂停、恢复立即持久化：`sessionId`（UUID）、`state`（`RUNNING`/`PAUSED`）、`mode`、`plannedSeconds`、`accumulatedSeconds`、`startedAt`、`segmentStartedAt`、`subject`、`topicTag`、`taskId`。
     - 切后台/杀进程恢复规则：
       - 若为倒计时且已过应到期时刻（`segmentStartedAt + remainingSeconds <= now`），严格按应到期时刻结算，不把超出时间计入学习时长；
       - 处于 `PAUSED` 时暂停期间不累加；
       - 检测到系统墙钟回拨（`now < segmentStartedAt`）时，当前段增量钳位为 0；
       - 结算时使用同一个 `sessionId` 幂等写入 `LocalStudySession` 并原子清除 `ActiveTimerState`，防止结算途中强杀导致重复入账。
   - **完成与中断**：倒计时自然结束或“提前完成”（有效时长 ≥ 60 秒）存为 `COMPLETED`；“中断放弃”选填中断原因，有效时长 ≥ 60 秒存为 `INTERRUPTED`，不足 60 秒直接丢弃。
   - **Live Activity & 灵动岛**：开始计时启动 ActivityKit Live Activity，展示科目、任务名与原生倒计时；用户手动关闭 Live Activity 不影响正常计时与落盘结算；后台倒计时到零后在下次打开 App 时按 `ActiveTimerState` 自动对账结算。
2. **学习记录页（HistoryTab）**：
   - 按本地日期倒序分组展示未删除记录，显示同步状态图标（已同步 / 待同步 / 失败）。
   - 支持手动补录（`status=MANUAL`）、点击编辑、左滑软删除。
3. **408 统计看板页（StatsTab）**：
   - 今日 / 本周 / 近30天 / 全部切换；核心指标卡（总时长、完成番茄数、中断率、连续打卡天数）；Swift Charts 四科分布图与每日趋势图。
   - 离线基于本地 SwiftData 实时聚合，口径与后端统计完全一致。
4. **备考任务页（TasksTab）**：
   - 按 408 科目分组/筛选，显示 `completedPomodoros / estimatedPomodoros` 与截止日期，支持增删改与“一键开始专注”。
5. **设置与同步页（SettingsTab）**：
   - 配置 Server Base URL 与 API Token（Token 存 Keychain）。
   - “测试连接”调用受保护的 `GET /api/v1/ping`，明确区分网络不可达与 `401` Token 错误。
   - 展示上次同步时间、当前待同步条数、最近错误信息；支持“立即同步”与“导出本地 JSON 备份”。
   - 已登录时，前台断网恢复自动补传待同步记录。云端完成照片笔记处理或自动制卡后通知前台刷新。回到前台补拉错过的更新。
   - **并发与防吞编辑**：同一时间仅允许一个同步请求在途；上传时携带每条记录的本地修订号快照 `(id, localRevision)`，收到响应后仅确认 `localRevision` 仍匹配的记录，保留同步期间新产生的本地编辑并在下一轮继续上传；响应合并、状态更新与游标推进在同一本地事务提交。

---

## 5. 验收标准（Acceptance Criteria）

1. **后端测试**：`cd backend && mvn test` 全部通过，覆盖：
   - 鉴权（`/actuator/health` 200、`/api/v1/ping` 与 `/mcp` 无/错 Token 401、正确 Token 200）；
   - 增量同步：`syncSeq` 同毫秒连续写、空拉取后立即写、服务重启继续拉取、客户端快钟拦截、软删除墓碑不复活、LWW 冲突返回权威行；
   - 任务计数：两端离线各完成一次同一任务同步后为 2、重传仍为 2、软删除其中一条后变为 1；
   - 统计与时区：跨午夜归属、四科占比分母、`MANUAL` 不计中断率、零分母返回 0；
   - 分页与 PATCH：同 `startedAt` 翻页稳定、PATCH 省略保留与显式 `null` 清空。
2. **MCP 真实握手验收**：使用真实 HTTP 客户端对 `POST /mcp` 执行完整流程 `initialize` → `notifications/initialized` → `tools/list` → 全部 9 个 Tool 的读写调用与幂等/错误处理 → `resources/list` 与 `resources/read`（`pomodoro408://subjects`）。
3. **iOS 核心包测试**：`cd ios/Pomodoro408Core && swift test` 全部通过，覆盖：
   - 计时器状态机（暂停、恢复、跨夜到期恢复、暂停中重启、结算途中退出重入幂等、墙钟回拨）；
   - 同步引擎（延迟响应期间本地再编辑不被吞、上传成功断线重传幂等、4xx 与 5xx 区分处理）；
   - 本地统计聚合与任务自动贡献计数。
4. **iOS 应用与 Widget 工程**：`ios/project.yml` 完整声明 `Pomodoro408App`（含 `NSSupportsLiveActivities` 与 Debug ATS 配置）和 `Pomodoro408Widgets`（共享 `PomodoroActivityAttributes.swift`）；若本机已安装 Xcode 则通过含扩展的 `xcodebuild` 验证，未安装时明确标明未验证边界并完成静态审查。
5. **容器部署验证**：`deploy/Dockerfile`、`deploy/docker-compose.yml`、`.env.example` 与 `README.md` 齐全；若本机有 Docker 则在最终 Alpine 镜像挂载文件库实测首次迁移与重启保留数据，无 Docker 时明确标注。

## 6. 已确认的复习卡独立实体与知识地图（2026-12-05）
- 复习卡支持独立创建、浏览、编辑、复习标记与删除。笔记库导入不产生学习时长或专注次数。
- 番茄记录生成的复习卡可关联来源学习记录。独立导入卡片的来源学习记录为空。
- 迁移现有卡片的 HTML、笔记与复习次数、状态、时间。学习记录保留原始计时事实。
- 计网知识地图提供图谱与思维导图，支持拖动、缩放与考点复习卡入口。目录按用户提供的计网脑图核对。
- 占位学习记录的清理须有可核验来源，1 分钟时长不能单独作为判断依据。
