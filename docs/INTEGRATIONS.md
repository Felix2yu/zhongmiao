# 应用原生接入

众妙原先只做承载：每个应用都塞进 `WKWebView`。原生接入把**有稳定 HTTP API 的应用**
升级为原生界面——首页点进去直接看到数据、能完成高频写操作、提醒由本地通知发出。

三条边界：

1. **不改任何后端**。全部走各应用已有的 HTTP 接口，不新增服务端契约。
2. **不重写业务**。原生只做高频只读与少数可逆写操作，低频、危险、需要复杂交互的功能留网页版。
3. **可随时退回网页**。每个应用都有「优先使用网页版」开关，切回去不影响凭据与缓存。

## 1. 接入矩阵

优先级含义：**P0** 深度读写 + 原生提醒，本次验收重点；**P1** 原生只读 + 轻写；
**P2** 只读看板；**网页** 保留 `WKWebView`。

| 应用 | id | 优先级 | 鉴权 | 原生可读 | 原生可写 | 提醒 |
| :-- | :-- | :-- | :-- | :-- | :-- | :-- |
| 货殖 | `huozhi` | P0 | 账号密码 → JWT | 资产、信用卡账单、预算、分类、书籍、流水（关键词/类型/账户/分类/时间筛选与分页）、收支统计与分类占比、资产时间线 | 支出、收入、转账、信用卡还款、编辑/删除流水与回收站恢复、预算新建/编辑/删除、新建账本 | 关 |
| 牵丝 | `qiansi` | P0 | 可选 Bearer | 联系人、联系人详情（时间线/亲密度/认识路径/自定义字段）、全局搜索、纪念日、提醒、约会、统计、智能建议、月度活跃与关系分布、全局时间线 | 新建纪念日/约会、编辑纪念日/约会、编辑联系人、新建/删除提醒、归档、完成提醒 | 开（09:00） |
| 青野集 | `qingye` | P0 | 无 | 房间、植物、全部养护任务（含已停用）、养护记录与筛选、养护指南、养护照片、提醒与摘要设置 | 完成/推迟任务、记浇水施肥、新建/编辑/删除植物、房间增删改、植物头像与养护照片上传、修改工作日/摘要时刻/通知地址 | 开（08:00） |
| 幕间 | `mujian` | P1 | 可选 Bearer | 未来演出、全部记录与搜索、详情、看板与分布、日历视图、年度分析、照片、剧种/演员/场馆 | 录入演出、编辑演出与评分、批量删除记录、标记已观看、票根/现场照、剧种/演员/场馆增删改 | 沿用 `ShowScheduler` |
| 吾身 | `diarum` | P1 | 账号密码 → JWT | 按日期读日记、最近日记、搜索与场景筛选、往年今日/随机日记、月历、连续天数、媒体库与回收站 | 写/改当天正文、心情/场景/标签、插入照片、媒体恢复与回收站清理、AI 润色 | 开（21:00） |
| 慎始 | `shenshi` | P1 | 可选 Bearer | 今日/逾期任务、搜索筛选、任务详情与子任务、清单/分组/标签、每日复盘、习惯、到期提醒、统计、专注记录、操作历史 | 完成任务、习惯打卡、新建/编辑/删除任务、增删与勾选子任务、增删清单/分组/标签、写入复盘、批量完成/删除 | 开（09:00） |
| 蜂巢 | `qbhive` | P1 | 可选 Bearer | 统计、种子列表与排序、种子详情（含路径/分类/磁力）、全局限速规则、RSS 状态 | 添加下载（magnet/URL）、暂停/继续、校验、删除任务（可选删除文件）、单任务与全局限速 | 关 |
| 传言 | `chuanyan` | P1 | Bearer | 主题、时间线、消息详情、搜索、优先级筛选、中枢统计概览、投递记录、转发规则（只读） | 标记已读、批量已读/删除、删除消息、发布消息 | 关 |
| 月汐 | `yuexi` | P1 | 账号密码 → 会话 | 周期倒计时、异常、通知状态、跨月记录历史、每日记录、周期统计 | 记录人/经期记录增删改、日记录入 | 开（09:00，脱敏） |
| 拾帧集 | `bili-history` | P2 | 无 | 今日观看、历史、月度统计、热力图 | 搜索/筛选、视频详情、编辑备注、删除观看记录（按 bvid 软删） | 关 |
| 察新 | `chaxin` | P2 | 无 | 完整仓库列表与搜索、Release、通知历史与状态筛选、未读计数 | 添加/删除仓库、暂停/恢复监控、GitHub Token、立即检查、重发失败通知 | 关 |
| 流霞 | `liuxia` | P2 | 无 | 今日/明日朝霞晚霞、排行 | — | 关 |
| 飞檄 | `feixi` | P1 | 可选 Bearer | 检查项列表与状态汇总、搜索筛选、检查详情（周期/宽限期/通道）、最近心跳记录与 7 天状态翻转 | 暂停/恢复监控 | 关 |
| 观复 | `guanfu` | P1 | 无 | 近 30 天概览（收支合计/逐日趋势/来源分布）、时间轴事件与搜索筛选、事件详情、数据源同步状态、逐次同步历史 | 手动触发全量/单源同步 | 关 |
| 司寤 | `siwu` | P1 | 可选访问口令 → 会话 Cookie | 概览统计、监控源列表与调度状态、源详情与订阅地址、源条目、运行记录、通知投递记录 | 立即运行源、删除条目 | 关 |
| 知常 | `zhichang` | P2 | 可选 Bearer | 今日概览与昨日对比、指标基线对比、指标趋势（近 30 天）、睡眠记录、单晚睡眠分期与夜间生理指标、运动记录、运动心率曲线、心电记录、数据覆盖、数据来源与同步状态 | — | 关 |
| whoami | `whoami` | 网页 | 无 | — | — | — |
| 图切 | `tuqie` | 网页 | 可选 Basic | — | — | — |
| 风月 | `fengyue` | 网页 | 可选 Bearer | — | — | — |

