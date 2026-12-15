# AGENTS.md - Pomodoro408 开发约定

## 权威文档
- 产品需求与验收标准见 [PRD.md](./PRD.md)
- 技术架构、Schema 与协议契约见 [TechStack.md](./TechStack.md)
- 全部代码与测试必须严格以这两份文档为准，不扩大 MVP 范围。

## 常用验证命令
- 排版检测使用独立的 Node.js、Playwright Core 和 Chromium 容器。运行检测测试用 `cd deploy/layout && npm ci && CHROME_PATH="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" npm test`，Linux 使用实际 Chromium 路径。
- 后端全量测试：`cd backend && mvn test`
- iOS 核心库测试：`cd ios/Pomodoro408Core && swift test`
- 生成 Xcode 工程（需本机安装 Xcode 与 xcodegen）：`cd ios && xcodegen generate`
- App SwiftData 回归：生成工程后执行 `cd ios && xcodebuild -project Pomodoro408.xcodeproj -scheme Pomodoro408App -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test`（需对应模拟器）。

## 红线规则
- 不提交 `.env`、`secrets.md` 或任何真实 Token / 密钥。
- 不向 `delegate_task` 的 `task` 参数传递任何真实密钥。
- 不得谎称已通过未实际运行的 `xcodebuild` 或 `docker` 测试；若环境缺少 Xcode/Docker，如实记录未验证项。

## iOS 界面连续性动画规范（SwiftUI）
- 状态切换优先复用共享元素，避免销毁重建导致的闪切或凭空弹窗：
  - 同视图胶囊/控件形变：使用 `matchedGeometryEffect` + 弹簧曲线（如 `MonolithMotion`）。
  - 卡片/按钮打开 Sheet 或 Push（iOS 18+）：使用 `.matchedTransitionSource(id:in:)` 配合 `.navigationTransition(.zoom(sourceID:in:))`，下拉手势原路缩回。
  - 列表增删与统计切换：使用受控动画平滑重排，不锁定交互、支持中途打断。
- 无障碍降级：所有自定义位移与缩放必须读取 `@Environment(\.accessibilityReduceMotion)`，开启减弱动态效果时降级为约 150ms 淡入淡出。
