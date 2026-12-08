# Pomodoro408 任务清单（TASKS.md）

> 按 `PRD.md` 与 `TechStack.md` 章节顺序拆分；续跑以本文件为准，逐条完成、测试、过审、提交。

## 假设记录
- 2026-12-06 环境复核：JDK 17、Swift、完整 Xcode.app 与 xcodegen 可用；docker 命令不可用。Maven 测试显式指定 JDK 17。
- 无 Xcode/Docker 时：`Pomodoro408App`、`Pomodoro408Widgets`、`ios/project.yml` 与 `deploy/*` 做严格静态审查并在交付验收表注明未验证边界。
- 当前仓库已配置 origin，每条提交后推送 origin/main。
- Spring Boot 版本取 `3.5.7`，Spring AI BOM 取 `1.1.0`（若 Maven Central 补丁版本有差异，以实际可解析的最新 `1.1.x` 稳定版为准并记录）。

## 执行清单

- [x] **T01：后端工程骨架、SQLite/Flyway 迁移、统一鉴权与错误映射**
  - `backend/pom.xml`、`application.yml`、`V1__init.sql`（`sync_sequence`、`study_tasks`、`study_sessions` 及索引）
  - SQLite 初始化（HikariCP 单连接、`foreign_keys`/`busy_timeout`/`WAL`）、非测试 profile 强制校验 `APP_API_TOKEN`
  - `BearerTokenAuthFilter`（放行 `GET /actuator/health`，常量时间比对校验 `/api/v1/**`、`/mcp` 与 `/mcp/**`）、`GET /api/v1/ping`
  - 领域枚举、`UtcTime`（24 字符固定宽度 UTC 毫秒）、`PatchField<T>` 三态包装、统一错误响应与错误码映射
  - 测试：迁移、SQLite PRAGMA、鉴权（`/actuator/health` 200、`/api/v1/ping` 401/200、`/mcp` 无/错 Token 401）、非测试 profile 空 Token 启动失败

- [x] **T02：后端 Repository 与任务/学习记录 REST CRUD**
  - `SyncSequenceRepository`、`StudyTaskRepository`、`StudySessionRepository`（`JdbcClient`）
  - `StudyTaskService`、`StudySessionService`（校验、任务自动贡献计数规则、软删除墓碑语义）
  - `StudyTaskController`（`/api/v1/tasks` 排序与 CRUD）、`StudySessionController`（`/api/v1/sessions` 稳定排序、分页、过滤与 CRUD）
  - 测试：CRUD、同 `startedAt` 稳定翻页、PATCH 省略保留与显式 `null` 清空、任务计数自动增减、软删除 404

- [x] **T03：后端增量双向同步接口（`POST /api/v1/sync`）**
  - `SyncService` 与 `SyncController`
  - 单事务先 `tasks` 后 `sessions`；快钟拦截（`+5m` → `400 CLOCK_SKEW_TOO_LARGE`）；单条错误 `400 SYNC_ITEM_ERROR`；软删除永久墓碑不复活；LWW 冲突返回服务端权威行；返回 `(lastSyncSeq, latestSyncSeq]` 变更与冲突权威行
  - 测试：`syncSeq` 同毫秒连续写、空拉取后立即写、重启继续拉取（临时文件库）、快钟拦截、墓碑不复活、LWW 冲突、双端离线同任务完成计数为 2、重传仍为 2 与软删除扣减为 1

- [x] **T04：后端统计与弱项分析接口（`/api/v1/stats/summary` 与 `/api/v1/stats/weakness`）**
  - `StatsService` 与 `StatsController`
  - 左闭右开自然日区间（默认 `Asia/Shanghai`，非法时区 `400 INVALID_TIMEZONE`）、跨午夜按 `startedAt` 归属、ISO-8601 周一起始
  - `summary`（总有效时长、完成番茄数、中断次数、中断率含 `MANUAL` 不计分母与零分母 0.0、四科占比与单独 `GENERAL`、按日汇总）
  - `weakness`（近 `days` 天 1~365 四科时长、占比、平均单次时长、中断率、未完成与已逾期任务数、投入最少科目）
  - 测试：跨午夜、四科占比分母、中断率边界、非法时区、弱项报告

