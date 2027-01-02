# 通知契约

众妙把三件不同的事收敛成一条链路：**页面里的提醒**、**服务端事件**、**远端推送**。
它们最终都进入同一份账本，用同一套去重键合并。

## 三条通道

| 通道 | 适用 | 是否改后端 | 实时性 |
| :-- | :-- | :-- | :-- |
| 页面桥接 | 页面里调用 `new Notification()` / `showNotification()` 的提醒 | 否，壳层自动接管 | 立即（页面存活时） |
| 传言实时流 + 轮询 | 已经在往传言主题投递的告警 | 否，配主题名与访问令牌即可 | 前台秒级（SSE 触发同步 + 30 秒兜底轮询），后台按系统调度 |
| JSON 通知流 | 应用自己实现事件接口 | 是（约 20 行） | 同上 |
| APNs 中继 | App 被杀死也要立刻收到 | 是（部署中继 + 投递事件） | 秒级 |

前三条不需要 Apple 开发者账号；APNs 需要付费账号，且必须部署 `server/push-relay`。

## 页面桥接

注入脚本在 `documentStart` 覆盖两处 API，并在所有自有页面生效：

```js
// 页面主动调用（可选）
window.__zhongmiao.notify("构建完成", "shenshi v1.2.3", "/builds/42");
window.__zhongmiao.haptic("success");
window.__zhongmiao.open("https://example.com");

// 自动接管，页面代码不用改
new Notification("标题", { body: "正文", tag: "task-42", data: { url: "/tasks/42" } });
registration.showNotification("标题", { body: "正文", tag: "build-1" });
```

- `tag` 会作为去重键的一部分：`<service>#web#<tag>`。
- `data.url` 或 `tag` 若像 URL，点击通知会直接打开那一页。
- `Notification.permission` 被报告为 `granted`，`requestPermission()` 返回已授权——
  权限实际由系统通知授权决定，页面无需也不应再问一次。

**注意**：Service Worker 里的 `push` 事件不会经过页面，因此 Web Push 仍然不可用。
需要在 App 被杀时送达，只有 APNs 中继这一条路。

## JSON 通知流（可选实现）

```
GET /api/notifications?since=2026-10-24T05:00:00.000Z&limit=50
```

```json
{
  "items": [
    {
      "id": "evt_123",
      "title": "任务到期",
      "body": "今天有 3 个任务未完成",
      "createdAt": "2026-10-24T05:00:00Z",
      "url": "/tasks?due=today",
      "iconUrl": "/icons/task.png",
      "priority": "active"
    }
  ],
  "nextCursor": "2026-10-24T05:00:00Z"
}
```

约定：

- 按 `createdAt` **升序**返回；`since` 为开区间（严格大于）。
- `id` 稳定且唯一。没有 `id` 时壳层用「时间 + 标题/正文指纹（FNV-1a）」兜底。
- `url` 可为相对路径，壳层会拼到服务地址上。
- `iconUrl`（可选）是通知右侧的缩略图，同样支持相对路径。壳层下载后统一转成
  480px JPEG 作为通知附件；下载失败或格式不支持时通知照常弹出，只是没有图。
  图片地址应无需额外登录即可访问（或使用带签名的临时地址）——壳层下载时不带
  服务的登录 Cookie。
- `priority`：`passive` / `active` / `time-sensitive`（也接受 `high`、`urgent`）。
- 401/403 视为「需要登录」，记入日志但不重试；其余 4xx 同样不重试。
  只有 429 与 5xx 会退避重试，避免令牌填错时每轮同步白等几秒。

## 传言轮询

```
GET <传言地址>/api/v1/hub/topics/<topic>/messages?since_time=<unix 秒>&after=<seq>&limit=200
Authorization: Bearer <令牌>
```

用短轮询而不是长连接：后台被系统挂起时 SSE 会断，而按 `since_time` / `after` 每次都能拿到
「自游标以来」的全部消息，天然支持断线补发。返回体是 `{"data":{"messages":[…],"next":<seq>}}`，
消息按 `sequence_id` 升序；`read = true` 的消息不生成新条目，只用于同步已读状态。
`priority` 1–2 → 静默，3 → 常规，4–5 → 时效。