whoami 的结论依赖浏览器 JS 与 Client Hints，原生请求只能看到服务端头，结论会失真；
图切的核心是交互式切图且无持久数据；风月保留网页版。三者保留网页版。
其余 16 个应用提供原生界面（P0 3 个、P1 9 个、P2 4 个）。

矩阵事实来源是 `IntegrationCatalog.all`，与 `ServiceCatalog.all` 一对一（`validate()` 会拦住
缺项、重复、以及给网页版应用声明原生能力）。两者刻意分开：`ServiceCatalog` 描述「怎么访问」，
`IntegrationCatalog` 描述「原生能做什么」，所以 `zm-catalog` 与 Nginx 生成器都不受影响。

## 2. 分层与文件

```
SwiftUI
  NativeServiceScreen（路由壳）
    ├─ HuozhiScreen / QiansiScreen / QingyeScreen      P0，各自 Model
    ├─ MujianScreen … SiwuScreen                       P1，读屏 + 轻写
    └─ BiliHistoryScreen / ChaxinScreen / LiuxiaScreen / ZhichangScreen P2，只读
  ServiceConfigView / ServiceSettingsListView / SecretField / IntegrationStatusBanner
        │
IntegrationCenter（@MainActor @Observable，AppModel 持有）
  ├─ SecretStore（Keychain 同步读）
  ├─ IntegrationPreferencesStore（独立 UserDefaults key）
  ├─ IntegrationCache（actor，Application Support）
  └─ IntegrationReminderScheduler（UNUserNotificationCenter）
        │
IntegrationHTTP + 各应用 Client（struct，Sendable）
        │
ZhongmiaoCore（纯 Foundation，可单测）
  IntegrationCatalog / IntegrationRouter / IntegrationEnvelope
  IntegrationReminder / 各应用 Planner / QiansiLocalDate / HuozhiDraft
```

| 目录 | 内容 |
| :-- | :-- |
| `Packages/ZhongmiaoCore/Sources/ZhongmiaoCore/Integration/` | 注册表、分流、信封、提醒预算、业务纯逻辑 |
| `Sources/Shared/Integrations/` | 凭据、HTTP、缓存、中心、调度、各应用 Client 与 Model |
| `Sources/Shared/Features/Native/` | 16 个原生页、路由壳、横幅、菜单、刷新修饰器 |
| `Sources/Shared/Features/Settings/` | 接入配置列表与 `SecretField` |

关键约束：`ZhongmiaoCore` 仍只依赖 Foundation。所有易错逻辑（时间解析、提醒排程、
草稿状态机、信封解包）都在里面，`swift test` 不需要模拟器即可覆盖。

## 3. 分流规则

`IntegrationRouter.resolve(serviceID:hasExplicitURL:preferWeb:hasNativeTarget:)` 是唯一入口：

1. 用户勾了「优先使用网页版」 → **网页**（显式选择优先）。
2. 通知带原生条目目标（某场演出、某天日记…） → **原生**，直接落到那一条。
3. 通知深链带明确页面地址 → **网页**（没有更精确的原生目标时，网页地址才是准的）。
4. 已接入且未关闭原生 → **原生**。
5. 其余 → **网页**。

`IntegrationDestination` 的 `.unconfigured` 用于地址还没配好时给配置引导，不锁死页面。

### 3.1 通知直达条目

只带服务 ID 的深链只能落在应用首页——「明天有场演出」点进去还要自己再找一遍。
提醒里因此多带一个**目标**（`NativeTarget`：`kind` + `identifier`），点通知直达那一条。

| 应用 | kind | identifier | 落点 |
| :-- | :-- | :-- | :-- |
| 牵丝 | `anniversary` / `event` / `reminder` | 原始 id | 展开该条并滚到它 |
| 青野集 | `care` | `yyyy-MM-dd` | 聚焦那一天的分组；远期日期单独列一组 |
| 吾身 | `diary` | `yyyy-MM-dd` | 直接切到那一天 |
| 慎始 | `task` | 任务 id | 展开该任务并滚到它 |

目标通过通知 `userInfo` 的 `integrationTargetKind` / `integrationTargetID` 传递，
由 `PlannedReminder` 在构造时自动写入，调度器不用各自记得塞键。

调试时可用环境变量直接注入目标，验证「目标 → 页面定位」整条链路：

```bash
SIMCTL_CHILD_ZM_TARGET_SERVICE=qiansi \
SIMCTL_CHILD_ZM_TARGET_KIND=event \
SIMCTL_CHILD_ZM_TARGET_ID=<原始 id> \
xcrun simctl launch --terminate-running-process booted im.yufei.zhongmiao
```

## 4. 凭据

### 4.1 存储

- 钥匙串 service：`im.yufei.zhongmiao.integrations`；account 是应用 id（`huozhi`）或
  `legacy.mujian` / `legacy.ntfy`（传言访问令牌沿用此账号）/ `legacy.relay`。
- 值是 `IntegrationCredential` 的 JSON：`token` / `username` / `password` / `jwt` /
  `sessionCookie` / `sessionCookieName` / `expiresAt` / `updatedAt`。
- 可访问性 `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`，不同步 iCloud。
- macOS 先试数据保护钥匙串，遇 `errSecMissingEntitlement` / `errSecParam` 退回传统钥匙串。
- **任何钥匙串失败都直接报错，绝不回退明文**。

### 4.2 从明文迁移