- [x] **T05：后端原生 Streamable HTTP MCP Server（9 Tools + 1 Resource）与真实 HTTP 握手验收**
  - 注册 9 个同步 `@Tool`（`get_study_summary`、`list_study_sessions`、`log_study_session`、`update_study_session`、`delete_study_session`、`list_study_tasks`、`create_study_task`、`update_study_task`、`get_subject_weakness_report`），实现 `log_study_session` 的 `clientRequestId` 幂等与 `IDEMPOTENCY_CONFLICT`
  - 注册只读 Resource `pomodoro408://subjects`
  - 测试：真实 HTTP 客户端完整走通 `initialize` → `notifications/initialized` → `tools/list` → 全部 9 个 Tool 读写/幂等/错误 → `resources/list` 与 `resources/read`

- [x] **T06：iOS 核心包 `Pomodoro408Core` 与单元测试**
  - `ios/Pomodoro408Core/Package.swift`（纯 Foundation）
  - `Models/`（科目、DTO、24 字符 UTC 毫秒编解码）
  - `Timer/`（`ActiveTimerState` 与可注入时钟状态机：暂停/恢复/跨夜到期/暂停中重启/墙钟回拨/同 `sessionId` 幂等结算）
  - `Sync/`（串行同步引擎：`(id, localRevision)` 防吞编辑、上传成功断线重传幂等、4xx/5xx 分级重试、HTTP 抽象）
  - `Stats/`（本地统计聚合、连续打卡天数、四科分布、每日趋势、中断率与任务自动计数）
  - 测试：`cd ios/Pomodoro408Core && swift test` 全部通过

- [x] **T07：iOS 应用、Live Activity 共享属性、Widget 扩展与 `ios/project.yml`**
  - `ios/Shared/PomodoroActivityAttributes.swift`
  - `ios/Pomodoro408App/`（SwiftData 模型、Keychain、Live Activity 管理、同步协调、五大 Tab UI、Info.plist Debug ATS 与 Live Activities 配置）
  - `ios/Pomodoro408Widgets/`（锁屏与灵动岛 Live Activity 视图及 WidgetBundle）
  - `ios/project.yml`（XcodeGen 声明 `Pomodoro408App`、`Pomodoro408Widgets`、`Pomodoro408Core` 及共享属性）

- [x] **T08：容器部署文件、环境变量样例与 README**
  - `deploy/Dockerfile`（多阶段构建、Alpine JRE、非 root、`/data` 可写）
  - `deploy/docker-compose.yml`（`./data:/data`、`APP_API_TOKEN`、`127.0.0.1:8080`）
  - `.env.example`、`README.md`（含本地运行、测试、Docker 部署、Nginx/Caddy `/mcp` 反代、iOS 构建说明）

## 已确认的复习卡解耦与知识地图对接（2026-12-05）
- [x] **T09：更新 PRD/TechStack，独立复习卡 Schema 与迁移**
  - 独立卡片支持可选 sourceSessionId，迁移现有 HTML 与复习元数据，保留稳定关联。
  - 假设：旧客户端与现有 MCP 调用仍需兼容，采用内部桥接，待顾问核对。
  - 记录清理以可核验来源为准，不以时长为唯一条件。
- [x] **T10：复习卡 Repository、Service、REST 与 MCP**
  - 创建、列表、详情、修改、标记复习、删除，笔记导入不创建学习记录，不贡献学习统计。
  - 兼容现有 session 复习工具，测试幂等、错误、删除和数据一致性。
- [x] **T11：增量同步与 iOS 复习实体对接**
  - 增加独立卡片 DTO、SwiftData 与同步存储，验证重传、冲突、墓碑和旧数据升级。
  - 复习页读取独立卡片，记录和统计读取真实学习记录。
  - 契约假设：TechStack 只规定卡片使用全局 sync_seq 和永久墓碑，未写请求体。扩展现有 `/api/v1/sync`，接受成对的 `reviewCardsAfterSeq`、`reviewCards`，返回 acceptedReviewCardIds 与增量/冲突权威卡片；旧客户端请求不拉取卡片数据，旧服务端响应不推进卡片游标。按 updatedAt 合并；离线复习上传 `reviewOnlyUpdate` 与 `reviewBaseSeq`，服务端按独立复习状态序列拒绝过期复习，保留服务端正文及独立卡字段。同步卡片传正文以支持离线复习，列表 REST 仍只读摘要。iOS 为卡片保留独立拉取游标，首次从 0 拉取，防止旧版本曾推进全局游标却未接收卡片。
