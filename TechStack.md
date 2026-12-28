# Pomodoro408 技术架构文档（TechStack）

## 1. 仓库结构（Monorepo）

```text
pomodoro408/
├── PRD.md
├── TechStack.md
├── AGENTS.md
├── README.md
├── .gitignore
├── .env.example
├── backend/                         # Java 17 + Spring Boot 3.5 + 原生 MCP Server
│   ├── pom.xml
│   └── src/
│       ├── main/java/com/pomodoro408/
│       │   ├── Pomodoro408Application.java
│       │   ├── config/              # Bearer Token Filter、SQLite 初始化、MCP 注册
│       │   ├── domain/              # 枚举、DTO、时间格式化工具
│       │   ├── repository/          # 基于 JdbcClient 的数据访问层
│       │   ├── service/             # Session、Task、Sync、Stats 业务层
│       │   ├── api/                 # REST Controller 与全局异常映射
│       │   └── mcp/                 # 9 个 MCP Tools + 1 个 MCP Resource
│       ├── main/resources/
│       │   ├── application.yml
│       │   └── db/migration/        # Flyway SQL 迁移脚本
│       └── test/java/com/pomodoro408/
├── ios/
│   ├── Pomodoro408Core/             # 纯 SwiftPM 核心库（仅依赖 Foundation，可独立 swift test）
│   │   ├── Package.swift
│   │   ├── Sources/Pomodoro408Core/
│   │   │   ├── Models/              # 408 科目、DTO、UTC 固定宽度时间编解码
│   │   │   ├── Timer/               # ActiveTimerState 与纯逻辑状态机（支持注入时钟）
│   │   │   ├── Sync/                # 串行增量同步引擎与 HTTP 客户端协议
│   │   │   └── Stats/               # 本地统计、任务计数与弱项聚合
│   │   └── Tests/Pomodoro408CoreTests/
│   ├── Shared/
│   │   └── PomodoroActivityAttributes.swift   # App 与 Widget 共同编译的 ActivityKit 属性
│   ├── Pomodoro408App/              # SwiftUI + SwiftData iOS 应用源码
│   ├── Pomodoro408Widgets/          # ActivityKit Live Activity & 灵动岛扩展
│   └── project.yml                  # XcodeGen 工程声明
└── deploy/
    ├── Dockerfile
    └── docker-compose.yml
```

---

## 2. 后端技术栈（Java）

### 2.1 运行时与核心依赖
- **JDK**：Java 17（OpenJDK 17）
- **构建工具**：Maven 3.9+
- **Spring Boot**：`3.5.x`（收敛到具体稳定补丁版，例如 `3.5.7`）
  - `spring-boot-starter-web`
  - `spring-boot-starter-jdbc`（使用 `JdbcClient`，不引入 Hibernate/JPA 方言黑盒）
  - `spring-boot-starter-validation`
  - `spring-boot-starter-actuator`
- **原生 MCP Server**：Spring AI `1.1.x`（通过 `org.springframework.ai:spring-ai-bom` 管理）
  - `org.springframework.ai:spring-ai-starter-mcp-server-webmvc`
  - `application.yml` 显式配置：
    ```yaml
    spring:
      ai:
        mcp:
          server:
            name: pomodoro408-mcp
            version: 1.0.0
            protocol: STREAMABLE
            type: SYNC
    ```
  - 工具与资源注册：通过 `ToolCallbackProvider` 注册 9 个 `@Tool` 同步方法；通过 `List<McpServerFeatures.SyncResourceSpecification>` Bean 注册 `pomodoro408://subjects`。
- **数据库与迁移**：
  - `org.xerial:sqlite-jdbc`
  - `org.flywaydb:flyway-core`（由 Spring Boot 3.5 BOM 管理，内置 SQLite 支持）
  - 连接池：HikariCP `maximum-pool-size=1`，通过 `connection-init-sql` 或自定义连接初始化确保每次新建连接都执行 `PRAGMA foreign_keys = ON; PRAGMA busy_timeout = 5000;`；应用启动时执行 `PRAGMA journal_mode = WAL;`。所有单写/同步操作走事务，若遇到瞬时锁冲突由 `busy_timeout` 等待并在必要时向上暴露错误（不静默吞错）。