`LegacySecretMigration.run()` 在 `AppModel.init` 里、读取设置之前执行：用 `JSONSerialization`
读 `zhongmiao.settings.v1` 原始 JSON，取出 `mujianToken` / `ntfyToken`（旧版传言令牌）/ `relaySecret`，
写钥匙串 → 读回校验 → 从原始 JSON 删除 → 写回。单项失败只保留该项并记警告，不清空；
钥匙串已有值时跳过，因此天然幂等。

`AppSettings` 已删除这三个字段；`AppModel` 用计算属性 `mujianToken` / `chuanyanToken` / `relaySecret`
读 `SecretStore`，`ShowStore.refresh(settings:token:)`、`buildTargets`、`pushReadStateToServer`、
`uploadPushToken` 都改读钥匙串。设置页与传言主题页的明文输入换成 `SecretField`
（SecureField + 已保存/未设置 + 保存/清除）。

### 4.3 状态机

`.noAuth` / `.unconfigured` / `.checking` / `.valid(checkedAt)` / `.expired(reason)` / `.invalid(reason)`。
`isUsable` 决定写操作是否可用，`needsAttention` 决定是否在原生页顶部挂「凭据已失效 · 重新授权」横幅。

### 4.4 校验端点

| 应用 | 校验方式 |
| :-- | :-- |
| 货殖 | `POST /api/auth/login` → `GET /api/auth/me`，`expire_in` 记过期时间 |
| 牵丝 | `GET /api/v1/health`（鉴权门内，401 即需要 Token） |
| 青野集 | `GET /healthz` |
| 幕间 | `GET /api/stats` |
| 吾身 | `POST /api/v1/auth/login` → `GET /api/v1/diaries/stats?tz=` |
| 慎始 | `GET /api/auth/status` → 需要口令则 `POST /api/auth/login`，再 `GET /api/bootstrap` |
| 蜂巢 | `GET /api/torrents/stats` |
| 传言 | `GET /api/v1/hub/topics`（Bearer，需要 `subscribe` 权限） |
| 月汐 | `POST /login`（表单）→ 从 `Set-Cookie` 取会话 → `GET /api/records` |
| 拾帧集 / 察新 / 流霞 | `GET /api/health` |
| whoami / 图切 | `GET /api/whoami` / `GET /api/health`（仅用于连通性） |
| 风月 | `GET /api/stats`（仅用于连通性） |
| 飞檄 | `GET /api/v3/checks/`（可选 Bearer，对应 `FEIXI_TOKEN`） |
| 观复 | `GET /healthz` |
| 司寤 | `GET /api/me` → 需要口令则 `POST /api/login` 换 `siwu_session` 会话 Cookie（30 天）→ `GET /api/stats` |
| 知常 | `GET /api/metrics`（可选 Bearer，对应 `ZHICHANG_TOKEN`） |

鉴权类型有 `.none` / `.bearerToken` / `.login` / `.sessionCookie` / `.passcode` 五种。
访问口令（`.passcode`，目前用于司寤的 `SIWU_PASSWORD`）在接入设置里填写一次，验证成功即换取
`siwu_session` 会话 Cookie 并随凭据保存；口令与 Cookie 都只进钥匙串。服务端未配置口令时留空即可。

保存策略是**先验证、后落库**：验证失败不会覆盖现有可用凭据。`credentialOptional` 为真的应用
（牵丝、幕间、慎始、蜂巢、飞檄、司寤、知常）允许空凭据保存/验证，因为服务端不校验时令牌本来就可以为空
（司寤在启用口令时会给出「请填写访问口令」的明确提示）；传言必须带令牌。

401 的处理：登录型应用先用钥匙串里的账号密码静默重登一次，仍失败才标 `.expired`。
密码只进钥匙串，不进日志、不进对话。

## 5. HTTP 与错误

`IntegrationHTTP` 只负责拼地址、带凭据、判状态、转错误；信封与 DTO 由各 Client 自己解。

- 基址来自 `ServiceURLResolver`（`AppModel.url(for:)`），三种地址模式与逐服务覆盖照旧。
- 15s 请求超时 / 30s 资源超时，UA `Zhongmiao/0.1`，强制 `Accept: application/json`，
  `requestCachePolicy = .reloadIgnoringLocalCacheData`。
- `httpShouldSetCookies = false`：月汐与司寤的会话 Cookie 手动从钥匙串取、写成 `Cookie: session=…`
  或 `Cookie: siwu_session=…`，不污染全局 Cookie 罐，也就不会和 WebView 的登录态互相踩。
- 写请求**不自动重试**。GET 只提供一次手动重试入口。
- 响应是 HTML 就抛 `.notJSON`（牵丝未知路径会回 SPA HTML，不识别会被误判成解析失败）。
- 错误统一为 `IntegrationAPIError`：`.unauthorized` / `.forbidden` / `.rateLimited(retryAfter:)` /
  `.http(status:message:)` / `.notJSON` / `.decoding` / `.transport` / `.notConfigured`。
  3xx 视为凭据失效（月汐 303 跳 `/login` 即此路径）。

信封各家不同，只做必要 helper、不做通用协议：牵丝裸 JSON；青野/货殖 `{code,message,data}`；
蜂巢 `{success,…}`；拾帧集 `{status,data}`；其余裸 JSON 或 `{error}`。

## 6. 缓存与降级

`IntegrationCache`（actor）每应用一个文件：
`Application Support/Zhongmiao/integrations/<id>.json`，包装 `IntegrationCache.Snapshot<Payload>`
（`fetchedAt` + `payload`）。原子写；解码失败把文件改名 `.corrupt-<ts>.json` 而不是静默覆盖；
文件标记 `isExcludedFromBackup`，保护级别 `completeUntilFirstUserAuthentication`。