- [x] **T12：知识地图目录与复习卡关联**
  - 核对用户提供的计网目录，将确认的图谱与思维导图接入真实进度和复习卡入口。
  - 样例目录核对完整性，明确可追溯的考点关联。
  - 假设：项目内 `CNKnowledgeMap.html` 是当前计网目录来源，先把其中 6 章 78 个叶子考点同步到 Core 目录，进度按旧 session 与独立复习卡的内容匹配；后续若需新增细目，以可读目录补充，不猜截图中无法辨认的文字。
- [ ] **T13：验收、部署与来源可核验的占位记录清理**
  - 后端 mvn test、Core swift test、模拟器构建及端到端检查。
  - 核对当前运行服务与数据库备份，部署后验证 MCP、同步、学习统计。
  - 输出 PRD 第 5 节验收表、顾问终审与未解决条目。

### T09 自审决策
- 用户已授权主 agent 自行审核替代因额度失败的 Gemini 顾问。Codex reviewer 仍按原配置复审。
- 迁移沿用来源 session UUID，独立分配同步序列，迁移墓碑，保留旧字段直至写入桥接与客户端对接完成。
- 不在 Schema 迁移中删除任何学习记录。
- T09 r1 修复：迁移纳入仅有 review_count 或 last_reviewed_at 的历史；卡片 id 显式 NOT NULL。新增普通记录排除、空主键拒绝和多张空来源卡片测试。

### T10 r1 修复
- 修复旧 session 与独立卡 UUID 冲突，严格插入关联新卡，卡片更新限制来源一致且无墓碑。
- 删除关联卡后拒绝旧复习命令，同步普通笔记时清空旧复习字段。
- 同步利用 lastSyncSeq 阻止尚未拉取新版本的旧复习状态覆盖新卡，保留已拉取版本的显式撤回。
- 列表改为直接摘要投影，加入冲突、墓碑和离线笔记交错测试。

### T10 r2 后自审与修复
- 根因是把可空正文当成缺失值，并将卡片所有修改都当成 session 复习修改。
- 有来源卡时以服务端正文为准，包括显式清空；仅旧复习字段实际变化时推进 session 序列。
- 摘要 SQL 使用与 Java isBlank 对齐的 Unicode 空白字符集，覆盖换行、制表符和 Unicode 空白。
- 新增清空正文后旧笔记上传、只改标题后的离线复习、空白正文摘要一致性测试。

### T10 r3 修复
- PATCH 先比较卡片正文前后值，仅正文实际变化时反向桥接复习字段；标题、标签、科目和原始笔记的修改直接保存卡片。
- 新测试通过旧 Sync 创建有正文但状态为空的历史记录，改标题后验证 session 序列及空状态保持，再上传旧游标的离线复习并验证成功。

### T10 r4 修复
- 根因是把全局游标或整行更新时间当作已应用的复习版本。
- V6 独立追踪 session 的 review_state_seq，上传使用现有 DTO 的单条 syncSeq 证明已应用版本。无版本上传按保留服务端复习状态处理。
- 新增仅修改 session 笔记后的有效离线复习、跳过行但全局游标已前进、真正应用行后显式撤回测试。

### T10 r5 自审
- 指定 reviewer 因额度限制未返回结论。按用户此前授权由主 agent 自审；未发现必修缺陷。
- 已复查 CRUD、MCP 兼容桥接、同步版本判断、墓碑与摘要查询。
- 重跑 `cd backend && mvn test`：31 项通过。Maven 元数据请求有 401 警告，不影响构建。
- 重跑 `cd ios/Pomodoro408Core && swift test`：19 项通过。`git diff --check` 通过。