### 2.2 鉴权与统一错误码
- 环境变量 `APP_API_TOKEN` 注入个人 Token（非测试 profile 为空时启动直接失败）。
- 最高优先级 `OncePerRequestFilter`：
  - 放行 `GET /actuator/health`
  - 拦截 `/api/v1/**`、`/mcp` 及 `/mcp/**`
  - 使用 `MessageDigest.isEqual` 常量时间比对 `Authorization: Bearer <token>`，失败返回 `401` JSON。
- 统一 REST 错误响应体：
  ```json
  {
    "error": {
      "code": "VALIDATION_ERROR",
      "message": "actualSeconds must be >= 1",
      "details": {},
      "timestamp": "2026-11-30T14:00:00.000Z"
    }
  }
  ```
- 稳定错误码映射：
  - `400 VALIDATION_ERROR`：字段校验失败
  - `400 INVALID_TIMEZONE`：非法 IANA 时区
  - `400 CLOCK_SKEW_TOO_LARGE`：客户端 `updatedAt` 超过服务端当前时间 + 5 分钟
  - `400 SYNC_ITEM_ERROR`：同步批次中某条记录非法（`details` 含 `entityType` 与 `id`）
  - `401 UNAUTHORIZED`：缺少或错误 Bearer Token
  - `404 NOT_FOUND`：资源不存在或已软删除
  - `409 IDEMPOTENCY_CONFLICT`：同 `clientRequestId` 重放但参数不一致或目标已软删除

### 2.3 数据库 Schema（Flyway `V1__init.sql`）
1. `sync_sequence`（全局单调递增修订号）：
   - `id INTEGER PRIMARY KEY CHECK (id = 1)`
   - `current_seq INTEGER NOT NULL`
   - 初始化插入 `(1, 0)`；每次有效写事务内执行 `UPDATE sync_sequence SET current_seq = current_seq + 1 WHERE id = 1 RETURNING current_seq`（或更新后同事务读取）。
2. `study_tasks`：
   - `id TEXT PRIMARY KEY`
   - `title TEXT NOT NULL`
   - `subject TEXT NOT NULL`
   - `topic_tag TEXT`
   - `status TEXT NOT NULL`
   - `estimated_pomodoros INTEGER NOT NULL`
   - `manual_pomodoro_adjustment INTEGER NOT NULL DEFAULT 0`
   - `due_date TEXT`
   - `note TEXT`
   - `created_at TEXT NOT NULL`
   - `updated_at TEXT NOT NULL`
   - `sync_seq INTEGER NOT NULL`
   - `deleted_at TEXT`
   - 索引：`idx_tasks_sync_seq(sync_seq)`、`idx_tasks_subject_status(subject, status)`
3. `study_sessions`：
   - `id TEXT PRIMARY KEY`
   - `subject TEXT NOT NULL`
   - `topic_tag TEXT`
   - `task_id TEXT REFERENCES study_tasks(id)`
   - `mode TEXT NOT NULL`
   - `status TEXT NOT NULL`
   - `planned_minutes INTEGER NOT NULL`
   - `actual_seconds INTEGER NOT NULL`
   - `started_at TEXT NOT NULL`
   - `ended_at TEXT NOT NULL`
   - `interrupt_reason TEXT`
   - `note TEXT`
   - `source TEXT NOT NULL`
   - `created_at TEXT NOT NULL`
   - `updated_at TEXT NOT NULL`
   - `sync_seq INTEGER NOT NULL`
   - `deleted_at TEXT`
   - 索引：`idx_sessions_sync_seq(sync_seq)`、`idx_sessions_started_at(started_at, id)`、`idx_sessions_task_id(task_id)`、`idx_sessions_subject(subject)`

> 说明：由于 `study_tasks` 仅做软删除而不物理删行，外键 `REFERENCES study_tasks(id)` 既能保证引用完整性，也能在任务软删除后保留历史 `study_sessions`；在 `/api/v1/sync` 事务内必须先处理 `tasks` 再处理 `sessions`。

