# Pomodoro408 任务清单（TASKS.md）

> 按 `PRD.md` 与 `TechStack.md` 章节顺序拆分；续跑以本文件为准，逐条完成、测试、过审、提交。

## 假设记录
- 本机环境已确认：OpenJDK 17 可用（Maven 默认运行在 Java 27，执行 `mvn test` 时显式指定 JDK 17 `JAVA_HOME`）；Swift 6.4.2 可用；未安装完整 Xcode.app、`xcodegen`、`docker`。
- 无 Xcode/Docker 时：`Pomodoro408App`、`Pomodoro408Widgets`、`ios/project.yml` 与 `deploy/*` 做严格静态审查并在交付验收表注明未验证边界。
- 当前 git 仓库未配置 remote，每条完成后执行本地 `git commit`。
- Spring Boot 版本取 `3.5.7`，Spring AI BOM 取 `1.1.0`（若 Maven Central 补丁版本有差异，以实际可解析的最新 `1.1.x` 稳定版为准并记录）。

## 执行清单

- [x] **T01：后端工程骨架、SQLite/Flyway 迁移、统一鉴权与错误映射**
  - `backend/pom.xml`、`application.yml`、`V1__init.sql`（`sync_sequence`、`study_tasks`、`study_sessions` 及索引）
  - SQLite 初始化（HikariCP 单连接、`foreign_keys`/`busy_timeout`/`WAL`）、非测试 profile 强制校验 `APP_API_TOKEN`
  - `BearerTokenAuthFilter`（放行 `GET /actuator/health`，常量时间比对校验 `/api/v1/**`、`/mcp` 与 `/mcp/**`）、`GET /api/v1/ping`
  - 领域枚举、`UtcTime`（24 字符固定宽度 UTC 毫秒）、`PatchField<T>` 三态包装、统一错误响应与错误码映射
  - 测试：迁移、SQLite PRAGMA、鉴权（`/actuator/health` 200、`/api/v1/ping` 401/200、`/mcp` 无/错 Token 401）、非测试 profile 空 Token 启动失败

- [ ] **T02：后端 Repository 与任务/学习记录 REST CRUD**
  - `SyncSequenceRepository`、`StudyTaskRepository`、`StudySessionRepository`（`JdbcClient`）
  - `StudyTaskService`、`StudySessionService`（校验、任务自动贡献计数规则、软删除墓碑语义）
  - `StudyTaskController`（`/api/v1/tasks` 排序与 CRUD）、`StudySessionController`（`/api/v1/sessions` 稳定排序、分页、过滤与 CRUD）
  - 测试：CRUD、同 `startedAt` 稳定翻页、PATCH 省略保留与显式 `null` 清空、任务计数自动增减、软删除 404

- [ ] **T03：后端增量双向同步接口（`POST /api/v1/sync`）**
  - `SyncService` 与 `SyncController`
  - 单事务先 `tasks` 后 `sessions`；快钟拦截（`+5m` → `400 CLOCK_SKEW_TOO_LARGE`）；单条错误 `400 SYNC_ITEM_ERROR`；软删除永久墓碑不复活；LWW 冲突返回服务端权威行；返回 `(lastSyncSeq, latestSyncSeq]` 变更与冲突权威行
  - 测试：`syncSeq` 同毫秒连续写、空拉取后立即写、重启继续拉取（临时文件库）、快钟拦截、墓碑不复活、LWW 冲突、双端离线同任务完成计数为 2、重传仍为 2 与软删除扣减为 1

- [ ] **T04：后端统计与弱项分析接口（`/api/v1/stats/summary` 与 `/api/v1/stats/weakness`）**
  - `StatsService` 与 `StatsController`
  - 左闭右开自然日区间（默认 `Asia/Shanghai`，非法时区 `400 INVALID_TIMEZONE`）、跨午夜按 `startedAt` 归属、ISO-8601 周一起始
  - `summary`（总有效时长、完成番茄数、中断次数、中断率含 `MANUAL` 不计分母与零分母 0.0、四科占比与单独 `GENERAL`、按日汇总）
  - `weakness`（近 `days` 天 1~365 四科时长、占比、平均单次时长、中断率、未完成与已逾期任务数、投入最少科目）
  - 测试：跨午夜、四科占比分母、中断率边界、非法时区、弱项报告

- [ ] **T05：后端原生 Streamable HTTP MCP Server（9 Tools + 1 Resource）与真实 HTTP 握手验收**
  - 注册 9 个同步 `@Tool`（`get_study_summary`、`list_study_sessions`、`log_study_session`、`update_study_session`、`delete_study_session`、`list_study_tasks`、`create_study_task`、`update_study_task`、`get_subject_weakness_report`），实现 `log_study_session` 的 `clientRequestId` 幂等与 `IDEMPOTENCY_CONFLICT`
  - 注册只读 Resource `pomodoro408://subjects`
  - 测试：真实 HTTP 客户端完整走通 `initialize` → `notifications/initialized` → `tools/list` → 全部 9 个 Tool 读写/幂等/错误 → `resources/list` 与 `resources/read`

- [ ] **T06：iOS 核心包 `Pomodoro408Core` 与单元测试**
  - `ios/Pomodoro408Core/Package.swift`（纯 Foundation）
  - `Models/`（科目、DTO、24 字符 UTC 毫秒编解码）
  - `Timer/`（`ActiveTimerState` 与可注入时钟状态机：暂停/恢复/跨夜到期/暂停中重启/墙钟回拨/同 `sessionId` 幂等结算）
  - `Sync/`（串行同步引擎：`(id, localRevision)` 防吞编辑、上传成功断线重传幂等、4xx/5xx 分级重试、HTTP 抽象）
  - `Stats/`（本地统计聚合、连续打卡天数、四科分布、每日趋势、中断率与任务自动计数）
  - 测试：`cd ios/Pomodoro408Core && swift test` 全部通过

- [ ] **T07：iOS 应用、Live Activity 共享属性、Widget 扩展与 `ios/project.yml`**
  - `ios/Shared/PomodoroActivityAttributes.swift`
  - `ios/Pomodoro408App/`（SwiftData 模型、Keychain、Live Activity 管理、同步协调、五大 Tab UI、Info.plist Debug ATS 与 Live Activities 配置）
  - `ios/Pomodoro408Widgets/`（锁屏与灵动岛 Live Activity 视图及 WidgetBundle）
  - `ios/project.yml`（XcodeGen 声明 `Pomodoro408App`、`Pomodoro408Widgets`、`Pomodoro408Core` 及共享属性）

- [ ] **T08：容器部署文件、环境变量样例与 README**
  - `deploy/Dockerfile`（多阶段构建、Alpine JRE、非 root、`/data` 可写）
  - `deploy/docker-compose.yml`（`./data:/data`、`APP_API_TOKEN`、`127.0.0.1:8080`）
  - `.env.example`、`README.md`（含本地运行、测试、Docker 部署、Nginx/Caddy `/mcp` 反代、iOS 构建说明）