**前台实时流**：App 在前台（macOS 为进程存活期间）时，还会对配置了传言主题的
目标维持 SSE 连接（`GET /api/v1/hub/events?topics=…` 聚合流；旧服务端 404 时退回
`GET /api/v1/hub/topics/{topic}/events` 逐主题流，见 `ChuanyanStream.swift`）。
流只当“触发器”：任何非 `open` 帧（新消息、已读控制事件、`replay_limited`）都节流合并成
一次 `syncNow("传言实时")`，正文拉取、去重、游标、已读同步仍走上面的轮询链路。
`open` 帧（含 `server_time`）也会触发一次补拉，覆盖“上一轮同步到流生效”之间的缝隙；
30 秒兜底轮询在前台一直跑，SSE 断线时它就是唯一的前台到达途径。进后台即断开，切回前台重连。

**游标按服务端时间推进**：`/messages` 响应带 `server_time`，同步时用它（而不是本机 `now`）
推进传言游标；若发现旧游标已被本机时钟推到服务端未来，会先回拨到服务端当前时间再前进，
避免设备时钟偏快时永久跳过新消息。

`click` 可以是绝对地址，也可以是相对路径；相对路径会用传言地址补齐，
避免点通知时拿到一个没有 scheme、根本无法加载的相对 URL。点击传言通知始终进入
原生消息列表并定位到对应主题与消息；`click` 作为展开后的“打开链接”操作保留。

消息带 `attachment` 且 `type` 是 `image/*` 时，附件地址同样会作为通知缩略图：
相对路径用传言地址补齐，非图片附件（PDF、音频等）直接忽略。
图片下载失败不影响消息本身。

**正文 Markdown**：传言消息正文按 Markdown 渲染（`Sources/Shared/App/MarkdownText.swift`）。
收件箱行内用紧凑模式：粗体/斜体/删除线/行内代码/链接照常显示，标题与列表降成可读的
线性文本，整段仍受 3 行上限约束；传言原生页展开消息与消息详情用完整块级排版
（标题、列表、引用、代码块、分隔线）。消息入库仍保存原始 Markdown，仅在展示时解析；
系统通知（`UNNotificationContent.body`）只支持纯文本，投递前会去掉 Markdown 标记，
不会在锁屏/横幅里露出 `**` 或链接地址。

### 独立订阅（App 内一键订阅）

「设置 → 传言主题」直接读 `GET <传言地址>/api/v1/hub/topics`（需要 `subscribe` 权限的令牌，
按令牌的 `topic_patterns` 过滤）列出服务器上已有消息的主题，点一下即订阅；
也可以手填主题名（主题名规则 `^[-_A-Za-z0-9]{1,64}$`）。
这条路径不依赖传言网页版——网页版的订阅菜单位于固定顶栏的抽屉里，嵌进众妙时容易被系统导航栏压住。

独立订阅用伪服务 id `chuanyan:<topic>` 参与同步：

- 游标键是 `chuanyan:<topic>|chuanyan`，多个主题各自推进，互不覆盖；
- 去重键是 `chuanyan:<topic>#<eventID>`，不同主题不会互吞；
- 收件箱与通知副标题显示主题名，点击进入原生传言消息列表并展开该条消息；
- 订阅列表单独存 UserDefaults（`zhongmiao.chuanyan.topics.v1`，首次读取会从旧键
  `zhongmiao.ntfy.topics.v1` 迁移），不进 `AppSettings`，
  避免设置结构演进时把整份配置解码失败重置掉。

### 已读状态同步

收件箱的已读状态默认只存在本机。传言服务端把每条消息的已读状态存下来，众妙据此做双向同步：

**服务端 → 本机**：轮询回来的消息带 `read` 字段。服务端（网页版或其它设备）标记已读的条目，
本轮拉取不再作为新消息入库，并把本地对应条目标成已读，未读角标随之一致。

**本机 → 服务端**：在众妙里把消息标为已读时，会发

```
POST <传言地址>/api/v1/messages/batch
{"ids":["id1","id2",…],"action":"read"}
```

响应 `{"data":{"updated":N,"failed":M}}`。服务端把对应消息标为已读，
网页版和其它设备下一轮轮询跟着更新；众妙自己下一轮也会看到 `read = true`（幂等，不会重复计数）。

约定与限制：

- 目标 id 用 `sequence_id`，没有就用消息 `id`（普通消息的 `sequence_id` 与 id 相同、被服务端省略）；
- `id` 仅允许字母数字 1–64；一次最多 200 个 id，客户端自动分批；
- 整批被主题范围挡下时服务端回 403；`updated == 0 && failed > 0` 视为消息已不在，丢弃本地待同步项；
- 令牌需要该主题的 **subscribe** 权限（标已读走读侧批量接口）；没配令牌时已读状态只留在本机；
- 推送是尽力而为：本地状态先落库，推送失败只让服务端暂时落后，不会丢已读。