### 2.4 同步协议（`POST /api/v1/sync`）
请求体：
```json
{
  "lastSyncSeq": 42,
  "tasks": [ /* 本地 PENDING 的 StudyTask 列表 */ ],
  "sessions": [ /* 本地 PENDING 的 StudySession 列表 */ ]
}
```
响应体：
```json
{
  "latestSyncSeq": 47,
  "serverTime": "2026-11-30T14:05:00.123Z",
  "acceptedTaskIds": ["..."],
  "acceptedSessionIds": ["..."],
  "tasks": [ /* sync_seq > lastSyncSeq 且 <= latestSyncSeq 的变更 + 冲突权威行（含实时计算的 completedPomodoros） */ ],
  "sessions": [ /* sync_seq > lastSyncSeq 且 <= latestSyncSeq 的变更 + 冲突权威行 */ ]
}
```

### 2.5 PATCH 显式 `null` 处理
后端 `PATCH` DTO 使用三态包装（如 `JsonNullable<T>` 或自定义 `PatchField<T>` 反序列化器，区分 `ABSENT` 与 `PRESENT(null)`），保证“省略字段不改动，显式 `null` 清空可空字段”。

---

## 3. iOS 技术栈

### 3.1 平台与模块划分
- **最低系统版本**：iOS 17.0+
- **语言**：Swift 5.10+（兼容 Swift 6）
- **UI & 持久化**：SwiftUI、Swift Charts、SwiftData、Keychain Services、ActivityKit / WidgetKit
- **模块解耦**：
  1. `ios/Pomodoro408Core`（SwiftPM，纯 Foundation）：
     - 408 科目与固定宽度 UTC 毫秒编解码（`yyyy-MM-dd'T'HH:mm:ss.SSS'Z'`）；
     - `ActiveTimerState` 与可注入时钟的计时器状态机；
     - 串行同步引擎（`(id, localRevision)` 快照防吞编辑、4xx/5xx 分级重试、`URLSession` 抽象）；
     - 本地统计与任务自动番茄计数算法。
  2. `ios/Shared/PomodoroActivityAttributes.swift`：
     - 由 `ios/project.yml` 同时加入 `Pomodoro408App` 和 `Pomodoro408Widgets` 两个 Target，不破坏 `Pomodoro408Core` 的纯 Foundation 边界。
  3. `ios/Pomodoro408App` + `ios/Pomodoro408Widgets`：
     - SwiftData 本地模型（`LocalStudySession`、`LocalStudyTask`、`LocalReviewCard`、`LocalActiveTimerState`，同步实体带 `localRevision: Int` 与 `syncState`）；
     - `Info.plist` 声明 `NSSupportsLiveActivities = true`；
     - Debug 构建配置允许局域网 HTTP 联调（`NSAllowsLocalNetworking = true` + `NSLocalNetworkUsageDescription`），Release 强制 HTTPS。

### 3.2 当前环境测试边界
- **无 Xcode.app 时**：`cd ios/Pomodoro408Core && swift test` 必须 100% 通过；`Pomodoro408App` 与 `Pomodoro408Widgets` 源码需经 Reviewer 严格静态检查，交付验收表如实标注未运行 `xcodebuild`。
- **安装完整 Xcode.app + `xcodegen` 后**：执行 `cd ios && xcodegen generate` 并用 `xcodebuild` 编译包含 WidgetExtension 的完整 iOS Scheme。

---

## 4. 部署与运维（VPS Docker）

- `deploy/Dockerfile`：多阶段构建（`maven:3.9-eclipse-temurin-17` 构建 → `eclipse-temurin:17-jre-alpine` 运行，使用非 root 用户并确保 `/data` 目录可写）。
- `deploy/docker-compose.yml`：挂载 `./data:/data`，注入 `APP_API_TOKEN` 与 `SPRING_DATASOURCE_URL=jdbc:sqlite:/data/pomodoro408.db`，宿主机默认绑定 `127.0.0.1:8080`。
- 反向代理（Nginx / Caddy）：配置 HTTPS 证书；对 `/mcp` 路径关闭响应缓冲（`proxy_buffering off`）并放宽读超时，确保 Streamable HTTP 正常流式响应。