刷新时机：进入页面 `.task`、下拉刷新、网络恢复、回前台且距上次超过 5 分钟。
集成数据不进 `BGAppRefreshTask`（时间片短且已被通知同步与演出刷新占用）；
本地提醒按最近一次前台快照排程，App 被杀后照常投递。

| 情况 | 表现 |
| :-- | :-- |
| 未配置凭据 | 横幅「需要连接」，保留网页版入口 |
| 401 / 403 | 横幅「凭据已失效」，写操作禁用，缓存仍可读，重授权后自动重试一次 |
| 429 | 显示「请求过于频繁」，按 `Retry-After` 提示，不自动重试 |
| 5xx / 超时 | 旧缓存 + 错误横幅 + 重试，**不清缓存** |
| HTML 冒充 JSON | `.notJSON`，提示接口不可用并给网页版入口 |
| 货殖写超时 | 进入「结果未知」，刷新流水核对，**绝不自动重发** |
| 服务不可达 | 离线横幅，恢复网络自动刷新 |
| 低频/危险操作 | 跳网页版 |

## 7. 原生提醒

`IntegrationReminderScheduler` 只注册一个类别 `im.yufei.zhongmiao.integration`，动作「查看」
（仅前台）；点击后带 `integrationServiceID` 交给 `NotificationDelegate` 路由到原生页。

- ID 形如 `integration.<service>.<kind>.<stableKey>.<yyyyMMdd>`，`stableKey` 只保留字母数字
  与 `-_`、截断 40 字符。清理按 `integration.<service>.` 前缀，绝不碰 `show.` 前缀的演出提醒。
- 预算：每应用 12 条、总计 48 条（系统单 App 上限 64），过期项先丢、按 id 去重、按时间取最近的。
- 开关与时刻存 `IntegrationPreferences`（`zhongmiao.integrations.v1`），不进 `AppSettings`；
  默认时刻：青野 08:00、吾身 21:00，其余 09:00。
- 不主动弹权限，设置里提供「开启提醒」，复用 `NotificationScheduler.requestAuthorization()`。

| 应用 | 规则 |
| :-- | :-- |
| 牵丝 | 纪念日按服务端 `remindDays` 逐档排（7/3/1/0）；约会按提前天数；自定义提醒按 `dueAt` 的钟点 |
| 青野集 | 按到期日汇总成每日一条养护摘要（最多列 3 项 + 总数），过期任务归到今天 |
| 吾身 | 本地补充：当天没有日记且时刻未到时提醒一次；系统通道：每日固定时刻重复，文案可自定义 |
| 慎始 | 取 `/api/reminders/due` 的 `fireAt`，无时刻的用全局时刻 |
| 月汐 | 下次周期倒计时，文案脱敏（只写「有新的周期提醒」） |
| 幕间 | 沿用现有 `ShowScheduler`，不重复排 |

### 写入系统日历与提醒事项

本地通知之外多一条通道，**由系统持有**：App 被杀、描述文件 7 天过期都照旧到点，
也不占 48 条通知预算。免费个人账号没有 APNs，这是唯一能长期可靠到点的手段
（`docs/推送方案.md` 的 APNs 中继在此账号条件下不可实施，已冻结）。

- **开关**：每个应用一个 `systemRemindersEnabled`，默认**关闭**——写进用户日历是有
  侵入性的操作，必须显式开启。多数应用与本地通知共用同一份 `PlannedReminder` 计划；
  吾身使用独立的每日计划，本地通知只作为“今天未写”的可选补充。吾身的系统提醒与本地补充互斥，避免同一时刻重复提醒。
- **通道选择**：生日/纪念日这类年度项写**日历**（`EKEvent` + 每年 recurrence，
  保留提醒时刻，不转成全天）；其余有明确时刻的写**提醒事项**（`EKReminder` + 到期时间）。
  农历日期无法用 EventKit 的年度规则表达，仍写提醒事项并按次更新。见 `SystemAnchor.channel`。
- **每日重复**：吾身的系统计划带 `repeatsDaily`，使用稳定键 `daily` 写入一条
  `EKReminder`，由系统按 `.daily` recurrence 自行推进；`fireDate` 只表示下一次未来触发。
  它无法在 App 不运行时检查当天是否已写日记，因此与本地条件提醒是两种语义。
- **幂等**：`EKEvent` 没有可自由写入的业务字段，所以把 `zm-anchor:<identifier>`
  作为一行写进备注，同步时按它匹配更新；标识来自 `PlannedReminder` 的 id
  （`integration.<service>.<kind>.<key>.<date>`），各应用 Planner 不需要改。
  系统写入按服务串行并合并连续变更；提醒事项若已存在同标识重复项，会保留一条并自动清理其余项。
- **安全红线**：只在众妙自建的「众妙」日历/提醒列表里操作；建不出来就**整体跳过**，
  绝不退到用户默认日历里写入；也只删除带锚点标记、且本轮计划里已不存在的条目。
- **预算**：每应用 60 条、合计 200 条（`SystemAnchorBudget`），防止刷爆用户日历。
- **回跳**：日历事件写 `url` 字段，提醒事项没有该字段、深链落在备注里；
  两者都是 `zhongmiao://service/<id>?target=&id=`（免费账号没有 Universal Links）。
- 代码：`ZhongmiaoCore/Integration/SystemAnchor.swift`（纯逻辑，可单测）+
  `Sources/iOS/SystemCalendarWriter.swift`（EventKit 写入，仅 iOS）。

## 8. 各应用数据流

### 货殖（P0，唯一有金额写入）