### T11 r1 reviewer 修复
- 旧同步请求未提供卡片游标和数组时跳过卡片增量查询；两字段必须成对提供。已有卡片回归覆盖旧请求仍返回空增量。
- SyncResponseDTO 记录响应是否含 `reviewCards` 字段；只有新服务器响应才推进本地卡片游标。Core 测试覆盖旧响应解码与游标保持。
- 复习标记、撤销和重置上传 `reviewOnlyUpdate`。上传行版本落后时，服务端只合并复习状态、次数和时间，并保留最新标题、笔记和正文。回归覆盖离线复习不回滚服务端正文。
- 已同步 session 的本地迁移副本标为已同步，由首轮独立卡片增量获取权威卡片；迁移标题截为 120 字符并保留 HTML。无 HTML 和原始笔记时复习卡面显示标题。
- Reviewer 提出 6 项必修问题，逐项已实现上述修复；等待第二轮只读复审。
- 定向后端测试 5 项通过；全量 `mvn test` 36 项通过。`swift test` 21 项通过。iOS 模拟器 Debug 构建成功，已安装并启动 App；首次截图在 WebView 加载期间为空，延迟截图显示复习卡内容与 2 张待复习、1 张已复习。

### T11 r2 reviewer 修复
- Review-only 上传比较客户端操作时间与服务端卡片时间：精确重传和相同复习状态不推进序列，较旧复习操作不能覆盖服务端后续复习。
- 旧 session 迁移卡的卡片 `syncSeq` 设为未知；未同步旧 session 生成的迁移卡使用 review-only 上传，避免用学习记录标题、笔记和正文覆盖已独立维护的服务端卡片。
- 切换服务地址时清空全部本地卡片行版本，待同步卡同步增加 revision。
- 迁移标题按 Unicode scalar 截取 120 码点；待复习卡与已复习详情均在无正文、无笔记时显示标题。
- Reviewer 二审提出 6 项问题，以上修复和回归覆盖已加入；等待第三轮只读复审。
- 定向后端测试 5 项通过；全量 `mvn test` 36 项通过。`swift test` 21 项通过。iOS Debug `xcodebuild` 成功，模拟器重装启动后延迟截图显示复习正文；Unicode 截断检查得到 120 个 scalar。

### T11 r3 reviewer 修复
- V7 为 review_cards 增加 review_state_seq；关联旧卡沿用来源 session 的复习版本，独立卡以自身 sync_seq 为初始版本。
- Review-only 上传携带 reviewBaseSeq。后端只接受基于当前服务端复习版本的状态变化；过期上传不回滚 REST 或另一端后续操作。服务端以自身时间写复习操作的 updatedAt。
- 复习状态相同的重传不分配序列；若卡片内容落后，响应附带服务端权威卡片，iOS 下轮可应用已推进游标之前的版本。
- 已同步 session 迁移卡的 reviewBaseSeq 来自 session.syncSeq，卡片 syncSeq 仍保持未知；未同步迁移卡以相同基线保护旧客户端的笔记-only 更新。
- 服务端回归覆盖快 30 秒客户端重传遇 REST 重置、陈旧迁移不撤销远端复习、同版本 review-only 不覆盖正文、无变化重传不推进序列和权威正文回传。等待第四轮复审。
- 定向后端测试 9 项通过；全量 `mvn test` 37 项通过。`swift test` 21 项通过。iOS Debug `xcodebuild` 成功，模拟器重装并启动，复习 HTML 正常显示。

### T11 r4 reviewer 修复
- V7 初始化关联卡复习版本时取卡片序号与来源 session 复习序号的较小值，避免旧 REST 镜像序号高于卡片序号后，刚拉取的卡片仍被判过期。
- 旧 session 写入复习状态时，新建/更新的关联卡沿用 session 的 review_state_seq；集成回归覆盖 source 版本低于新卡 syncSeq 时的首次离线复习。
- Review-only 上传始终回传服务器当前卡片行。iOS 保留较新的本地 revision，同时将它的卡片与复习基线接到已接受的服务器行版本。
- 响应合并优先保留本轮增量查询得到的事务最终行；权威补充行只填缺项，避免重复 ID 的批次用先前快照覆盖最终值。
- 新增最新双游标重传后版本回传与下一次状态变更、V6→V7 关联卡序号、同批次重复 ID 最终状态回归。等待第五轮只读复审。

