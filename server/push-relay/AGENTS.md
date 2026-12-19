# AGENTS.md（zhongmiao / push-relay）

跨仓库契约以 `Felix2yu/.github` 为准，尤其是 `docs/api-contract.md`、`docs/makefile.md`、
`docs/build-script.md`。

## 项目概览

push-relay 是众妙（zhongmiao）推送中继服务：维护 iOS 设备注册表与待推送事件，可选经 APNs
（token / `.p8` 认证）下发推送，并提供事件列表与重发测试接口。Go 1.27 单静态二进制
（标准库 `net/http`），数据以 JSON 文件持久化在 `ZM_DATA_DIR`。

## 目录

- `main.go`：入口、配置加载、路由注册与优雅关闭
- `apns.go`：APNs HTTP/2 客户端与 JWT 签名
- `store.go`：设备 / 事件 JSON 存储与去重（上限 2000 事件）
- `Dockerfile`：多阶段构建（`golang:1.27-alpine` → alpine，非 root 用户 `zhongmiao`）

## 命令

本仓暂无 Makefile，直接使用 Go 工具链：

```bash
gofmt -l .
go vet ./...
go test ./...
go build ./...
```

## HTTP 与配置约定

- 使用独立 `/v1` 前缀：`POST/DELETE /v1/devices`、`POST/GET /v1/events`、`POST /v1/test`；
  必须保留免鉴权 `GET /healthz`。
- 鉴权：`ZM_SECRET` 非空时写接口要求 `X-Zhongmiao-Token` 头；为空时启动日志必须告警。
- 错误体使用 `{"error":"中文文案"}`；5xx 不回传内部错误细节。
- 环境变量统一 `ZM_` 前缀：`ZM_ADDR`（默认 `:8099`）、`ZM_DATA_DIR`、`ZM_SECRET`、
  `ZM_APNS_KEY` / `ZM_APNS_KEY_ID` / `ZM_APNS_TEAM_ID` / `ZM_APNS_TOPIC` / `ZM_APNS_ENV`。

## 改动后自查

1. `gofmt -l .` 无输出
2. `go vet ./...`
3. `go test ./...`
4. 修改 `Dockerfile` 后确认构建镜像的 Go 版本与 `go.mod` 基线（1.27）一致

## 不要做

- 不要在 `ZM_SECRET` 为空时新增无告警的写权限入口。
- 不要把 APNs 原始响应或内部错误细节拼进 5xx / 错误响应体。
- 不要把数据文件写进镜像或提交到仓库。