## 8. 复习卡片与性能索引扩展（V3–V4 契约）
- **V3 Schema（`V3__session_review.sql`）**：为 `study_sessions` 增加 `review_html TEXT`、`review_status TEXT`（`PENDING` / `REVIEWED`）、`review_count INTEGER NOT NULL DEFAULT 0`、`last_reviewed_at TEXT`。
- **V4 性能索引（`V4__perf_indexes.sql`）**：针对 `WHERE deleted_at IS NULL` 新增部分索引与覆盖索引（`(started_at DESC, id)`、`(subject, started_at DESC, id)`、`(task_id, status)`、`(started_at, subject, status, actual_seconds)`），并移除冗余索引 `idx_sessions_subject`。
- **安全与大小上限**：`reviewHtml` 在 MCP `save_session_review_html` 与 Sync 上传入口统一限制 UTF-8 字节数 `<= 512KB`；iOS `WKWebView` 注入严格 CSP（`default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:; connect-src 'none'`）并拦截非 `about:blank` 导航。
- **Sync 合并语义**：
  - `review_html` 由服务端独占维护；iOS 上传省略 `reviewHtml`（发 `null`），服务端合并时若库中已有 `review_html` 则始终保留服务端版本，避免旧客户端覆盖新版卡片。
  - `save_session_review_html` 与 `mark_session_reviewed` 仅推进 `sync_seq` 不改写 `updated_at`，确保客户端离线修改笔记/标签时不被服务端挂卡的 LWW 静默覆盖。
  - 客户端从 `REVIEWED` 撤回为 `PENDING` 时保留客户端递减后的 `review_count` 与恢复后的 `last_reviewed_at`；同毫秒重试基于合并结果判等以保证幂等。
- **MCP 复习工具（共 12 个工具）**：
  - 新增 `get_session_review_html`（按单条 UUID 按需读取完整 HTML 正文与复习元数据）、`save_session_review_html`（未传 `reviewStatus` 时沿用已有状态，首次挂卡默认 `PENDING`）与 `mark_session_reviewed`。
  - MCP 会话列表与写接口返回统一使用精简视图（`hasReview`、`reviewHtmlBytes`、`reviewStatus`、`reviewCount`、`lastReviewedAt`），省略原始 `reviewHtml` 正文以防上下文膨胀。
- **传输与存储优化**：后端启用 HTTP gzip 压缩（`>= 2KB`）、SQLite `IMMEDIATE` 事务 + `synchronous=NORMAL`、单语句 `UPDATE ... RETURNING current_seq`，统计接口走 4 列覆盖投影。