## 后台与前台补强（无 APNs）

| 机制 | 位置 | 说明 |
| :-- | :-- | :-- |
| 前台 SSE + 30 秒轮询 | `Sources/Shared/Notifications/ChuanyanStream.swift`、`AppModel.startRealtimeChannels()` | 前台秒级到达；进后台停止 |
| 进入后台宽限 | `AppModel.beginBackgroundGrace()` | 进后台先立即同步，再在 `beginBackgroundTask` 的短宽限内每 6 秒补拉，到点主动收尾 |
| 通知专用 BGTask | `BackgroundSync` 的 `im.yufei.zhongmiao.refresh` | 最早 15 分钟；只做通知同步，20 秒软截止后取消未完成请求并落库已到结果 |
| 演出专用 BGTask | `im.yufei.zhongmiao.refresh.shows` | 与通知同步拆开调度，互不挤占时间片 |
| 快捷指令自动化 | `SyncNotificationsIntent`（App Intents，`openAppWhenRun = false`） | 用户建“特定时间”自动化即可在 App 未打开时定时跑一轮同步；受 7 天签名有效期约束 |
| 充电后台长轮询 | `Sources/iOS/ChuanyanWaitChain.swift`、`AppModel.startChargingWaitIfNeeded()` | 仅在后台且充电时运行：后台 `URLSession` 对每个传言主题循环调用 `GET /api/v1/hub/topics/{topic}/wait?since_time=<游标>&timeout=25`，服务端有消息或超时返回时系统把 App 唤醒几秒，补一轮 `syncAndWait("后台长轮询")` 后立刻续跳；拔电、回前台、关闭开关或服务端不支持（401/403/404/405）即停 |

**充电后台长轮询的边界**：链的每一跳最多挂 25 秒（服务端上限 30 秒），只有「消息时间严格晚于游标」的
新消息会提前唤醒；与游标同一秒到达的消息由超时后的常规补拉覆盖（最坏 25 秒）。每个主题各自一跳、
同一主题不并发，多个主题同时返回时合并成一次同步，同步期间挂后台任务断言避免被提前挂起。失败按
2/4/8/16/32 秒退避重试；服务端不支持 `wait`（未升级的传言）时自动停用并在日志/设置页注明，其它通道不受影响。
用户强杀 App 后系统不会再唤醒后台会话，直到下次手动打开；免费签名 7 天过期后同样失效。未插电不产生任何
后台网络活动——这是评测后放弃「常驻后台链」（约每小时 1% 待机耗电）后保留的唯一变体。

`performBackgroundSync` 完成时记下 `lastBackgroundSyncAt`；设置页与诊断页展示
“实时流 / 后台刷新（应用内开关 + 系统 `backgroundRefreshStatus`）/ 上次后台同步 / 充电长轮询状态
（第几跳、失败或停用原因）与上次长轮询唤醒时间”。
`AppModel.backgroundRefreshStatusText` 会把“系统设置里关了后台 App 刷新”明确显示出来。

## 推送中继 API（`server/push-relay`）

鉴权：请求头 `X-Zhongmiao-Token: <ZM_SECRET>`（未配置密钥则不校验，启动时会告警）。

| 方法 | 路径 | 用途 |
| :-- | :-- | :-- |
| POST | `/v1/devices` | 注册设备令牌 `{token, platform, deviceName, bundle}` |
| DELETE | `/v1/devices/{token}` | 注销设备 |
| POST | `/v1/events` | 投递事件 `{service, title, body, url, priority, dedupeKey}`，重复投递返回 `duplicate: true` |
| GET | `/v1/events?service=&since=&limit=` | 补发接口，返回与「JSON 通知流」相同的结构 |
| POST | `/v1/test` | 发一条测试通知 |
| GET | `/healthz` | 设备数、事件数、APNs 是否启用 |

部署（推荐容器化，与其它应用同一 network）：

```bash
# 镜像
docker build -t zm-push ./server/push-relay
# 反代：生成配置时中继会作为 zm-push.<域名> 一起产出（不想要就 --no-relay）
python3 deploy/nginx/gen_nginx.py --domain 你的域名
```