### T11 r5 终审未解决项
- 第五轮复审仍未通过，按轮次上限标记 `[!]`，本条先提交并继续后续任务。
- 未解决：服务端按来源 session 把迁移卡 ID `S` 归并为现存卡 ID `C` 时，iOS 用 `C` 检查 accepted IDs，可能漏掉已接受请求的本地基线更新。
- 未解决：服务端提交复习状态但响应丢失后，用户再撤销会以旧基线上传；客户端应用冲突行时会丢失撤销。需要保留并重放未确认上传快照。
- 未解决：本地 JSON 备份只导出任务和 session，遗漏独立卡及关联卡的未同步复习状态。
- 第五轮审查方实际运行了 V7 内存迁移断言与 `git diff --check`；本机本轮之前实际运行全量 `mvn test`（41 项）、`swift test`（21 项）和 iOS Simulator Debug `xcodebuild`（成功）。

### T12 实现与验证
- 计网目录统一为 6 章 78 个叶子考点，与项目内 `CNKnowledgeMap.html` 完全一致；每个目录节点按自身标题匹配旧 session、关联卡和独立卡的主题、标题、笔记及正文。
- 计网星图和思维导图按复习进度显示状态；选择命中复习卡的考点可从原生 WKWebView 消息桥打开独立卡详情。
- Core `swift test` 22 项通过；iOS Simulator `build_run_sim` 构建并启动成功；启动实机模拟器截图确认计网 1/78 进度、星图节点和 6 个分支标签可见；HTML JavaScript `node --check` 通过，`git diff --check` 通过。
- 模拟器构建有一条既有 Swift 并发警告：`ReviewTabView.swift:50` 调用 main actor 隔离的 `documentId`。
- 等待 T12 第 1 轮只读复审。

### T12 r1 修复与验证
- WebView 状态与入口用考点 ID 传递，两个同名“拥塞控制”分别对应网络层和传输层；网页按章节与叶子顺序生成同一 ID。
- 内容匹配优先保留具体词，排除“以太网交换机”对“以太网”的子串命中；重复考点用网络层/TCP/传输层上下文定位，缺少上下文时不猜归属。补回 ARP、DHCP、CIDR、ICMP、三次握手等旧短标签。
- 全部有关联来源的卡片统一接管来源 session 的复习状态；改题、改科目、重置和墓碑后，session 只保留学习事实，不再回填旧复习次数。
- HTML 匹配读取去掉 head/style/script 与标签后的全文，正文不再受前 400 字符限制。
- 图谱与导图按钮各自从 current/chosen 计算状态，刷新和模式切换均重新计算；相机移动同时读取原生与 CSS 减弱动态效果。iOS 18+ 详情增加地图来源 zoom 转场，减弱动态效果关闭自定义缩放。
- 本轮实际验证：后端 mvn test 41 项通过；Core swift test 26 项通过；iOS Simulator Debug xcodebuild 成功；JavaScript 语法、两种按钮组合和同名考点卡 ID 探针通过；git diff --check 通过。
- 等待 T12 第 2 轮只读复审。

### T12 r2 根因自审与修复
- 按此前“可以自行审核”的授权替代额度失败的顾问。根因：候选按整篇文本去重，标题限定与正文混用，HTML 标签统一插空格。
- 改为逐字段、逐命中位置处理：英文缩写检查 ASCII 单词边界；长命中只抑制被它覆盖的短命中，独立位置保留；用排序扫描避免全文大量重复命中的两两比较。
- 标签/标题内与“拥塞控制”直接关联的最近章节限定优先，缺失时才使用正文局部上下文；无法归属时保持未匹配。
- 补回明确可归属的 NAT、RIP、OSPF、VLAN 等旧缩写与关键词；ARPANET 不再命中 ARP。
- HTML 内联标签直接移除，块级标签保留换行；继续排除 head/style/script。回归覆盖内联拼词与分块独立词。
- 实际验证：Core swift test 30 项通过，后端 mvn test 41 项通过，iOS Simulator Debug 构建成功，git diff --check 通过。等待第 3 轮复审。

