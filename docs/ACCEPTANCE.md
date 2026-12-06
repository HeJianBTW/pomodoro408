# Pomodoro408 验收记录

更新：2026-12-07。本轮由主 agent 自行审核并集中测试，依照用户节省额度的授权停止重复委派。R01 第四轮独立审查因额度失败，没有给出通过结论。

结论：此前五项已知代码遗留已修复并补回归。本地测试通过；生产部署与真实数据清理尚未完成，不能宣称全部上线验收通过。

## PRD 第 5 节核对表

| 条目 | 本轮实际验证 | 结论与边界 |
| --- | --- | --- |
| 1. 后端测试 | JDK 17 下 `cd backend && mvn test`，42 项，0 失败/错误 | 本地通过，覆盖鉴权、同步、墓碑、统计、PATCH、迁移与规范 ID 重传撤销。 |
| 2. MCP 真实握手 | Maven 中 T05McpTest 通过真实 HttpClient 连接随机端口服务，执行 initialize、notifications/initialized、18 个工具调用、resources/list/read | 本地 HTTP 集成通过，包含原 PRD 的 9 个基础工具与后续 9 个复习工具；未对生产端点重跑。 |
| 3. iOS 核心包 | `cd ios/Pomodoro408Core && swift test`，35 项通过 | 计时器、同步、统计、考点匹配回归通过。 |
| 4. App 与 Widget | 已执行 `xcodegen generate --spec ios/project.yml`；指定 Simulator 的 Pomodoro408App scheme 执行 Debug `xcodebuild test`，13 项 App 测试通过，构建包含 Widget | 真实 SwiftData、只读 SQLite 保存故障、托管设置输入框回归通过；未验证真机签名、Release 分发及所有实际手势。 |
| 5. 容器部署 | 静态读取 Dockerfile、Compose、环境模板与 README；本机无 docker 命令 | 未运行 Alpine 首次迁移、容器重启或持久化实测。 |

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

未确认生产服务地址、运行路径和数据库路径。README 的示例域名不能作为实际部署目标。生产备份、升级、MCP/同步/统计线上验证及真实数据清理未执行，属于信息不足，T13 保持未完成。

指定顾问未给出独立终审结论；用户已授权主 agent 自审替代。自审结论为：五项已知代码缺陷已闭环，本地测试通过；生产环境验收仍待完成。
