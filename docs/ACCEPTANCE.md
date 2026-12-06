# Pomodoro408 验收记录

更新：2026-12-07。本轮由主 agent 自行审核并集中测试，依照用户节省额度的授权停止重复委派。R01 第四轮独立审查因额度失败，没有给出通过结论。

结论：此前五项已知代码遗留已修复并补回归。本地测试通过。2026-12-07 已更新生产容器并验证迁移、统计、同步与 MCP；真实数据清理尚未执行。

## PRD 第 5 节核对表

| 条目 | 本轮实际验证 | 结论与边界 |
| --- | --- | --- |
| 1. 后端测试 | JDK 17 下 `cd backend && mvn test`，42 项，0 失败/错误 | 本地通过，覆盖鉴权、同步、墓碑、统计、PATCH、迁移与规范 ID 重传撤销。 |
| 2. MCP 真实握手 | Maven 中 T05McpTest 通过真实 HttpClient 连接随机端口服务，执行 initialize、notifications/initialized、18 个工具调用、resources/list/read | 本地 HTTP 集成通过，包含原 PRD 的 9 个基础工具与后续 9 个复习工具；未对生产端点重跑。 |
| 3. iOS 核心包 | `cd ios/Pomodoro408Core && swift test`，35 项通过 | 计时器、同步、统计、考点匹配回归通过。 |
| 4. App 与 Widget | 已执行 `xcodegen generate --spec ios/project.yml`；指定 Simulator 的 Pomodoro408App scheme 执行 Debug `xcodebuild test`，13 项 App 测试通过，构建包含 Widget | 真实 SwiftData、只读 SQLite 保存故障、托管设置输入框回归通过；未验证真机签名、Release 分发及所有实际手势。 |
| 5. 容器部署 | LA-xui 实际 Docker 构建和容器替换通过，生产 V4→V7，SQLite 完整性通过 | 本机无 Docker；生产现有数据卷保留，未额外重启容器。 |

本地日志位于未提交的 `.review-check/final-backend.log`、`final-core.log`、`final-generate.log`、`final-app-tests.log`。本记录保存结果，不把本地日志提交到仓库。

## 五项遗留修复

| 原问题 | 修复与验证 |
| --- | --- |
| 迁移卡 ID 与规范 ID 不同，在途撤销丢失 | 用上传 ID 确认接受、按原始 sourceSessionId 归并；保持本地较新 revision 并衔接权威版本。真实 SwiftData 与 HTTP 回归覆盖。 |
| 提交成功但响应丢失，随后撤销丢失 | 持久保存未确认 DTO/revision，先重放旧 mark，确认后自动发送新撤销；无定位 4xx 保留快照。另覆盖远端冲突、切服代际、保存失败和地址草稿编辑。 |
| JSON 备份遗漏独立卡与离线复习 | 导出新增 reviewCards，直接读取当前 LocalReviewCard。回归核对独立卡空来源、关联卡未同步状态/次数/时间、HTML 与原 session 计时同时保留。 |
| 标签只有章节、正文只有拥塞控制时无进度 | 每次出现优先局部限定，没有限定时采用唯一元数据章节；多章节歧义保持未匹配。 |
| PDU 等四个旧标签无进度 | PDU、协议三要素→分层协议接口；物理层编码→编码调制；极限容量→奈奎斯特香农。旧 session 回归确认唯一叶子命中。 |

T11/T12 原 `[!]` 已由本轮修复关闭；历史审查与修复过程保留在 TASKS.md。当前没有仍未修复的上述五项缺陷。本结论是主 agent 自审与回归结果，不是独立 reviewer 最后一轮通过证明。

## PRD 第 6 节与部署边界

| 要求 | 结果 |
| --- | --- |
| 独立导入卡不产生学习记录 | 后端回归断言空 sourceSessionId、session 总数不增加。 |
| 学习记录生成的卡关联原记录 | MCP 回归断言 sourceSessionId 等于原 session ID；未实操番茄结算全流程。 |
| 迁移保留学习事实 | 迁移测试保留 2 条原 session、总 actual_seconds 为 120、序号之和为 6。 |
| 图谱/思维导图及入口 | 接入 6 章 78 叶子、独立卡进度和详情入口；目录与项目 HTML 对齐，原始图片未独立逐字核验。 |
| 占位记录清理 | 未取得真实记录的可核验来源，未按 1 分钟时长删除数据。 |

已确认生产地址、运行路径和数据库并完成备份升级，详情见下节。真实占位记录清理仍未执行，T13 保留未完成状态。

指定顾问未给出独立终审结论；用户已授权主 agent 自审替代。自审结论为：五项已知代码缺陷已闭环，本地测试和下节列出的生产验证通过；真机安装与数据清理未完成。

## 2026-12-07 生产更新与 IPA

- 用户明确授权生产更新与 IPA 打包。部署源码为 `34f65c4`。
- 实际目标为 `https://pomodoro.hjcloud.online`，LA-xui 上 `/opt/pomodoro408` 的 Docker Compose 服务 `pomodoro408-backend`。
- 已保存升级前数据库、切换前数据库、旧源码和旧镜像。备份目录 `/opt/pomodoro408/backups/34f65c4`，旧镜像 `pomodoro408-rollback:before-34f65c4`。数据库不可随旧镜像直接降级，回滚需配合备份并处理切换后的新写入。
- 新镜像 `sha256:5b8424dfc05de042bd3d13fcd18c9f968f86e989c4300d2cfe1a5a8d82d7c079`。实际 Docker 构建通过，Flyway V4→V7 成功。
- 迁移演练与实际库核对均保留原 18 条学习记录、23,205 秒；迁移得到 14 张卡。SQLite integrity_check 为 ok，未删除真实记录。
- 生产内网及本机通过公网域名的健康检查、统计 summary、复习卡列表、只拉取同步与 MCP initialize/tools/list 均已验证，容器 health 为 healthy。MCP 注册 18 个工具。没有向生产写入测试卡或修改学习记录。
- 本机使用 iphoneos SDK 执行 Release 无签名编译，包含 arm64 App 与 Widget；ZIP 完整性检查通过。产物 `dist/Pomodoro408-34f65c4-Release-unsigned.ipa`，需要后续签名安装。
- IPA SHA256：`728a5582d9ed752a6f5fb9a208f62b8d2ca3f6494349251a93fbf3d5dcf19b24`。
- 本轮未测试真机安装或额外重启容器；未执行占位记录清理。T13 仍保留数据清理未完成项。
