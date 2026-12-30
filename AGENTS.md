# AGENTS.md（众妙 / zhongmiao）

跨仓库契约以 `Felix2yu/.github` 为准，尤其是 `docs/code-style.md`、`docs/makefile.md`、
`docs/repo-baseline.md`、`docs/dependabot.md`。本仓是自研 Swift 应用，登记名 `zhongmiao`，`lang=swift`。

## 项目概览

众妙是 iOS 27+ / macOS 27+ 的原生壳应用（SwiftUI + WebKit，Swift 6.4，XcodeGen 生成工程）：
把 `~/Git` 下的自建 Go 服务收进一个入口，提供原生接入（部分应用直接读写 HTTP API）、统一通知链路
（页面桥接 / ntfy 轮询 / APNs 中继与去重账本）、离线缓存、服务诊断与本地提醒。零第三方 Swift 库；
核心逻辑在本地包 `Packages/ZhongmiaoCore`。无 Docker 镜像：`docker` 目标按 `NO_DOCKER` 豁免；
CI 走 `xcode-27` runner（自建 `.github/workflows/ci.yml`），`ci_exempt` 已登记。

## 目录

- `project.yml` + `Zhongmiao.xcodeproj/`：工程定义与生成工程（xcodeproj 是生成物、不入库；改 target/scheme/entitlement 只改 `project.yml`）
- `Sources/Shared/`：共享业务与界面（`App`、`Core`、`Features`、`Integrations`、`Web`、`Notifications`）
- `Sources/iOS/`、`Sources/macOS/`：平台入口；`Sources/Widget/`：小组件；`Sources/Share/`：分享扩展
- `Packages/ZhongmiaoCore/`：核心包（数据模型、集成、通知账本等）与 `zm-catalog` 可执行文件
- `UITests/`：UI 测试
- `Config/`、`Resources/`：Info.plist、entitlements、资源
- `server/push-relay/`：APNs 推送中继（Go；运行时数据与 `.p8` 不入库）
- `docs/INTEGRATIONS.md`：原生接入矩阵与降级规则
- `.swift-format` / `.editorconfig` / `.gitattributes`：格式基线，由 `Felix2yu/.github` 分发，**禁止手改**
- `Makefile`：统一命令入口

## 命令

```bash
make generate     # xcodegen generate（project.yml → Zhongmiao.xcodeproj）
make build        # 生成工程并编译 iOS 模拟器目标（CODE_SIGNING_ALLOWED=NO）
make dev          # 生成工程后用 Xcode 打开
make test         # 核心包单测（swift test --package-path Packages/ZhongmiaoCore）
make lint         # 编译期类型检查：iOS 模拟器 + macOS 双端构建
make lint-strict  # 追加 xcrun swift-format lint -r --strict <源码目录>
make fmt          # xcrun swift-format format -i -r <源码目录>
make clean        # 删除 .build
```

- 改工程结构（target、依赖、权限、Info.plist 键）必须改 `project.yml` 再 `make generate`；不要手改 `.xcodeproj`。
- 统一用 `xcrun swift-format`，不要用 `command -v swift-format` 判空；`lint` 保持无告警（核心包已开 `treatAllWarnings(as: .error)`）。

## Swift 代码约定

- 缩进 4 空格、行宽 120；`NeverForceUnwrap` / `NeverUseForceTry` / `NeverUseImplicitlyUnwrappedOptionals` 已启用。
- 并发：`SWIFT_STRICT_CONCURRENCY = complete`；主 App 尚未全局开启默认 MainActor 隔离（见 `project.yml` 注释），
  新增模型请显式标注隔离或保持纯值类型，不要用 `@unchecked Sendable` 掩盖问题。
- 凭据只存 Keychain（`AfterFirstUnlockThisDeviceOnly`），日志不落令牌；测试与示例里不写真实域名/口令。
- `docs/INTEGRATIONS.md` 记录的接入矩阵与降级规则是产品契约：改某个应用的读写能力时同步更新文档与测试。
- 语言：中文文案为主、界面支持中英（`defaultLocalization: zh-Hans`）；新增文案走 `.strings`/本地化资源，不硬编码双层文案。
- 服务端配置（域名、令牌、ntfy 主题）由用户在设置里填；仓库内只保留占位。

## 改动后自查

1. `make generate`（确认 `project.yml` 可生成）
2. `make test`（改到界面/双端时加跑 `make build` 或 `make lint` 双端编译）
3. 新增/修改的 Swift 文件：`xcrun swift-format lint -r --strict <源码目录>` 不应新增告警
4. 在 `~/Git/.github` 下跑 `python3 scripts/check-repo-hygiene.py zhongmiao` 与
   `python3 scripts/check-repo-baseline.py zhongmiao` 保持全绿

## 不要做

- 不要手改 `.swift-format` / `.editorconfig` / `.gitattributes`，也不要手改生成出来的 `Zhongmiao.xcodeproj`。
- 不要提交 `.build/`、`DerivedData/`、`build/`、`*.xcuserstate`、`server/push-relay/data/`、`*.p8`、`secrets/`。
- 不要把真实令牌、密钥、个人域名或服务器数据写进仓库、测试或日志。
- 不要绕过 `Makefile` 的生成步骤直接改工程文件；不要引入第三方 Swift 包（本仓零依赖是有意设计）。