```
缓存 → /api/auth/me → /api/books（选默认书）
     → 并发 /api/accounts、/api/categories、/api/statistics/assets、/api/transactions?page_size=30
流水页 → /api/transactions?page=&page_size=30&keyword=&type=&account_id=&category_id=&start_date=&end_date=
       → 按日合并、去重；翻页只追加受影响的日期分组
提交 → POST /api/transactions
  成功 → 刷新流水/账户/资产
  超时/断连 → draft = .unknown → GET /api/transactions?start_date=今天
            → 按金额+账户+日期+描述匹配：命中提示「已保存」，否则交用户决定，禁止再次提交
编辑 → PUT /api/transactions/{id}（补丁语义：只提交改动字段）
删除 → DELETE /api/transactions/{id}；回收站 GET /api/transactions/deleted；恢复 POST /api/transactions/{id}/recover
预算 → POST /api/budgets、PUT /api/budgets/{id}（补丁）、DELETE /api/budgets/{id}
统计 → GET /api/statistics?book_id=&start_date=&end_date=&dimension=all
     → 汇总、分类排行、按天趋势；GET /api/statistics/assets/timeline?months=6 取资产曲线
```

- `HuozhiDraft` 状态机在 Core，可单测：`draft → submitting → confirmed | unknown`。
- 金额 UI 用 `Decimal`，只在 JSON 边界转 `Double`；`book_id` 必须是具体书籍，不能用 0。
- API Key 只能读公开账单，原生记账必须走账号密码登录；信用卡余额符号相反（转入即减债）。
- 流水编辑只开放金额、日期、描述、备注与（收/支的）账户/分类；转账账户关系仍留网页版，
  避免误改一侧造成余额与流水不一致。
- 网页版仍负责：分期、借贷、报销、导入导出、对账、账户与分类管理。

### 牵丝（P0）

```
缓存 → /api/v1/people?limit=50、/anniversaries、/reminders/upcoming?days=30、
       /events?from=今天&to=+30d&limit=50、/dashboard/stats
→ 按日期合并分组 → 渲染 + 生成提醒计划
完成提醒 → POST /api/v1/reminders/{id}/done；新建 → POST /anniversaries | /events
```

- 业务时间是**无时区的本地墙钟字符串**，用 `QiansiLocalDate` 解析
  （`yyyy-MM-dd'T'HH:mm:ss` / `yyyy-MM-dd'T'HH:mm` / `yyyy-MM-dd`），不要用带 offset 的 ISO8601，
  否则提醒会偏几个小时。
- 编辑走「读—改—写」：`PUT /anniversaries/{id}` 与 `PUT /events/{id}` 都是整行覆盖，
  客户端先 `GET` 原始对象，只替换表单管理的字段，其余列按原值回写（见 `QiansiClient`）。
  约会的开销/礼金派生字段不回传，避免服务端按错误口径重算或误判「已关联账单」。
- 派生提醒 id（`anniv:` / `promise:` / `contact:`）只允许 `POST /done`，不能 PUT/DELETE。
- 联系人详情按需拉取：`GET /people/{id}/timeline`、`/intimacy`、`/intro-path`、`/fields`；
  认识路径依赖服务端「我是谁」设置，未设置时 400 单独降级，不影响其余内容。
- 全局搜索 `GET /search?q=&limit=` 跨联系人/约会/备忘/往来/纪念日；提醒新建 `POST /reminders`、
  删除 `DELETE /reminders/{id}`，派生提醒（`anniv:` / `promise:` / `contact:`）只能完成不能删除。

### 青野集（P0，无鉴权）

```
缓存 → /api/rooms、/api/plants、/api/tasks（全部进行中）、/api/care-logs?limit=60
完成 → POST /api/tasks/{id}/done {note}；推迟 → POST /api/tasks/{id}/postpone {days,note}
记养护 → POST /api/care-logs {plantId,type,title,note,at}
全部任务 → GET /api/tasks?includeDone=true（原生按植物/停用状态筛选）
养护日志 → GET /api/care-logs?limit=200（原生按植物/类型筛选）
设置 → GET /api/settings；PUT /api/settings {workdays}；PUT /api/settings/digest-hour {hour}；
       PUT /api/settings/notify {url}；POST /api/notify/test
```

- 不用 `/api/tasks/today`：非工作日会返回空数组，原生按全量任务自行算逾期/今天/本周。
- 不用 `/api/tasks/upcoming`：14 天窗口会把远期任务挡在外面；`/api/tasks` 无窗口限制。
- 完成后的 `nextDue` 保留当前时刻，展示时归一化到日期。

### 其余应用

| 应用 | 读 | 写 |
| :-- | :-- | :-- |
| 幕间 | `/api/records`（分页 + `q` 过滤）、`/records/search`、`/records/{id}`、`/dashboard` | `POST /records` 录入；`PUT /records/{id}` 编辑与改观看态 |
| 吾身 | `/diaries/by-date/{date}`、`/diaries/recent`、`/diaries/search?q=`、`/diaries/stats?tz=`、`/diaries/exists?start=&end=`（月历） | `POST /diaries {date, content}` 写正文 |
| 慎始 | `/api/tasks?smart=&q=&status=&priority=&date=&limit=`、`/api/tasks/{id}`（详情含子任务/关联/标签）、`/habits`、`/reminders/due`、`/stats` | `POST /api/tasks/{id}/done {completed}`（幂等，不用 `/toggle`）、习惯打卡、`POST /api/tasks/{id}/subtasks`、`PATCH|DELETE /api/subtasks/{id}` |
| 蜂巢 | `/api/torrents/stats`、`/api/torrents`（含 save_path/content_path/tracker 等）、`/api/torrents/{hash}/limit`、`/api/rss/status` | `perform(action:hash:)`：暂停/继续/校验；`setUploadLimit`：单任务上传限速 |
| 传言 | `/api/v1/hub/topics`、`/api/v1/hub/topics/{topic}/messages?since_time=&after=&limit=`、`/api/v1/hub/messages?q=` | `POST /api/v1/messages/batch`（`action:"read"`，≤200/批）、`DELETE /api/v1/hub/topics/{topic}/messages/{id}`、`POST /api/v1/hub/topics/{topic}/messages` |
| 月汐 | `/api/notification/status`、`/api/anomaly`、`/api/stats`（按人聚合的周期统计） | —（只给倒计时，详情留网页版） |
| 拾帧集 | `view_at` 用 epoch 秒；`/api/history/all`、`/api/history/search`、`/api/viewing/monthly-stats`、`/api/daily/daily-count` | — |
| 察新 | `/api/repos`、`/api/notifications`（limit 20）；`0001-01-01` 按「无」处理 | —（不调 `/api/settings`，会漏 GitHub Token） |
| 流霞 | `/api/today`、`/api/cities`、`/api/rankings?start=&end=` | —（不无界拉 `/api/data`） |