环境变量保持一致即可；本地裸跑也可以：

```bash
cd server/push-relay
go build -o push-relay .

ZM_ADDR=:8099 \
ZM_DATA_DIR=./data \
ZM_SECRET='换成随机串' \
ZM_APNS_KEY=/path/AuthKey_ABC123.p8 \
ZM_APNS_KEY_ID=ABC123 \
ZM_APNS_TEAM_ID=TEAM123456 \
ZM_APNS_TOPIC=im.yufei.zhongmiao \
ZM_APNS_ENV=production \
./push-relay
```

事件投递示例（任何 Go 应用里几行 `http.Post` 即可）：

```bash
curl -X POST http://192.168.1.10:8099/v1/events \
  -H "X-Zhongmiao-Token: $SECRET" \
  -H "Content-Type: application/json" \
  -d '{"service":"shenshi","title":"任务到期","body":"今天有 3 个任务","url":"/tasks","priority":"time-sensitive","dedupeKey":"task-42"}'
```

App 侧在「设置 → 推送中继」填 `https://zm-push.<你的域名>` 和同一个 `ZM_SECRET`，点「重新注册推送」。
中继跑在容器里时数据卷挂到 `/data`（`ZM_DATA_DIR=/data`），事件与设备列表都在那里。

推送失败按指数退避重试 5 次（2s→60s 封顶）；`410 Gone` 会删除失效令牌。
即使推送最终失败，事件仍在 `/v1/events` 里保留 7 天，App 下次同步会补上。

## 去重与游标

**去重键**（跨进程稳定，不能用 `String.hashValue`——Swift 哈希随机化会让重启后重复弹窗）：

```
有事件 id：  <serviceID>#<eventID>
无事件 id：  <serviceID>#<unix 秒>#<FNV-1a(title + U+001F + body)>
页面 tag：   <serviceID>#web#<tag>
```

**游标**按通道独立：`shenshi|feed`、`shenshi|chuanyan`、`shenshi|relay`。
游标只前进不后退，且不超过当前时间。冷启动没有游标时回看 `设置 → 冷启动回看`（默认 24 小时）。

**首次同步静默回填**：某个通道还没有游标时，拉回来的历史条目仍然进收件箱，但直接标记为已投递，
不弹系统通知——第一次配置传言主题或中继时不会一口气弹出几十条。有游标之后的断线补发照常投递。
历史超过一页（通知流 50 条 / 中继 100 条）时会分轮拉完，期间一直保持静默，
不会在第二轮把剩余历史当成新事件弹出。

## 投递与补发时序

```
离线时：
  页面通知 / 拉取到的事件 → 入库（deliveredAt = nil）
  → 尝试投递：无网络或未授权 → 保留在 pendingDelivery

恢复时（任一触发）：
  NWPathMonitor 重连 / 回到前台 / 用户授权 / 手动同步 / 传言 SSE 活动 / 前台 30 秒兜底轮询
  / 进入后台宽限（立即一次 + 6 秒间隔共 4 次，系统宽限约 30 秒）/ BGAppRefreshTask（仅通知）
  / 快捷指令自动化「同步通知」Intent
  → 各目标并发拉取 since=游标（单个目标内的通道顺序执行，账本合并在 actor 内串行）
  → merge 去重
  → pendingDelivery 按时间升序逐条投递
  → 标记 deliveredAt，推进游标，更新角标
```

同步途中再次触发（典型是断网时发起、途中网络恢复）不会丢：当前这轮结束后会用最新的
网络状态与设置补跑一次，手动同步优先。

`pendingDelivery` 先投递**旧**的，保证用户看到的顺序与服务端一致；
系统通知标识符就是事件键，所以重复投递不会产生重复条目。

带 `iconUrl` / 图片 `attachment` 的条目会在投递前由 `ThumbnailStore` 下载、
转成 480px JPEG 并挂成 `UNNotificationAttachment`。同一批最多 4 张并发下载；
任何一张失败都只让那条通知少一张图，不阻塞整批投递。

「清空收件箱」只移除通用消息通知（category `im.yufei.zhongmiao.message`），
不会动同在一个通知中心里的演出提醒与原生接入提醒。

## 怎么验证

1. 不配任何通道，进入任一应用，在 WebView 控制台执行：
   `new Notification("测试", {body: "来自页面的通知"})` → 应弹出系统通知，收件箱出现一条 `source = web`。
