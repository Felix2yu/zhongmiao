import Foundation

/// 主 App 写给小组件的只读快照。
///
/// 小组件运行在独立进程、不能联网，也不能读主 App 的沙盒；
/// 因此由主 App 在刷新后把最需要的几项写进 App Group 容器，小组件只负责展示与深链。
public struct WidgetSnapshot: Codable, Hashable, Sendable {

    public struct TaskItem: Codable, Hashable, Sendable, Identifiable {
        public var id: String
        public var title: String
        public var dueLabel: String?
        public var isOverdue: Bool
        public var priority: Int

        public init(id: String, title: String, dueLabel: String?, isOverdue: Bool, priority: Int) {
            self.id = id
            self.title = title
            self.dueLabel = dueLabel
            self.isOverdue = isOverdue
            self.priority = priority
        }
    }

    public struct PlantItem: Codable, Hashable, Sendable, Identifiable {
        public var id: String
        public var plantName: String
        public var action: String
        public var dueLabel: String?
        public var isOverdue: Bool

        public init(id: String, plantName: String, action: String, dueLabel: String?, isOverdue: Bool) {
            self.id = id
            self.plantName = plantName
            self.action = action
            self.dueLabel = dueLabel
            self.isOverdue = isOverdue
        }
    }

    public struct DownloadInfo: Codable, Hashable, Sendable {
        public var activeCount: Int
        public var totalCount: Int
        public var downloadSpeed: Double
        public var uploadSpeed: Double

        public init(activeCount: Int, totalCount: Int, downloadSpeed: Double, uploadSpeed: Double) {
            self.activeCount = activeCount
            self.totalCount = totalCount
            self.downloadSpeed = downloadSpeed
            self.uploadSpeed = uploadSpeed
        }
    }

    /// 月汐：下一次经期的倒计时。
    public struct CycleItem: Codable, Hashable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var daysLeft: Int
        /// 预测的下次经期日期，解析失败时为空。
        public var nextDate: Date?

        public init(id: String, name: String, daysLeft: Int, nextDate: Date?) {
            self.id = id
            self.name = name
            self.daysLeft = daysLeft
            self.nextDate = nextDate
        }
    }

    public var generatedAt: Date
    public var tasks: [TaskItem]
    public var plants: [PlantItem]
    public var downloads: DownloadInfo?
    public var diaryStreak: Int
    public var diaryWrittenToday: Bool
    /// 月汐倒计时。旧快照文件里没有这个键，解码时按空处理。
    public var cycles: [CycleItem]

    public init(
        generatedAt: Date = Date(),
        tasks: [TaskItem] = [],
        plants: [PlantItem] = [],
        downloads: DownloadInfo? = nil,
        diaryStreak: Int = 0,
        diaryWrittenToday: Bool = false,
        cycles: [CycleItem] = []
    ) {
        self.generatedAt = generatedAt
        self.tasks = tasks
        self.plants = plants
        self.downloads = downloads
        self.diaryStreak = diaryStreak
        self.diaryWrittenToday = diaryWrittenToday
        self.cycles = cycles
    }

    private enum CodingKeys: String, CodingKey {
        case generatedAt, tasks, plants, downloads
        case diaryStreak = "diaryStreak"
        case diaryWrittenToday = "diaryWrittenToday"
        case cycles
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        generatedAt = try container.decodeIfPresent(Date.self, forKey: .generatedAt) ?? Date()
        tasks = try container.decodeIfPresent([TaskItem].self, forKey: .tasks) ?? []
        plants = try container.decodeIfPresent([PlantItem].self, forKey: .plants) ?? []
        downloads = try container.decodeIfPresent(DownloadInfo.self, forKey: .downloads)
        diaryStreak = try container.decodeIfPresent(Int.self, forKey: .diaryStreak) ?? 0
        diaryWrittenToday = try container.decodeIfPresent(Bool.self, forKey: .diaryWrittenToday) ?? false
        cycles = try container.decodeIfPresent([CycleItem].self, forKey: .cycles) ?? []
    }

    /// 无数据时的占位，供小组件预览与首次启动使用。
    public static let placeholder = WidgetSnapshot(
        tasks: [
            TaskItem(id: "1", title: "给阳台的琴叶榕浇水", dueLabel: "今天", isOverdue: false, priority: 1),
            TaskItem(id: "2", title: "整理本周观演记录", dueLabel: "逾期 1 天", isOverdue: true, priority: 2)
        ],
        plants: [
            PlantItem(id: "1", plantName: "琴叶榕", action: "浇水", dueLabel: "今天", isOverdue: false),
            PlantItem(id: "2", plantName: "龟背竹", action: "施肥", dueLabel: "明天", isOverdue: false)
        ],
        downloads: DownloadInfo(activeCount: 2, totalCount: 18, downloadSpeed: 3_400_000, uploadSpeed: 220_000),
        diaryStreak: 12,
        diaryWrittenToday: true
    )
}

/// 小组件快照在 App Group 容器里的读写。
///
/// 主 App 与小组件同属 `group.im.yufei.zhongmiao`；容器不可用时（例如 macOS 未配置
/// App Group）静默退化为不读不写，小组件显示占位，不影响主流程。
public enum WidgetSnapshotStore {

    public static let appGroupIdentifier = "group.im.yufei.zhongmiao"

    private static var fileURL: URL? {
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupIdentifier
        ) else { return nil }
        let directory = container.appendingPathComponent("Zhongmiao", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("widget-snapshot.json")
    }

    public static func load() -> WidgetSnapshot? {
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else { return nil }
        // save 侧用 iso8601 写日期，读取必须用同一策略，否则 generatedAt 解不开整份失败。
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(WidgetSnapshot.self, from: data)
    }

    public static func save(_ snapshot: WidgetSnapshot) {
        guard let fileURL else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    public static func clear() {
        guard let fileURL else { return }
        try? FileManager.default.removeItem(at: fileURL)
    }
}