## 9. 独立复习卡契约（V5）
- review_cards 包含 UUID id、可空且唯一的 source_session_id 外键、subject、topic_tag、title、raw_note、review_html、review_status、review_count、last_reviewed_at、created_at、updated_at、sync_seq 与 deleted_at。
- V5 将已有 HTML 卡片和已有复习状态的 session 迁入卡片表，沿用 session UUID 作为卡片 UUID，保留墓碑。迁移为每张卡分配大于原游标的独立序列，并推进全局序列。
- V5 迁移阶段保留 session 旧复习字段，后续写链路改造统一桥接卡片表。旧接口在客户端迁移期间仍可调用。
- 独立卡片使用全局同步序列参与增量同步，软删除使用永久墓碑。正文继续由服务端维护，按需读取，上限 512KB UTF-8。
- 新增 MCP 卡片创建、列表、详情、修改、标记与删除入口，创建卡片不调用学习记录创建服务。
- iOS 使用独立 SwiftData 卡片实体与 DTO，真实学习时长统计继续以学习记录为来源。
- REST 使用 /api/v1/review-cards，支持 POST 创建、GET 分页列表、GET /{id} 详情、PATCH /{id} 三态修改、POST /{id}/review 状态标记和 DELETE /{id} 软删除。列表与 MCP 写入响应省略 HTML。
- 创建请求可传 id 作为幂等 UUID，同 id 同内容返回已有卡，内容冲突或墓碑返回 409。来源关联创建后不可修改，每条 session 最多关联一张卡。
- mark_review_card 将 PENDING 转为 REVIEWED 时累加次数并更新时间，重复设置当前状态不推进序列。设置 PENDING 保留历史次数与时间。
- 旧 session 写入在同事务内桥接 review_cards，独立卡片写入复习内容与状态时同步旧 session 复习字段并推进 session 序列，保留 session.updated_at，避免离线笔记被 LWW 覆盖。关联卡片的标题、科目、标签与原始笔记独立维护。
- 旧挂卡遇到已占用卡片 UUID 时使用新的卡片 UUID 关联 session，插入路径禁止覆写既有卡片或墓碑。删除关联卡后，旧复习命令返回 404；普通 session 同步仍接收笔记并保持复习字段清空。
- 复习卡列表只投影摘要字段和 hasReview，正文与 rawNote 仅详情读取。
- 兼容同步的复习冲突判断使用单条上传 session.syncSeq（客户端已应用的行版本）。全局 lastSyncSeq 只用于增量拉取，不能证明客户端应用了某条记录。缺少行版本时保留服务端复习状态，普通笔记仍可合并。
- V6 为 study_sessions 添加 review_state_seq，初始化为既有行序列。仅复习正文、状态、次数或时间实际变化时更新该版本；普通笔记更新不推进复习版本。iOS 持久保存 session.syncSeq，上传 DTO 新增发送该字段，跳过应用行时保持旧行版本。
- V7 为 review_cards 添加 review_state_seq。关联旧卡以来源 session 的 review_state_seq 为基线，独立卡以卡片 sync_seq 为基线；仅复习状态、次数或时间变化时推进。iOS 复习动作上传 reviewBaseSeq，迁移卡将旧 session.syncSeq 作为复习基线，卡片 syncSeq 保持未知直至收到卡片增量。过期 review-only 重传不能覆盖较新的 REST 或同步操作。
- `/api/v1/sync` 接受成对出现的 `reviewCardsAfterSeq` 与 `reviewCards`，返回 `acceptedReviewCardIds` 与 `reviewCards` 增量及冲突权威行。卡片复用全局 sync_seq，iOS 单独持久化卡片拉取游标，首次从 0 拉取；旧请求省略卡片字段时跳过卡片增量查询。旧服务器响应缺少 `reviewCards` 时，客户端不得推进独立卡片游标。
- 卡片同步传输正文与原始笔记供离线查看。普通冲突按 `updatedAt` 合并，陈旧上传返回服务端卡片；离线复习动作标记 `reviewOnlyUpdate` 并携带 `reviewBaseSeq`，服务端按 `review_state_seq` 判断客户端是否已应用当前复习状态。Review-only 上传只合并复习状态、次数和时间，保留服务端正文与卡片字段。过期重传不能回滚较新的 REST 或同步复习；重复状态不分配新序列，若本地卡片字段陈旧则响应当前服务端卡片。墓碑不能复活，来源关联不能改写。来源卡片同步复习字段时同事务桥接旧 session，保留 `session.updated_at`。
- iOS 新建 `LocalReviewCard` SwiftData 实体；启动时把旧 session 中的复习历史迁成本地卡片，不删除学习记录。已同步旧 session 的迁移卡先标为已同步，由首次独立卡片增量拉取获取服务端权威标题、原始笔记和正文；迁移标题最多 120 个 Unicode 码点，迁移卡片版本未知，未同步旧 session 的迁移复习状态按 review-only 更新处理。切换服务地址时重置全部本地卡片行版本。复习页和已复习详情在无正文、无笔记时都显示卡片标题；时长、记录和统计仍读取 `LocalStudySession`。

- iOS 在发送复习卡前持久保存未确认 DTO 与上传时的 localRevision；网络失败保留快照，后续本地撤销不替换该快照。重连先重放旧快照，确认后才将较新的本地 revision 衔接到权威行版本并继续同步。accepted IDs 按上传 ID 核对，服务端规范 ID 通过来源关联归并；仅定位到具体记录的客户端错误清除对应快照；无记录 ID 的整批 4xx 保留未确认复习快照。切换服务身份时清除旧快照，协议与主机按大小写不敏感比较，路径保留大小写。撤销快照保存本次 mark 后的复习状态、次数和时间，执行前必须仍与当前卡片一致，不能撤销已被其他操作替换的复习。