### 流霞的质量分档（与网页版同一套）

质量是 0–2.5+ 的「烧」刻度，分档写进 `LiuxiaQualityScale`，原生与网页必须一致：
`微微烧 <0.05`、`小烧 <0.2`、`小烧到中等烧 <0.4`、`中等烧 <0.6`、`中等到大烧 <0.8`、
`不完美大烧 <1.0`、`典型大烧 <1.5`、`优质大烧 <2.0`、`世纪大烧 <2.5`、`超级大烧`。
原生把 **≥1.5 视为「优质」**，用于顶部「更值得看」与「未来一周的优质场次」。

排程细节：
- 同一天、同一类型、同一城市会有多个模型（`model`）的记录，`LiuxiaForecast.bestPerSlot` 取质量最高的一条。
- 「下一场」按**时间最近**取（不是质量最高）；质量更高的优质场次单独用「更值得看」一行提示。
- 缺 `time` 的场次无法判断先后，不参与倒计时与排序。
- `/api/today` 只覆盖今明；未来一周的优质场次来自 `/api/rankings?start=today&end=+7d`。
- 缓存里的 `cachedDay` 与当前日期不一致时强制刷新，否则跨天后「今天/明天」会标错。

### 两个写入口的安全做法（实测踩过的坑）

- **幕间的 PUT 会清空字段**。`PUT /api/records/{id}` 虽然注释写着「部分更新」，实际只对
  `date` 生效：只发 `{"watched":true}` 会把剧目名、座位、分类、备注全部写成零值（本地实例实测复现）。
  所以「标记已观看」走**读—改—写**：先取该记录的原始 JSON，只替换 `watched`，再整份回写，
  未识别的字段也原样带回去，避免服务端将来加字段后被抹掉。
- **吾身覆盖正文与元数据**。`POST /api/v1/diaries` 是 upsert，未显式传入的 `mood` /
  `scenarios` / `tags` 保持原值（nil 切片表示「不改」）。原生保存现在会带上表单里的
  完整元数据，所以「清空标签/场景」能同步生效；保存前仍用 `updated` 与基线比对，
  发现别处改过就先弹「覆盖 / 载入服务器版本」，不静默覆盖。
- **牵丝的 PUT 也是全量覆盖**。`PUT /api/v1/anniversaries/{id}` 走的是 `UPDATE ... SET` 全列更新，
  不带的列会被写成零值（只发 `{"title":...}` 会 400 拒绝，因为 title 与 date 必填；
  带上 title+date 但漏掉其他列则其余列被清空）。所以编辑时按**原始记录回写**：
  客户端要求传入原对象，未改动的字段按原值一起带上。

### 第二批新增的写入口

- **青野照片**：`POST /api/diaries` 是 multipart，字段 `plantId` + 单张 `image` + `caption/takenAt`。
  客户端先把所选照片统一转成 JPEG（`ImageTranscoder`），避免 HEIC 原样上传后网页端不显示。
  删除日记是硬删记录，磁盘图片不清理。
- **房间**：只做「新建 + 删除」。列表接口不返回 `isOutdoor`，而 `PUT /rooms/{id}` 又是整行覆盖，
  拿不到原值的重命名会把室外房间写成室内，所以重命名仍留网页版。
- **幕间照片**：两步——先 `POST /api/upload`（multipart 字段 `file`）拿 `key`，再
  `POST /records/{id}/photos {"key": …}` 关联；删除只解关联，不删存储文件。
  剧种/演员只做新建与删除；改名仍是整行覆盖，留网页版。
- **吾身媒体**：`POST /media`（multipart 字段 `file`）上传后，把
  `<img src="/api/v1/files/media/{id}/{file}">` 追加进正文并立即保存——服务端靠解析正文重建
  `diary_images`，不写标签就不会建立关联。图片读取走带 Bearer 的 `/files/media/...`，
  不把令牌拼进图片 URL。
- **拾帧删除**：`POST /api/delete/history` 是空实现；真正可用的是
  `DELETE /api/delete/batch-delete`，按 `bvid` 软删除且**没有恢复接口**。原生只允许单条删除并二次确认。
- **察新删除**：`DELETE /api/repos/{id}` 在配置了 GitHub Token 时会先在 GitHub 取消 star，
  失败返回 502；`PATCH` 只认 `monitored / ignore_pattern / track_tags`。Token 设置仍留网页版。
- **月汐每日记录**：`/api/daily` 是 JSON（GET/POST/DELETE），`person_id` 在查询串，
  流量等级 1=少 / 2=中 / 3=多。写入仍是会话 Cookie，沿用运行时凭据 + 静默重登。

### 第三批：配套的后端增补

第三批的几项能力在客户端侧做不到，给对应 Go 服务补了**加法式**接口，不改既有契约：

