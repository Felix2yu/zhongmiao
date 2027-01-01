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
