# AGENTS.md - Pomodoro408 开发约定

## 权威文档
- 产品需求与验收标准见 [PRD.md](./PRD.md)
- 技术架构、Schema 与协议契约见 [TechStack.md](./TechStack.md)
- 全部代码与测试必须严格以这两份文档为准，不扩大 MVP 范围。

## 常用验证命令
- 后端全量测试：`cd backend && mvn test`
- iOS 核心库测试：`cd ios/Pomodoro408Core && swift test`
- 生成 Xcode 工程（需本机安装 Xcode 与 xcodegen）：`cd ios && xcodegen generate`

## 红线规则
- 不提交 `.env`、`secrets.md` 或任何真实 Token / 密钥。
- 不向 `delegate_task` 的 `task` 参数传递任何真实密钥。
- 不得谎称已通过未实际运行的 `xcodebuild` 或 `docker` 测试；若环境缺少 Xcode/Docker，如实记录未验证项。