2. 授权前先触发几条，再授权 → 应一次性补发，且提示「补发 N 条历史通知」。
3. 打开飞行模式，杀进程重进，收件箱条目应显示「待补发」标签；关闭飞行模式 → 自动补发。
4. 配好传言主题与令牌，往该主题发一条消息 → 前台同步后入库；已读消息不应产生新条目。
5. 配好中继后 `POST /v1/test` → 设备收到推送；再 `GET /v1/events?since=...` 应能取回同一条。
6. 首次配一个积压较多消息的传言主题 → 收件箱出现历史条目，但不连续弹通知；
   日志应显示「回填 N 条历史」。
7. feed 条目带 `iconUrl`、或传言消息带图片 `attachment` → 系统通知应有缩略图；
   给一个不存在的图片地址 → 通知照常弹出，只是没有图。
8. 清空收件箱后，已排程的演出提醒仍留在通知中心。
9. 前台保持 App 不动，往已订阅的传言主题发一条消息 → 设置页“实时流”显示已连接，
   数秒内弹出通知，无需切后台再回来。
10. 切断传言服务（或飞行模式再恢复）→ 流断开后自动退避重连；重连瞬间补一次同步，
    不漏“断流期间”的消息。
11. 杀进程后由后台任务或快捷指令「同步通知」触发 → 诊断页出现“后台同步”日志与
    “上次后台同步”时间；系统关闭后台 App 刷新时设置页“后台状态”显示对应原因。
12. 插上电、配好传言主题、切到后台 → 诊断页“充电长轮询”变为“运行中（第 N 跳）”，
    往主题发消息数秒内弹出通知、“上次长轮询唤醒”更新；拔电后状态回到“未运行”，
    且日志出现“后台长轮询已停止：已拔电”；旧版传言（无 `wait`）下自动停用并注明“服务端不支持 wait”。

## 演出提醒（本地通知 + 灵动岛）

与上面三条通道并列的第四条，但性质不同：**它不是"把服务端事件搬进收件箱"，
而是按时间主动排程**。完整设计与决策见 `SHOWS.md`，这里只记接入点。

| 环节 | 位置 |
| :-- | :-- |
| 数据源 | 幕间 `GET /api/records/upcoming`（Bearer `MJ_AUTH_TOKEN`）+ 系统日历（幕间 CalDAV，默认关闭，需在设置里显式开启后才申请读取权限） |
| 缓存 | `ShowStore` → `~/Library/Application Support/Zhongmiao/shows.json` |
| 封面 | `ThumbnailStore` → 下载并转成 480px JPEG，存 `Application Support/Zhongmiao/show-covers/` |
| 排程 | `ShowScheduler` → `UNCalendarNotificationTrigger`，标识符 `show.<showID>` |
| 灵动岛 | `ShowIslandController`，`pushType: nil`（完全不碰 APNs） |
| 后台触发 | `StartShowIntent: LiveActivityIntent`，供快捷指令自动化调用 |

**去重启用另一套命名空间**：演出通知的标识符带 `show.` 前缀，与事件键
（`<serviceID>#<eventID>`）不会撞车，`ShowScheduler.sync` 也是靠这个前缀来回收失效排程的。

**通知上的按钮**：`UNNotificationCategory` 为 `im.yufei.zhongmiao.show`，
两个 action 都带 `.foreground`——不带的话系统在后台直接吞掉，开岛代码根本不会执行。
`NotificationDelegate.didReceive` 先判断 `userInfo["showID"]`，命中就走演出分支，
否则按老规矩当作服务通知处理。

**与灵动岛的分工**：通知是保底（App 被杀也到点），岛是增强（最多常驻 8 小时、何时开由触发点决定）。
两者可以取不同的提前量，默认通知 4 小时、岛 8 小时。

**通知封面**：幕间 `upcoming` 的 `coverUrl` 只给可 HTTP 取到的地址；排程时
`ThumbnailStore` 下载并统一转成 JPEG 缩略图（最长边 480px，单张下载上限 8MB），
以 `UNNotificationAttachment` 挂到本地通知上。与通用通知共用同一条管线，
缓存分区存放（演出 `show-covers/`，消息图标 `notification-icons/`）。没有封面、
下载失败、格式不支持时通知照常发送，只是没有缩略图——封面永远不能成为提醒失败的原因。
缓存保留 30 天，换封面会因 URL 变化生成新文件，旧文件在清理时回收。灵动岛仍不放封面（4KB 预算）。