- **蜂巢**：`POST /api/torrents/add` 接收 `{urls, save_path, category, tags, stopped}`，
  走 qBittorrent 的 `urls` 表单字段；只接受 magnet / http(s)，多行可一次提交多个。
- **月汐**：新增 JSON 写接口 `POST /api/persons`、`PUT|DELETE /api/persons/{id}`、
  `POST /api/records`、`PUT|DELETE /api/records/{id}`，全部校验对象属于当前会话用户。
  网页端也全部切到这套 JSON 接口，旧的 `/record/*`、`/person/*` 表单 POST handler 与路由已删除，
  只保留 `GET /person/edit` 编辑页。
- **拾帧集**：补上前端一直在调、后端却缺失的 `GET /api/history/remarks` 与
  `POST /api/history/update-remark`；备注按 `bvid + view_at` 定位，跨年度表汇总，上限 2000 字。
- **幕间**：新增 `POST /api/venues`、`PUT|DELETE /api/venues/{id}`。场馆改名会在同一事务里
  改写 `records.address`，否则下一次 rescan 会把旧场馆重新建出来；有演出引用时禁止删除。
- **青野集**：房间列表补返 `isOutdoor`（原生改名才能保留室内/室外标记）；新增
  `POST /api/plants/{id}/photo`（multipart 字段 `image`，≤8MB，jpg/png/webp）用于植物头像。
- **察新**：新增 `GET /api/settings/public`（不回显 Token，只给 `github_token_set` 与末四位提示）
  与 `PUT /api/settings/github-token`（只改 Token，读取完整设置后覆盖单字段）。

### 登录型应用的凭据：运行时优先，别只靠持久化

登录型应用（吾身、货殖、月汐）登录后换到的是会话 cookie 或 JWT。这份凭据如果没能写进钥匙串
（模拟器上未签名的包、无钥匙串权限的环境），内存里若也不留一份，就会出现
**「明明登录成功了却读不到凭据」**：页面能显示数据（那次登录确实成功），但下一次写操作
拿不到凭据，静默失败。

现在的做法：

- `IntegrationCenter` 保留一份**运行时凭据**，验证通过即写入；`credential(for:)` 优先读它。
- `SecretStore.save` 在钥匙串写入失败时**仍先更新内存**，并把错误抛给上层记日志
  （原来 `try?` 把错误吞了，内存也不更新，表现为「状态正常但凭据是旧的」）。
- 冷启动时静默登录可能还没回来，原生页面的数据加载要**自己先静默登一次**再取数据，
  别把「还没登录」当成「凭据已失效」抛出去。

### 后端返回 JSON null 与 303 重定向

- **空数组可能编码成 `null`**。Go 里 nil slice 直接 `json.Encode` 就是 `null`：
  月汐的 `/api/anomaly` 在没有异常时返回 `null`，客户端按数组解码必然报
  「未能读取数据，因为数据丢失」，整页一直显示「刷新失败」。客户端要认这个 `null`。
- **写接口可能是表单端点，且成功后 303 重定向**。月汐的登录与导入仍是表单端点，
  成功回 303。`IntegrationHTTP` 因此提供 `allowsRedirect`：开启后 3xx 当成功而不是错误。
  经期与记录人的写入已统一为 JSON，不再走表单。

## 9. 设置与重授权

- 设置 → **服务与接入**：唯一入口，按应用分类分组（与首页一致），行内给地址、优先级、
  凭据状态点、置顶/隐藏/通知标记。不再有按 P0/P1/P2 分组的第二个列表。
- 单个服务页（`ServiceConfigView`）：地址覆盖、鉴权凭据、可读/可写清单、保存并验证、清除凭据、
  过期时间与最近验证时间、通知通道、本地提醒、首页显示、打开原生页/网页版、
  「优先使用网页版」开关，以及「哪些高级操作仍在网页版」的说明。幕间令牌与传言地址令牌
  也在这里——它们就是各自服务的凭据，不再有第二个输入框。
- 原生页在未配置或失效时只挂内联横幅，不锁死页面：下方仍可看缓存、可跳网页版。

## 10. 验证

### 自动化

```bash
cd Packages/ZhongmiaoCore && swift test          # 208 个用例，含接入注册表/路由/信封/提醒/时间解析/草稿
cd ../.. && xcodegen generate
xcodebuild -project Zhongmiao.xcodeproj -scheme Zhongmiao -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
xcodebuild -project Zhongmiao.xcodeproj -scheme ZhongmiaoMac \
  -destination 'generic/platform=macOS' CODE_SIGNING_ALLOWED=NO build
```

注册表描述改动后要重生成导出（Nginx 配置不受描述影响）：

```bash
swift run --package-path Packages/ZhongmiaoCore zm-catalog > deploy/catalog.json
```

### 本地端到端

用临时数据目录起服务，不碰真实数据：

```bash
cd ~/Git/qingye  && PORT=18081 DB_PATH=/tmp/zm-qingye.db go run ./cmd/qingye
cd ~/Git/qiansi  && QIANSI_ADDR=:18080 QIANSI_DATA_DIR=/tmp/zm-qiansi QIANSI_TOKEN=dev go run ./cmd/server
cd ~/Git/huozhi  && HZ_PORT=18082 go run ./cmd/huozhi-server
```

模拟器安装 Debug 包后，用 `IntegrationDebugSeed`（仅 DEBUG 编译）通过启动环境变量预置凭据并直达页面：

```bash
xcrun simctl launch --console booted im.yufei.zhongmiao \
  -ZM_PREVIEW_SERVICE qingye \
  -ZM_QIANSI_TOKEN dev \
  -ZM_HUOZHI_USERNAME test -ZM_HUOZHI_PASSWORD test
```

