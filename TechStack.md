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
     - SwiftData 本地模型（`LocalStudySession`、`LocalStudyTask`、`LocalActiveTimerState`，前两者带 `localRevision: Int` 与 `syncState`）；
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