### T12 r3 修复与验证
- 为双绞线、光纤及同轴电缆补回明确的叶子别名，独立卡和旧 session 短标签回归通过。
- HTML 的 td/th 与块级元素保留分隔，strong 等内联元素继续保持可见文字连续；新增相邻表格单元格回归。
- 局部章节推断增加英文 .!?; 句末边界，下一句 TCP 不再限定上一句的“拥塞控制”。
- 匹配正则预编译并复用，空字段跳过匹配，无子串时不执行正则。进度计算改为后台任务；SwiftUI 数据指纹变化会取消旧任务，结果落地前检查取消，防止旧结果覆盖。
- 用 swiftc -O 对 300 张仅标题为 NAT 的卡片重复测量：首次约 41.3 ms，后两次约 23.0/19.6 ms（非设备帧耗时）。临时探针源码和二进制已删除，结果保留在本地验证日志。
- 本轮 Core swift test 32 项通过，iOS Simulator Debug xcodebuild 成功，git diff --check 通过；后端未变化，最近一次全量 mvn test 为上一轮 41 项通过。
- 等待 T12 第 4 轮只读复审。

### T12 r4 修复与终轮验证
- 恢复可明确归属的旧 session 词：时延/带宽→性能指标，波特率/码元→信道码元与速率，不归零/归零→编码与调制，比特填充→零比特填充法。旧短标签回归覆盖本轮指出的四个输入。
- 每次“拥塞控制”按自己的命中位置选择局部章节；没有局部限定时才采用唯一的标题/标签限定，正文明确 TCP 时可与标题网络层同时保留两个考点。
- SwiftUI 刷新指纹仅使用轻量元数据、本地 localRevision 与服务端 syncSeq，不再读取和哈希正文/原始笔记；计数、更新时间、同步状态与墓碑仍触发更新。
- 每字段只收集一次拥塞控制提及与限定词，以有序窗口检查附近限定，不在每次命中时重扫全文。取消透传到 detached 任务，按科目、记录和字段检查取消，旧结果仍禁止落地。
- swiftc -O 复测 80/160/320 次 TCP 拥塞控制正文：约 6.7/9.1/18.0 ms，归属与卡计数断言通过。
- 300 张每张约 512 KiB 正文卡片的轻量 DTO 元数据哈希探针约 0.017–0.025 ms；此数不含 SwiftData 取值与布局，非设备帧耗时。临时探针已删除。
- 最新 Core swift test 34 项通过，iOS Simulator Debug xcodebuild 成功；后端未变化，最近全量 mvn test 41 项通过；等待 T12 第 5 轮终审。

### T12 r5 终审未解决项
- 第五轮终审未通过，按用户规定的五轮上限标记 `[!]` 并提交，继续 T13。
- 未解决 P2：元数据只有“网络层”、正文只有“拥塞控制”时，唯一章节限定不能作为跨字段回退，导致无进度和卡片入口。
- 未解决 P2：旧标签 PDU、协议三要素、物理层编码、极限容量尚未映射到对应新叶子，旧学习进度会遗漏。
- 终审实际执行了当前 Core 探针、目录比对与 git diff --check，未重跑全套测试或模拟器操作；已有日志为 Core 34 项通过、后端 41 项通过、Simulator Debug 构建成功。

### T13 本地验收与部署边界
- 本轮重新运行后端 mvn test：41 项通过；Core swift test：34 项通过；含 Widget 的 Simulator Debug xcodebuild 成功。
- T05McpTest 在随机端口真实 HTTP 服务上执行 initialize、initialized、tools/list、全部 18 个现有工具与 resources/list/read；本轮全量后端测试包含此用例。
- 本机 docker 命令不可用，未运行 Alpine 容器迁移/重启实测。部署配置已静态读取，不能声称容器通过。
- 仓库 README 仅提供示例生产域名，尚无已确认的生产地址、运行服务与数据库路径，生产部署和备份“信息不足”。未操作线上数据库，也未按 1 分钟时长删除任何记录。
- T11/T12 的终审缺陷保持 `[!]`，整体不可标为全部验收通过。验收表保存至 docs/ACCEPTANCE.md。
- 按既有自行审核授权，由主 agent 形成收尾判断；未取得指定顾问的独立终审结论。等待 T13 文档与证据范围复审。

### T13 文档复审修订
- 第 1 轮复审核对测试计数、HTTP MCP 调用范围和构建结果一致，提出两处记录补充；已修订，无需新增测试。
- 验收表明确本轮未核实 xcodegen 重新生成工程，并补记独立卡空来源、关联卡来源 ID、迁移后学习记录条数/120 秒原始计时事实。
- 本次提交仅保存本地验收证据与未完成边界，T13 保持 `[ ]`；没有把本地验证或文档复审视为生产部署完成。

