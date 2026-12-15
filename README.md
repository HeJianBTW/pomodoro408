# Pomodoro408

面向个人 408（数据结构 / 计组 / 操作系统 / 计网）备考的 iOS 原生番茄钟与学习时间管理系统，包含 Java Spring Boot 双向同步后端与原生 Streamable HTTP MCP Server。

## 仓库结构

- `PRD.md` / `TechStack.md` / `AGENTS.md`：权威产品需求、技术契约与开发约定
- `backend/`：Java 17 + Spring Boot 3.5.7 + Spring AI 1.1.0 原生 MCP Server + SQLite WAL + Flyway
- `ios/Pomodoro408Core/`：纯 Foundation SwiftPM 核心库（计时器状态机、增量同步引擎、本地统计）
- `ios/Shared/`、`ios/Pomodoro408App/`、`ios/Pomodoro408Widgets/`、`ios/project.yml`：SwiftUI + SwiftData + ActivityKit Live Activity 客户端
- `deploy/`：Docker 多阶段构建与 Docker Compose 部署配置，包含独立的 `card-layout` 排版检测服务。
- 在 Compose 外运行自动制卡时，先在 `deploy/layout` 执行 `npm ci` 和 `CHROME_PATH=/path/to/chromium node server.js`。后端默认访问 `http://127.0.0.1:8090`，可用 `APP_LAYOUT_URL` 配置。检测不可用时不写入新卡。

## 本地测试

### 后端全量测试（JDK 17 + Maven）
```bash
cd backend
JAVA_HOME=$(/usr/libexec/java_home -v 17) mvn test
```

### iOS 核心库测试（SwiftPM）
```bash
cd ios/Pomodoro408Core
swift test
```

### 生成并构建 iOS Xcode 工程（需本机安装 Xcode 与 XcodeGen）
```bash
cd ios
xcodegen generate
xcodebuild -project Pomodoro408.xcodeproj -scheme Pomodoro408App -destination 'generic/platform=iOS Simulator' build
```

### 云端自动打包无签名 `.ipa`（GitHub Actions，无需本机 Xcode）
1. 将仓库推送到 GitHub（支持私有仓库）。
2. 在 GitHub 仓库的 **Actions → Build iOS Unsigned IPA** 中触发运行（默认 `Release` 强制 HTTPS；若需局域网 `http://` 联调可选 `Debug`）。
3. 构建完成后从 Artifacts 下载 `Pomodoro408-Release-unsigned.ipa`（或 `Debug` 版）。
4. 使用 **Sideloadly / AltStore / SideStore / TrollStore** 重签安装到 iPhone。

## VPS Docker 部署

1. 复制环境变量模板并填入高强度随机 `APP_API_TOKEN`：
   ```bash
   cp .env.example .env
   ```
2. 创建 SQLite 数据目录并授权给容器非 root 用户（UID/GID `10001`，需 root/sudo 权限）：
   ```bash
   mkdir -p deploy/data
   sudo chown 10001:10001 deploy/data
   ```
3. 启动服务（宿主机默认仅监听 `127.0.0.1:8080`）：
   ```bash
   docker compose -f deploy/docker-compose.yml --env-file .env up -d --build
   ```
4. 验证健康检查与鉴权（先从 `.env` 加载 `APP_API_TOKEN`）：
   ```bash
   set -a && source .env && set +a
   curl -fsS http://127.0.0.1:8080/actuator/health
   curl -fsS -H "Authorization: Bearer $APP_API_TOKEN" http://127.0.0.1:8080/api/v1/ping
   ```

## 反向代理配置（HTTPS + Streamable HTTP MCP）

### Nginx 示例（请将证书路径替换为实际路径）
```nginx
server {
    listen 443 ssl http2;
    server_name pomodoro.example.com;

    ssl_certificate /etc/letsencrypt/live/pomodoro.example.com/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/pomodoro.example.com/privkey.pem;

    location /mcp {
        proxy_pass http://127.0.0.1:8080;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_buffering off;
        proxy_cache off;
        proxy_read_timeout 300s;
    }

    location / {
        proxy_pass http://127.0.0.1:8080;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}
```

### Caddy 示例
```caddyfile
pomodoro.example.com {
    reverse_proxy /mcp* 127.0.0.1:8080 {
        flush_interval -1
    }
    reverse_proxy 127.0.0.1:8080
}
```

## 原生 MCP 端点

- Endpoint：`POST /mcp`（需携带 `Authorization: Bearer <APP_API_TOKEN>` 与 `Accept: application/json, text/event-stream`）
- 基础 Tools（9 个）：`get_study_summary`、`list_study_sessions`、`log_study_session`、`update_study_session`、`delete_study_session`、`list_study_tasks`、`create_study_task`、`update_study_task`、`get_subject_weakness_report`
- Resource（1 个）：`pomodoro408://subjects`

- 复习兼容 Tools（3 个）：`get_session_review_html`、`save_session_review_html`、`mark_session_reviewed`。
- 独立复习卡 Tools（6 个）：`create_review_card`、`list_review_cards`、`get_review_card`、`update_review_card`、`mark_review_card`、`delete_review_card`。导入独立卡不创建学习记录或累计学习时长。
- 当前共 18 个工具。交付验证结果与未解决问题见 [验收记录](docs/ACCEPTANCE.md)。