`ZM_PREVIEW_SERVICE` 会按内置的 `127.0.0.1:1808x` 映射直连对应服务并跳过地址配置，
真机上要同时给 `ZM_HOST=<Mac 的局域网地址>`；配合 `xcrun simctl io booted screenshot` 可直接截图验收。

调试种子只覆盖**正在预览的那一个服务**的地址（早前对所有服务生效，会把设置里改的地址一起盖掉，
表现为「改了地址还是连老 IP」）。预览中页面顶部会标一条「调试直连 host:port」，不会悄无声息地生效。
测试账号留在真机上时，用 `ZM_SEED_CLEAR=1` 启动一次即可清空种子写入的凭据。

真机点击流程用 `ZhongmiaoUITests` 方案跑（锁屏状态下 UI 测试会以 code 74 直接退出，需先解锁）：

```bash
xcodegen generate
xcodebuild test -project Zhongmiao.xcodeproj -scheme ZhongmiaoUITests \
  -destination 'platform=iOS,id=<UDID>' DEVELOPMENT_TEAM=<TEAM> -allowProvisioningUpdates
```

### 关键回归

- **迁移**：写入含三个旧密钥的设置 JSON → 启动 → 确认 `UserDefaults` 无明文、钥匙串有值、
  传言/中继/幕间仍正常。抽查：
  `security find-generic-password -s im.yufei.zhongmiao.integrations -a legacy.ntfy -w`（传言沿用此账号）
  （不要把值贴进日志）。
- **货殖超时**：本地反代转发 POST 后返回 504 → 只产生一条流水、界面进「结果未知」、
  核对后能找到、不会自动重发。
- **牵丝时间**：非当前时区/夏令时下验证 `QiansiLocalDate` 与提醒落点。
- **通知预算**：构造超过 12 条生日/任务，确认每应用上限与清理逻辑。
- **catalog 未被污染**：`swift run --package-path Packages/ZhongmiaoCore zm-catalog | diff - deploy/catalog.json`。

## 11. 已知风险

- **ATS**：原生请求不享受 `NSAllowsArbitraryLoadsInWebContent`，只有 `NSAllowsLocalNetworking`
  覆盖局域网；公网自签或纯 HTTP 会被拦。验证不过时不静默放行，提示改用 HTTPS 或内网地址。
- **macOS 钥匙串**：无付费账号时数据保护钥匙串可能因签名能力失败，退回传统钥匙串并提示一次。
- **货殖无幂等键**：超时绝不自动重发，`HuozhiDraft` 必须覆盖「未知—核对—重试」全流程。
- **牵丝失败形态**：未配置 Token 时未知 `/api` 路径可能回 SPA HTML，必须识别成 `.notJSON`。
- **月汐服务端越权**：`/record/edit`、`/api/daily/` 等存在 IDOR；原生写入已收敛到
  校验对象归属的 JSON 接口，旧表单端点不再使用。公开部署前仍需单独修后端。
- **传言鉴权**：旧版 ntfy fork 的 `/v1/topics` 与 `/v1/search` 未做鉴权；传言已统一要求
  Bearer 令牌，并支持按 `subscribe` 权限与 `topic_patterns` 收敛可见范围。原生不扩大暴露面。
- **破坏性操作**：蜂巢删文件、图切导出一律留在网页版；月汐删记录、拾帧删记录与察新删仓库虽已原生，
  但都要二次确认（拾帧为软删不可恢复，察新可能顺带取消 GitHub star）。
- **图片上传**：统一走 `ImageTranscoder` 转 JPEG；后端对单文件大小有上限（青野/幕间 8MB、吾身 50MB），
  超限只报错不自动压缩。
- **吾身媒体关联**：只认正文里的 `<img src="/api/v1/files/media/{id}/{file}">`；
  手动改坏标签会导致图片从日记里消失（媒体本身仍在库中）。
- **月汐写接口已收敛**：记录人/经期的增删改只有一套 JSON 接口，HTTP 与网页共用，
  全部校验对象归属当前用户；旧表单 POST 端点已删除。
- **蜂巢添加链接**：后端会校验只接受 magnet / http(s)，但 http(s) 由 qBittorrent 去抓取，
  等于把 qB 当作请求发起方；自建单用户环境可接受，多租户部署前应加目标地址白名单。
- **察新/拾帧无鉴权**：这两个服务本身没有登录。察新的 Token 现在只写不读，但
  `PUT /api/settings/github-token` 任何能访问服务的人都能改；务必在 Nginx/内网层限制。
- **大响应**：拾帧集报告、流霞 `/api/data`、察新通知正文都可能很大，首屏只取小分页。
- **设置解码**：新增偏好一律独立存储并逐字段 `decodeIfPresent`；迁移必须先于首次保存。

## 9. 小组件与快捷指令

- **主屏小组件**：`ZhongmiaoWidget` 在实时活动之外新增三个只读组件——今日任务（慎始）、
  植物养护（青野集）、下载进度（蜂巢）。主 App 在启动、重连与后台同步结束后，把最近一次
  原生缓存压缩成 `WidgetSnapshot` 写入 App Group `group.im.yufei.zhongmiao`；小组件不联网、
  不读主 App 沙盒，点击统一走 `zhongmiao://service/<id>` 深链。
- **快捷指令**：新增「记一笔支出」「新建任务」「写日记」三个 App Intent，复用钥匙串凭据与
  `ServiceURLResolver`，无需打开主界面；演出盯场仍由原有 `StartShowIntent` 提供。
  「开始专注」在当前服务集合中没有对应能力，未提供空壳动作。
- **权限边界**：小组件只读 App Group 里的快照文件，不接触 Keychain；删除安装或关闭
  App Group 时快照读不到，组件显示占位而不是报错。