## 用户授权继续修复遗留问题
- 用户确认继续修复五项遗留，按 R01–R04 顺序重新开启修复，每条沿用原本的测试、复审、提交顺序与最多五轮审查规则。
- [x] R01：持久化未确认复习上传快照，覆盖不同规范 ID 与响应丢失后的撤销。
- [x] R02：本地 JSON 备份包含独立卡和未同步复习状态。
- [x] R03：地图跨字段唯一章节回退与四个旧关键词。
- [x] R04：重跑回归、生成工程并构建，更新验收记录与遗留状态。

### R01 实现与验证
- LocalReviewCard 持久保存 unconfirmedUpload 与上传 revision；loadSyncSnapshot 先保存后发送，断线/5xx 保留旧快照，重连先确认上一笔。后续撤销保持新 revision，不被旧响应覆盖。
- 接受判断使用上传时的本地 ID；按来源归并到服务端规范 ID 后更新行版本并保持本地撤销。确认旧 revision 后触发下一轮同步，提交撤销。
- 服务地址切换清除旧快照；4xx 隔离记录时清除对应快照。关键路径记录快照保存、重放与版本衔接日志，不记录正文。
- 新增真实 SwiftData 存储回归 3 项：规范 ID 不同的在途撤销、响应丢失后重建上下文重放、拒绝响应不抬高基线。新增 HTTP 后端回归验证来源 ID 上传、重传幂等、规范 ID 后续撤销与 session 桥接。
- 实际运行 xcodegen generate，新增 App 单元测试 target；xcodebuild test 3 项通过；Core swift test 34 项通过；后端 mvn test 42 项通过；git diff --check 通过。等待 R01 第 1 轮复审。

### R01 r1 修复
- 无具体记录 ID 的整批 4xx 不再将复习卡交给失败清理，保留未确认快照；恢复后先确认旧 mark，再上传撤销。
- ReviewUndoSnapshot 增加本次 mark 后的次数和时间。restoreReviewCard 核对当前仍为该次 mark；不同权威复习状态使旧按钮失效，纯规范 ID 更名仍可撤销。
- 服务身份通过 URLComponents 归一化 scheme/host，保留路径大小写；/A→/a 会重置游标/快照并失效在途响应。
- 增加真实 SyncEngine+SwiftData 的 403 恢复测试、通过 Coordinator.restoreReviewCard 验证拒绝先到后撤销与纯改名、路径切换后迟到响应测试。
- App xcodebuild test 6 项通过，Core swift test 34 项通过，git diff --check 通过；后端代码未变，最近 mvn test 42 项通过。等待 R01 第 2 轮复审。

### R01 r2 根因自审与修复
- 按既有自行审核授权做根因自审：服务地址与存储代际捕获不原子，URLComponents.path 会解码路径，撤销仅记当前 ID 且失败结果未分类。
- 同步显式传递预期代际，加载快照前核对；快照代际随成功/失败写回再次核对。旧请求取消或结果过期时协调器改用当前服务继续，不留下“同步中”状态。
- 切服先在独立 ModelContext 保存重置，再更新主上下文缓存与地址偏好。真实只读 SQLite 故障测试定位到原上下文 rollback 后内存游标仍为 0；隔离提交后，失败保持原游标、快照与地址，重建容器及重试均不启用 B。
- 服务身份改用 percentEncodedPath，/a%2Fb/ 与 /a/b/ 保持不同；测试核对换代际。
- 撤销保存原始 sourceSessionId，真实 S/C1/C2 归并中保持 S 不变；结果分为 restored/invalidated/failed。页面永久失效会弹栈并显示提示，保存失败保留可重试。
- 最新 App xcodebuild test 10 项通过；Core swift test 34 项通过；后端未变，最近 mvn test 42 项通过；git diff --check 通过。一次模拟器关机造成测试启动失败，启动后单独重跑得到上述成功结果。等待 R01 第 3 轮复审。