- 前台通过 NWPathMonitor 检测离线到在线的变化，复用增量同步。GET /api/v1/sync/events 使用 Bearer 鉴权和 SSE，仅向同一账号发送 ready 和 changed 信号，不含正文。照片处理和自动制卡提交后发送 changed。每 15 秒发送心跳，连接 10 分钟后重新鉴权。客户端在连接建立和变更时补拉，保留原定时拉取兼容旧服务。事件订阅保存在单个后端进程内。
- 每轮同步在 MainActor 上同时捕获服务地址与存储代际；代际随快照、成功结果和失败结果传递，不匹配时禁止请求或落库。切服重置在独立 ModelContext 提交成功后更新本地缓存、启用并保存新地址，失败保留旧地址与旧状态。服务身份保留 percentEncodedPath 的编码与大小写，仅移除末尾字面量斜线。
- 撤销快照保存原始 sourceSessionId；规范 ID 归并后按该来源找到原卡，再核对 mark 的状态、次数和时间。撤销结果区分成功、永久失效和保存失败；永久失效弹出栈顶并提示，保存失败保留栈顶可重试。

- 设置页服务器地址先写入本地草稿；点击“保存服务器地址”或“完成”时经 submitServerAddress 校验完整 http/https 地址后才切服，空地址提交用于停用云端。同一服务身份不重置；测试连接使用草稿地址，不提交切服。

- 本地 JSON 备份导出 exportedAt、tasks、sessions、reviewCards；卡片从 LocalReviewCard 当前值读取，包含独立卡、来源关联、正文、墓碑与尚未同步的复习状态，不从旧 session 复习字段重建。

## 10. 复习卡 AI 答疑与图文解析契约
- 自动制卡开启时，同步后异步处理有笔记且尚无关联卡的记录。仅使用本次笔记，不检索历史卡片、其他笔记或对话。依次请求 deepseek-reasoner 生成教学分析 JSON、生成自包含 HTML、对照原笔记独立复审 HTML 并输出修复片段和三道自测问答 JSON。分析与复审中间结果不入库。
- 独立 card-layout 容器通过内部网络接收净化后的草稿和成卡。后端串行调用 /draft 和 /final，按需启动 Chromium 并在检查后关闭。容器不挂载学习库，不注入密钥，不开放宿主机端口。上限 384 MiB 和 0.75 CPU。禁用页面脚本，阻断页面网络请求。
- 参照 iOS 阅读器样式，在 320、375、390、430 CSS 像素宽度的浅色和深色环境检查横向滚动、裁切、文字重叠、SVG 越界、箭头断行及纯色文字对比度。成卡额外检查三道自测题的点按位置、互斥展开和收起。草稿报告交给独立复审，成卡有问题时附上报告和前一次修改，再对原稿复审一次。检测服务失败、检查不完整或两轮后仍存在问题时记录错误并停止写卡。
- 服务端只接受原稿中唯一、互不重叠的替换片段。三道题须互不重复，题目与答案按纯文本转义，末尾用同名 details 与 summary 互斥展开，初始全部收起。复审格式或校验失败时仅重试复审一次。响应截断、分析无效或最终校验失败不写卡。保存前复核来源笔记，保留原始科目、标签和来源关联。
- `POST /api/v1/review-cards/{id}/ask`：基于卡片正文与多轮历史调用 DeepSeek 返回单次问答 JSON（`answer`, `model`）；已同步卡片服务端直接查库，未同步本地卡支持可选 `fallbackTitle` / `fallbackSubject` / `fallbackContent`。
- `POST /api/v1/review-cards/{id}/ask/stream`：SSE 流式输出（`event:delta` / `event:done` / `event:error`），首字节立即刷出 `:connected` 注释帧以穿透代理缓冲；若首字前流式链路失败，iOS 自动降级到 `/ask`。
- `POST /api/v1/review-cards/{id}/suggested-questions`：按需在打开卡片答疑 Sheet 且客户端未命中缓存时，基于当前卡片上下文生成 2~3 个个性化追问并按 `(cardId, subject, title, bodyHash)` 在服务端与客户端按服务身份双重缓存；返回不足或失败时静默保留本地兜底问题。
- 图文渲染安全：回答支持 Markdown 表格、语义 Callout 与内联 ` ```svg ` 矢量图解；iOS 端在流式围栏闭合前仅展示占位卡片，闭合后对单根 `<svg>` 执行静态白名单清洗（移除 `<script>` / `<style>` / `<foreignObject>` / `<image>` / 事件属性与外部 `href`/`url()`），并在禁用 JS 与严格 CSP（`default-src 'none'; style-src 'unsafe-inline'`）的 `WKWebView` 中渲染。
