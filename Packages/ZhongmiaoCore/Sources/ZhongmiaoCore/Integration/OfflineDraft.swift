import Foundation

/// 离线草稿的写入类型。每种类型对应一条固定的补发路径。
public enum OfflineDraftKind: String, Codable, Sendable, CaseIterable {
    case huozhiTransaction
    case diarumDiary
    case shenshiTask
    case shenshiTaskDone
    case shenshiHabitCheck
    case mujianRecordUpdate
    case qingyeCareLog
    case chaxinAddRepo
    case qbhiveAddTorrent
    case yuexiRecord
    case biliHistoryDelete
    case chuanyanMarkRead
    case chuanyanDelete
    case chuanyanPublish
    case qiansiReminderCreate
    case qiansiReminderDelete
    case qiansiReminderDone
    case qiansiEventCreate
    case qiansiEventUpdate
    case qiansiEventArchive
    case qiansiAnniversaryCreate
    case qiansiAnniversaryUpdate
    case qiansiAnniversaryArchive
    case qingyeTaskDone
    case qingyeTaskPostpone
    case shenshiTaskUpdate
    case shenshiTaskDelete
    case shenshiTaskBatch
    case biliHistoryRemark
    case qbhiveAction
    case qbhiveUploadLimit
    case qbhiveDeleteTorrent
    case qbhiveLimiter
    case chaxinSetMonitored
    case chaxinDeleteRepo
    case chaxinRetryNotification
    case yuexiRecordUpdate
    case yuexiRecordDelete
    case yuexiDailyLogSave
    case yuexiDailyLogDelete
    case feixiPause
    case feixiResume
    case siwuRunSource
    case siwuDeleteEntry

    public var title: String {
        switch self {
        case .huozhiTransaction: "记账"
        case .diarumDiary: "日记"
        case .shenshiTask: "任务"
        case .shenshiTaskDone: "完成任务"
        case .shenshiHabitCheck: "打卡"
        case .mujianRecordUpdate: "演出"
        case .qingyeCareLog: "养护"
        case .chaxinAddRepo: "仓库"
        case .qbhiveAddTorrent: "下载"
        case .yuexiRecord: "经期记录"
        case .biliHistoryDelete: "观看记录"
        case .chuanyanMarkRead: "标记已读"
        case .chuanyanDelete: "删除消息"
        case .chuanyanPublish: "发布消息"
        case .qiansiReminderCreate: "提醒"
        case .qiansiReminderDelete: "删除提醒"
        case .qiansiReminderDone: "完成提醒"
        case .qiansiEventCreate: "约会"
        case .qiansiEventUpdate: "修改约会"
        case .qiansiEventArchive: "归档约会"
        case .qiansiAnniversaryCreate: "纪念日"
        case .qiansiAnniversaryUpdate: "修改纪念日"
        case .qiansiAnniversaryArchive: "归档纪念日"
        case .qingyeTaskDone: "完成任务"
        case .qingyeTaskPostpone: "推迟任务"
        case .shenshiTaskUpdate: "编辑任务"
        case .shenshiTaskDelete: "删除任务"
        case .shenshiTaskBatch: "批量操作"
        case .biliHistoryRemark: "观看记录备注"
        case .qbhiveAction: "下载操作"
        case .qbhiveUploadLimit: "上传限速"
        case .qbhiveDeleteTorrent: "删除下载"
        case .qbhiveLimiter: "全局限速"
        case .chaxinSetMonitored: "仓库监控"
        case .chaxinDeleteRepo: "删除仓库"
        case .chaxinRetryNotification: "重发通知"
        case .yuexiRecordUpdate: "修改经期记录"
        case .yuexiRecordDelete: "删除经期记录"
        case .yuexiDailyLogSave: "每日记录"
        case .yuexiDailyLogDelete: "删除每日记录"
        case .feixiPause: "暂停监控"
        case .feixiResume: "恢复监控"
        case .siwuRunSource: "运行监控源"
        case .siwuDeleteEntry: "删除条目"
        }
    }
}

/// 网络不可用时先落到本地的写入草稿。
///
/// 只在**确认离线、尚未发出请求**时入队，因此不存在“服务端可能已写入”的歧义；
/// 联网后按创建顺序补发，成功即移除。
public struct OfflineDraft: Codable, Identifiable, Hashable, Sendable {

    public var id: UUID
    public var serviceID: String
    public var kind: OfflineDraftKind
    /// 列表里展示的一句话摘要。
    public var title: String
    public var createdAt: Date
    /// 扁平化的提交字段。金额等数值以字符串保存，补发时再解析。
    public var payload: [String: String]

    public init(
        id: UUID = UUID(),
        serviceID: String,
        kind: OfflineDraftKind,
        title: String,
        createdAt: Date = Date(),
        payload: [String: String]
    ) {
        self.id = id
        self.serviceID = serviceID
        self.kind = kind
        self.title = title
        self.createdAt = createdAt
        self.payload = payload
    }
}