### R01 r3 设置入口修复
- 设置输入框只更新视图本地草稿，保存地址/完成调用 submitServerAddress；验证完整 http/https 地址，同一身份直接返回，不触发代际、游标或快照重置。测试连接只使用草稿。
- 增加挂载 SettingsTabView 的 UITextField 编辑事件回归：A 删除末尾再还原 A，协调器地址、代际、游标和未确认快照保持，重连先重放 mark 后继续撤销。
- 增加有效完整地址提交回归：无效地址不切服，真正提交 B 只重置一次，重复提交 B 不重复重置。
- 最新 App xcodebuild test 12 项通过；Core 最近 34 项通过，后端最近 42 项通过（本轮无相关改动）；git diff --check 通过。等待 R01 第 4 轮复审。

### 节省额度后的收尾方式（用户已确认）
- R01 第四轮委派因额度失败未给结论；用户确认改由主 agent 自行审核，合并完成 R01–R04 后集中验证，不再派发子任务。
- R02 导出 payload 增加 reviewCards，保留独立来源为空、关联来源、正文与未同步复习状态；新增真实导出回归。
- R03 补齐唯一元数据章节的跨字段回退，保留局部明确限定优先和多章节歧义不匹配；补回 PDU、协议三要素、物理层编码、极限容量旧词并增加回归。

### 2026-12-07 集中收尾结果
- 用户确认由主 agent 自行审核，停止反复委派。R01 第四轮额度失败不视为独立审查通过；本轮按源码、故障回归和真实存储测试完成自审。
- 五项已知遗留全部修复：两种撤销丢失、JSON 备份漏卡、地图跨字段章节回退、四个旧关键词。T11/T12 现标记完成；此前 `[!]` 和逐轮问题保留在历史记录中供追溯，不再是当前未解决项。
- 最终验证：JDK17 mvn test 42 项通过，Core swift test 35 项通过；xcodegen generate 已执行，包含 Widget 的 xcodebuild test App 13 项通过；git diff --check 通过。
- 备份回归核对独立卡空来源、关联卡最新 PENDING/次数/时间和原 session 120 秒事实同时导出；地图回归核对跨字段唯一章节与歧义不误挂、PDU 等四词恢复。
- 收尾自审结论：当前五项代码缺陷已有修复与对应回归。T13 的生产部署、Docker 与真实数据清理仍未验证，仍保持未勾选，不声称上线完成。
- App 最终复跑曾暴露托管测试页面退出后仍刷新 Query 的生命周期问题；测试改为注入容器，并在释放数据库前卸载页面、等待界面事务完成。最终整套 App 13 项重新运行通过。

### 2026-12-07 用户授权生产更新与 IPA
- 部署 `34f65c4` 到已核验的 LA-xui `/opt/pomodoro408` Docker 服务。保存数据库、旧源码与镜像，V4→V7 演练和正式迁移通过。
- 原 18 条记录、23,205 秒保持，14 张卡完成迁移；健康、统计、列表、同步和 MCP 握手/18 工具列举通过。
- Release iphoneos 无签名 IPA 已生成并校验，包含 Widget；产物与 SHA256 见 docs/ACCEPTANCE.md。未验证真机签名安装。
- T13 的生产部署边界已解除；真实占位记录清理仍未执行，保留未完成状态。

### GitHub IPA 编译兼容修复
- 用户指出失败通知；核对 run 47680204155 确认 GitHub Xcode 26.6 在 ReviewTabView.swift:662 报乘法运算符类型歧义。此前本机 Release 编译通过不代表 GitHub 编译通过，latest 资产仍停在 7ba5c93。
- 将复习卡旋转比例显式转为 Double，与 Angle.degrees 参数一致。本机 iphoneos Release 重新编译通过，git diff --check 通过；推送后等待 GitHub 实际构建与发布结果。
- GitHub run 47681224945 实际 success，用时 2m37s；Release IPA 构建、打包与 latest 发布全部通过。latest 已更新到 07413bf，资产 SHA256 a7b3f42eaf538f9c30b67d17e26002881494b0c7dfa9ec85fff6cb1e8ac66009。

### 2026-12-08 提问按钮下落恢复
- [x] 继续中断的底栏几何检测修复：收起时读取 presentation 位置，展开时按运动方向提前上移。
- [x] 去掉下落判定的宽高比限制，右侧留出按钮与12pt间距后即可下落；保留减弱动态效果和展开避让。
- [x] Core 35项、App 13项通过；Simulator Debug编译并安装成功，git diff --check通过。已启动模拟器，但尚无逐帧录屏数据证明下落时延或展开全程无重叠；需实机/模拟器手感确认。
