import Foundation

/// 原生接入能提供的一项能力。只用于展示与验收，不参与动态派发。
public struct IntegrationCapability: Hashable, Sendable, Codable {

    public var title: String
    public var isWrite: Bool

    public init(_ title: String, isWrite: Bool = false) {
        self.title = title
        self.isWrite = isWrite
    }
}

/// 一个应用的原生接入说明。
///
/// 与 `ServiceDefinition` 分开：后者描述“怎么访问”，这里描述“原生能做什么、
/// 需要什么凭据、哪些操作仍回网页”。这样 `zm-catalog` 与 Nginx 生成器都不受影响。
public struct IntegrationDefinition: Identifiable, Hashable, Sendable, Codable {

    public enum Priority: String, Codable, Sendable, CaseIterable, Identifiable {
        case p0
        case p1
        case p2
        case web

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .p0: "P0 · 深度接入"
            case .p1: "P1 · 原生看板"
            case .p2: "P2 · 只读看板"
            case .web: "保留网页版"
            }
        }

        public var shortTitle: String {
            switch self {
            case .p0: "P0"
            case .p1: "P1"
            case .p2: "P2"
            case .web: "网页"
            }
        }

        public var sortOrder: Int {
            switch self {
            case .p0: 0
            case .p1: 1
            case .p2: 2
            case .web: 3
            }
        }
    }

    public enum AuthKind: String, Codable, Sendable, CaseIterable {
        /// 服务端没有鉴权。
        case none
        /// 共享 Token / API Key，直接放在 Authorization 头里。
        case bearerToken
        /// 账号密码换 JWT。
        case login
        /// 账号密码换会话 Cookie。
        case sessionCookie
        /// 单一访问口令换会话 Cookie（例如司寤的 SIWU_PASSWORD）。
        case passcode

        public var title: String {
            switch self {
            case .none: "无需鉴权"
            case .bearerToken: "访问令牌 / API Key"
            case .login: "账号密码"
            case .sessionCookie: "账号密码（会话）"
            case .passcode: "访问口令"
            }
        }

        public var needsCredential: Bool { self != .none }
    }

    public var serviceID: String
    public var priority: Priority
    public var authKind: AuthKind
    /// 服务端不校验时令牌可以留空（如牵丝、幕间、蜂巢）。
    public var credentialOptional: Bool
    /// API 前缀，例如 `/api`、`/api/v1`；月汐为空。
    public var basePath: String
    public var capabilities: [IntegrationCapability]
    public var summary: String
    public var webOnlyNote: String
    public var supportsReminders: Bool

    public var id: String { serviceID }

    public var reads: [IntegrationCapability] { capabilities.filter { !$0.isWrite } }
    public var writes: [IntegrationCapability] { capabilities.filter(\.isWrite) }

    public init(
        serviceID: String,
        priority: Priority,
        authKind: AuthKind,
        credentialOptional: Bool = false,
        basePath: String,
        capabilities: [IntegrationCapability],
        summary: String,
        webOnlyNote: String,
        supportsReminders: Bool = false
    ) {
        self.serviceID = serviceID
        self.priority = priority
        self.authKind = authKind
        self.credentialOptional = credentialOptional
        self.basePath = basePath
        self.capabilities = capabilities
        self.summary = summary
        self.webOnlyNote = webOnlyNote
        self.supportsReminders = supportsReminders
    }
}

/// 全部已接入应用的原生接入矩阵。
public enum IntegrationCatalog {

    public static let all: [IntegrationDefinition] = [
        IntegrationDefinition(
            serviceID: "huozhi",
            priority: .p0,
            authKind: .login,
            basePath: "/api",
            capabilities: [
                IntegrationCapability("账户余额与资产概览"),
                IntegrationCapability("信用卡账单与还款日"),
                IntegrationCapability("预算进度"),
                IntegrationCapability("分类与书籍"),
                IntegrationCapability("近期流水"),
                IntegrationCapability("流水筛选与分页"),
                IntegrationCapability("收支统计与分类占比"),
                IntegrationCapability("资产时间线"),
                IntegrationCapability("支出", isWrite: true),
                IntegrationCapability("收入", isWrite: true),
                IntegrationCapability("转账", isWrite: true),
                IntegrationCapability("信用卡还款", isWrite: true),
                IntegrationCapability("编辑流水", isWrite: true),
                IntegrationCapability("删除流水与回收站恢复", isWrite: true),
                IntegrationCapability("新建/编辑/删除预算", isWrite: true),
                IntegrationCapability("新建账本", isWrite: true)
            ],
            summary: "原生记账、流水检索/编辑/删除、收支统计、资产时间线、预算与信用卡还款",
            webOnlyNote: "分期、借贷、报销、导入导出、对账、账户与分类管理仍在网页版。",
            supportsReminders: false
        ),
        IntegrationDefinition(
            serviceID: "qiansi",
            priority: .p0,
            authKind: .bearerToken,
            credentialOptional: true,
            basePath: "/api/v1",
            capabilities: [
                IntegrationCapability("联系人"),
                IntegrationCapability("联系人详情：时间线/亲密度/认识路径/自定义字段"),
                IntegrationCapability("全局搜索"),
                IntegrationCapability("生日与纪念日"),
                IntegrationCapability("近期提醒"),
                IntegrationCapability("约会与往来"),
                IntegrationCapability("新建纪念日", isWrite: true),
                IntegrationCapability("新建约会", isWrite: true),
                IntegrationCapability("编辑纪念日", isWrite: true),
                IntegrationCapability("编辑约会", isWrite: true),
                IntegrationCapability("归档纪念日与约会", isWrite: true),
                IntegrationCapability("完成提醒", isWrite: true),
                IntegrationCapability("新建/删除提醒", isWrite: true),
                IntegrationCapability("编辑联系人", isWrite: true),
                IntegrationCapability("智能建议（纪念日/久未联系/未结借款）"),
                IntegrationCapability("月度活跃与关系分布"),
                IntegrationCapability("全局时间线")
            ],
            summary: "联系人详情、生日与约会提醒、智能建议与月度统计",
            webOnlyNote: "关系图谱、批量编辑、vCard 导入与往来金额挂账仍在网页版。",
            supportsReminders: true
        ),
        IntegrationDefinition(
            serviceID: "qingye",
            priority: .p0,
            authKind: .none,
            basePath: "/api",
            capabilities: [
                IntegrationCapability("房间"),
                IntegrationCapability("植物"),
                IntegrationCapability("养护任务"),
                IntegrationCapability("养护记录"),
                IntegrationCapability("全部任务与历史筛选"),
                IntegrationCapability("养护日志筛选"),
                IntegrationCapability("提醒与摘要设置（工作日/推送时刻/通知地址）"),
                IntegrationCapability("完成/推迟任务", isWrite: true),
                IntegrationCapability("记录浇水施肥", isWrite: true),
                IntegrationCapability("新建植物", isWrite: true),
                IntegrationCapability("编辑/删除植物", isWrite: true),
                IntegrationCapability("房间增删改", isWrite: true),
                IntegrationCapability("植物头像上传", isWrite: true),
                IntegrationCapability("养护照片浏览与上传", isWrite: true),
                IntegrationCapability("修改工作日与摘要推送时刻", isWrite: true),
                IntegrationCapability("保存通知地址与发送测试", isWrite: true)
            ],
            summary: "植物养护待办、提醒、房间与照片",
            webOnlyNote: "植物库导入、天气仍在网页版。",
            supportsReminders: true
        ),
        IntegrationDefinition(
            serviceID: "mujian",
            priority: .p1,
            authKind: .bearerToken,
            credentialOptional: true,
            basePath: "/api",
            capabilities: [
                IntegrationCapability("未来演出"),
                IntegrationCapability("全部记录与搜索"),
                IntegrationCapability("演出详情"),
                IntegrationCapability("看板与剧种/城市分布"),
                IntegrationCapability("日历视图"),
                IntegrationCapability("年度分析报告"),
                IntegrationCapability("录入演出", isWrite: true),
                IntegrationCapability("编辑演出与评分", isWrite: true),
                IntegrationCapability("批量删除记录", isWrite: true),
                IntegrationCapability("标记已观看", isWrite: true),
                IntegrationCapability("票根/现场照", isWrite: true),
                IntegrationCapability("新建/删除剧种与演员", isWrite: true),
                IntegrationCapability("场馆新建/改名/删除", isWrite: true)
            ],
            summary: "演出浏览/录入/编辑、日历、年度分析、照片与主数据",
            webOnlyNote: "批量编辑、导入导出、备份仍在网页版。",
            supportsReminders: false
        ),
        IntegrationDefinition(
            serviceID: "diarum",
            priority: .p1,
            authKind: .login,
            basePath: "/api/v1",
            capabilities: [
                IntegrationCapability("按日期读日记"),
                IntegrationCapability("最近日记"),
                IntegrationCapability("搜索正文与场景筛选"),
                IntegrationCapability("往年今日与随机日记"),
                IntegrationCapability("月历视图"),
                IntegrationCapability("连续天数与总数"),
                IntegrationCapability("写/改当天正文", isWrite: true),
                IntegrationCapability("心情、场景与标签", isWrite: true),
                IntegrationCapability("插入照片与媒体库", isWrite: true),
                IntegrationCapability("媒体库分页与回收站", isWrite: true),
                IntegrationCapability("AI 润色", isWrite: true)
            ],
            summary: "日记浏览、检索/场景筛选、往年今日、原生撰写、照片与润色",
            webOnlyNote: "导入导出仍在网页版。",
            supportsReminders: true
        ),
        IntegrationDefinition(
            serviceID: "shenshi",
            priority: .p1,
            authKind: .bearerToken,
            credentialOptional: true,
            basePath: "/api",
            capabilities: [
                IntegrationCapability("今日/逾期任务"),
                IntegrationCapability("习惯"),
                IntegrationCapability("到期提醒"),
                IntegrationCapability("统计"),
                IntegrationCapability("搜索与筛选"),
                IntegrationCapability("任务详情与子任务"),
                IntegrationCapability("清单、分组与标签"),
                IntegrationCapability("每日复盘"),
                IntegrationCapability("专注记录"),
                IntegrationCapability("操作历史"),
                IntegrationCapability("完成任务", isWrite: true),
                IntegrationCapability("习惯打卡", isWrite: true),
                IntegrationCapability("新建/编辑/删除任务", isWrite: true),
                IntegrationCapability("增删与勾选子任务", isWrite: true),
                IntegrationCapability("增删清单/分组/标签", isWrite: true),
                IntegrationCapability("写入每日复盘", isWrite: true),
                IntegrationCapability("批量完成/删除任务", isWrite: true)
            ],
            summary: "今日任务、搜索、子任务、清单/分组/标签与每日复盘",
            webOnlyNote: "批量操作、CalDAV 与导入导出仍在网页版。",
            supportsReminders: true
        ),
        IntegrationDefinition(
            serviceID: "qbhive",
            priority: .p1,
            authKind: .bearerToken,
            credentialOptional: true,
            basePath: "/api",
            capabilities: [
                IntegrationCapability("下载/做种/错误统计"),
                IntegrationCapability("种子列表与排序"),
                IntegrationCapability("RSS 状态"),
                IntegrationCapability("暂停/继续", isWrite: true),
                IntegrationCapability("校验", isWrite: true),
                IntegrationCapability("单任务上传限速", isWrite: true),
                IntegrationCapability("全局限速规则", isWrite: true),
                IntegrationCapability("删除任务（可选删除文件）", isWrite: true),
                IntegrationCapability("添加下载", isWrite: true),
                IntegrationCapability("种子详情")
            ],
            summary: "下载看板、种子详情、排序、全局限速与删除任务",
            webOnlyNote: "文件列表、RSS 编辑、文件管理与其他设置仍在网页版。",
            supportsReminders: false
        ),
        IntegrationDefinition(
            serviceID: "chuanyan",
            priority: .p1,
            authKind: .bearerToken,
            basePath: "/api/v1",
            capabilities: [
                IntegrationCapability("主题"),
                IntegrationCapability("消息时间线"),
                IntegrationCapability("消息详情"),
                IntegrationCapability("搜索与优先级筛选"),
                IntegrationCapability("标记已读", isWrite: true),
                IntegrationCapability("批量已读/删除", isWrite: true),
                IntegrationCapability("删除消息", isWrite: true),
                IntegrationCapability("发布消息", isWrite: true),
                IntegrationCapability("中枢统计概览"),
                IntegrationCapability("投递记录"),
                IntegrationCapability("转发规则（只读）")
            ],
            summary: "主题与消息浏览、批量已读、发布、统计概览与投递记录",
            webOnlyNote: "令牌管理、规则编辑与保留策略仍在网页版。",
            supportsReminders: false
        ),
        IntegrationDefinition(
            serviceID: "yuexi",
            priority: .p1,
            authKind: .sessionCookie,
            basePath: "",
            capabilities: [
                IntegrationCapability("周期倒计时"),
                IntegrationCapability("异常提示"),
                IntegrationCapability("通知状态"),
                IntegrationCapability("跨月记录历史"),
                IntegrationCapability("每日记录"),
                IntegrationCapability("周期统计"),
                IntegrationCapability("新增记录人", isWrite: true),
                IntegrationCapability("记一次经期", isWrite: true),
                IntegrationCapability("编辑/删除经期与记录人", isWrite: true),
                IntegrationCapability("日记录入", isWrite: true)
            ],
            summary: "周期倒计时、记录历史、统计与每日记录",
            webOnlyNote: "导出仍在网页版。",
            supportsReminders: true
        ),
        IntegrationDefinition(
            serviceID: "bili-history",
            priority: .p2,
            authKind: .none,
            basePath: "/api",
            capabilities: [
                IntegrationCapability("今日观看"),
                IntegrationCapability("历史列表"),
                IntegrationCapability("月度统计"),
                IntegrationCapability("热力图"),
                IntegrationCapability("搜索标题与 UP 主"),
                IntegrationCapability("按主分类筛选"),
                IntegrationCapability("视频详情"),
                IntegrationCapability("编辑备注", isWrite: true),
                IntegrationCapability("删除观看记录", isWrite: true)
            ],
            summary: "观看记录、搜索、详情、备注与统计看板",
            webOnlyNote: "导出、热门与标题分析仍在网页版。",
            supportsReminders: false
        ),
        IntegrationDefinition(
            serviceID: "chaxin",
            priority: .p2,
            authKind: .none,
            basePath: "/api",
            capabilities: [
                IntegrationCapability("仓库列表与搜索"),
                IntegrationCapability("Release 通知"),
                IntegrationCapability("通知历史与状态筛选"),
                IntegrationCapability("未读/失败计数"),
                IntegrationCapability("添加监控仓库", isWrite: true),
                IntegrationCapability("暂停/恢复监控", isWrite: true),
                IntegrationCapability("删除仓库", isWrite: true),
                IntegrationCapability("GitHub Token 安全设置", isWrite: true),
                IntegrationCapability("立即检查全部仓库", isWrite: true),
                IntegrationCapability("重发失败通知", isWrite: true)
            ],
            summary: "版本发布动态、仓库与 Token 管理",
            webOnlyNote: "检查间隔、翻译与通知渠道等设置仍在网页版。",
            supportsReminders: false
        ),
        IntegrationDefinition(
            serviceID: "liuxia",
            priority: .p2,
            authKind: .none,
            basePath: "/api",
            capabilities: [
                IntegrationCapability("今明两天的朝霞与晚霞"),
                IntegrationCapability("下一场倒计时"),
                IntegrationCapability("未来一周的优质场次"),
                IntegrationCapability("多模型取最优与城市筛选")
            ],
            summary: "朝霞晚霞预报与观赏窗口",
            webOnlyNote: "历史归档、导出仍在网页版。",
            supportsReminders: false
        ),
        IntegrationDefinition(
            serviceID: "whoami",
            priority: .web,
            authKind: .none,
            basePath: "",
            capabilities: [],
            summary: "网络身份诊断",
            webOnlyNote: "结论依赖浏览器 JS 与 Client Hints，原生请求会失真，保留网页版。"
        ),
        IntegrationDefinition(
            serviceID: "tuqie",
            priority: .web,
            authKind: .none,
            basePath: "/api",
            capabilities: [],
            summary: "图片切割工具",
            webOnlyNote: "核心是交互式切图且没有持久数据，保留网页版。"
        ),
        IntegrationDefinition(
            serviceID: "fengyue",
            priority: .web,
            authKind: .bearerToken,
            credentialOptional: true,
            basePath: "/api",
            capabilities: [],
            summary: "影片元数据刮削与整理",
            webOnlyNote: "暂未提供原生界面，保留网页版。"
        ),
        IntegrationDefinition(
            serviceID: "feixi",
            priority: .p1,
            authKind: .bearerToken,
            credentialOptional: true,
            basePath: "/api/v3",
            capabilities: [
                IntegrationCapability("检查项列表与状态"),
                IntegrationCapability("状态汇总与筛选搜索"),
                IntegrationCapability("检查详情与周期/通道"),
                IntegrationCapability("最近心跳记录与状态翻转"),
                IntegrationCapability("暂停/恢复监控", isWrite: true)
            ],
            summary: "检查项状态看板、心跳记录与暂停/恢复",
            webOnlyNote: "新建、编辑、删除检查项与通知渠道配置、项目设置仍在网页版；访问令牌对应 FEIXI_TOKEN，未配置时可留空。"
        ),
        IntegrationDefinition(
            serviceID: "guanfu",
            priority: .p1,
            authKind: .none,
            basePath: "/api/v1",
            capabilities: [
                IntegrationCapability("时间轴事件流"),
                IntegrationCapability("区间总览：收支合计、逐日分布与来源分布"),
                IntegrationCapability("事件搜索与来源筛选"),
                IntegrationCapability("事件详情：金额、地点与来源链接"),
                IntegrationCapability("数据源同步状态"),
                IntegrationCapability("逐次同步历史"),
                IntegrationCapability("手动触发同步", isWrite: true)
            ],
            summary: "个人数据时间轴、区间总览与来源同步状态",
            webOnlyNote: "端点配置、导入导出、通知渠道与策略设置仍在网页版。"
        ),
        IntegrationDefinition(
            serviceID: "siwu",
            priority: .p1,
            authKind: .passcode,
            credentialOptional: true,
            basePath: "/api",
            capabilities: [
                IntegrationCapability("概览统计：源、条目、今日新增与 24 小时错误"),
                IntegrationCapability("监控源列表与调度状态"),
                IntegrationCapability("源条目浏览与订阅地址"),
                IntegrationCapability("运行记录"),
                IntegrationCapability("通知投递记录"),
                IntegrationCapability("手动运行源", isWrite: true),
                IntegrationCapability("删除条目", isWrite: true)
            ],
            summary: "监控源看板、条目浏览、运行记录与手动运行",
            webOnlyNote: "新建/编辑源与抽取规则、探针与预览、通知目标配置和备份仍在网页版；配置了 SIWU_PASSWORD 时在接入设置里填写访问口令。"
        ),
        IntegrationDefinition(
            serviceID: "zhichang",
            priority: .p2,
            authKind: .bearerToken,
            credentialOptional: true,
            basePath: "/api",
            capabilities: [
                IntegrationCapability("今日概览与指标对比"),
                IntegrationCapability("指标基线对比"),
                IntegrationCapability("指标趋势（近 30 天）"),
                IntegrationCapability("睡眠记录"),
                IntegrationCapability("单晚睡眠分期与夜间生理指标"),
                IntegrationCapability("运动记录"),
                IntegrationCapability("运动心率曲线"),
                IntegrationCapability("心电记录"),
                IntegrationCapability("数据覆盖"),
                IntegrationCapability("数据来源与同步状态")
            ],
            summary: "今日健康概览、基线与趋势、睡眠分期、运动心率与心电记录",
            webOnlyNote: "目标与设置写入、心电波形与逐拍分析、原始样本与登录管理仍在网页版；访问令牌对应 ZHICHANG_TOKEN，未启用登录门禁时可留空。"
        )
    ]

    public static var integrated: [IntegrationDefinition] {
        all.filter { $0.priority != .web }
    }

    public static func definition(for serviceID: String) -> IntegrationDefinition? {
        all.first { $0.serviceID == serviceID }
    }

    public static var grouped: [(priority: IntegrationDefinition.Priority, definitions: [IntegrationDefinition])] {
        IntegrationDefinition.Priority.allCases.compactMap { priority in
            let definitions = all.filter { $0.priority == priority }
            return definitions.isEmpty ? nil : (priority, definitions)
        }
    }

    /// 覆盖完整性校验：每个服务恰好一条，且注册表里没有多余项。
    public static func validate() -> [String] {
        var issues: [String] = []
        let catalogIDs = Set(ServiceCatalog.all.map(\.id))
        let integrationIDs = all.map(\.serviceID)

        if Set(integrationIDs).count != integrationIDs.count {
            issues.append("接入注册表存在重复 serviceID")
        }
        if Set(integrationIDs) != catalogIDs {
            let missing = catalogIDs.subtracting(integrationIDs).sorted()
            let extra = Set(integrationIDs).subtracting(catalogIDs).sorted()
            if !missing.isEmpty { issues.append("缺少接入说明：\(missing.joined(separator: ", "))") }
            if !extra.isEmpty { issues.append("接入说明指向不存在的服务：\(extra.joined(separator: ", "))") }
        }
        for definition in all {
            if !definition.basePath.isEmpty,
               !definition.basePath.hasPrefix("/") || definition.basePath.hasSuffix("/") {
                issues.append("\(definition.serviceID)：basePath 必须形如 /api，不能以 / 结尾")
            }
            if definition.authKind == .none && !definition.credentialOptional && definition.priority != .web {
                // 无鉴权应用天然不需要凭据，credentialOptional 只是展示用。
            }
            if definition.priority == .web && !definition.capabilities.isEmpty {
                issues.append("\(definition.serviceID)：保留网页版的应用不应声明原生能力")
            }
            if definition.authKind == .login && definition.credentialOptional {
                issues.append("\(definition.serviceID)：账号密码登录不能是可选凭据")
            }
        }
        if !all.contains(where: { $0.priority == .p0 }) {
            issues.append("缺少 P0 应用")
        }
        return issues
    }
}
