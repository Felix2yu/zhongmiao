import Foundation

/// 幕间「全部记录」的离线镜像。
///
/// 与 `IntegrationCache` 的快照分开存：快照只保看板与未来演出（精简的 `Show`），
/// 这里是全量 `MujianRecord`——列表、搜索与详情都读它，离线时不需要任何网络。
/// 记录可能很多，单独一份文件也便于整份替换，不会牵动快照结构。
actor MujianRecordCache {

    struct Snapshot: Codable, Sendable {
        var records: [MujianRecord]
        var fetchedAt: Date
    }

    static let shared = MujianRecordCache()

    private let fileURL: URL
    private var cached: Snapshot?
    private var didLoad = false

    init(directory: URL? = nil) {
        let base = directory ?? Self.standardDirectory()
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        fileURL = base.appendingPathComponent("mujian-records.json")
    }

    /// 读取缓存。文件损坏时留档，下一次全量刷新会重建。
    func load() -> Snapshot? {
        if didLoad { return cached }
        didLoad = true
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        do {
            cached = try Self.decoder.decode(Snapshot.self, from: data)
            return cached
        } catch {
            quarantine()
            return nil
        }
    }

    func records() -> [MujianRecord] {
        load()?.records ?? []
    }

    func record(id: String) -> MujianRecord? {
        records().first { $0.id == id }
    }

    /// 整份替换（`/records/all` 全量刷新）。
    func save(_ records: [MujianRecord]) {
        let snapshot = Snapshot(records: records, fetchedAt: .now)
        cached = snapshot
        didLoad = true
        persist(snapshot)
    }

    /// 把分页拿到的记录并进镜像。不推进 `fetchedAt`：全量刷新仍按自己的节奏做。
    func upsert(_ incoming: [MujianRecord]) {
        let current = load()?.records ?? []
        var merged = current
        var indexByID: [String: Int] = [:]
        for (offset, record) in current.enumerated() {
            indexByID[record.id] = offset
        }
        for record in incoming {
            if let index = indexByID[record.id] {
                merged[index] = record
            } else {
                indexByID[record.id] = merged.count
                merged.append(record)
            }
        }
        let fetchedAt = cached?.fetchedAt ?? .now
        let snapshot = Snapshot(records: merged, fetchedAt: fetchedAt)
        cached = snapshot
        didLoad = true
        persist(snapshot)
    }

    func upsert(_ record: MujianRecord) {
        upsert([record])
    }

    func remove(ids: Set<String>) {
        guard !ids.isEmpty else { return }
        let current = load()?.records ?? []
        let kept = current.filter { !ids.contains($0.id) }
        guard kept.count != current.count else { return }
        let fetchedAt = cached?.fetchedAt ?? .now
        let snapshot = Snapshot(records: kept, fetchedAt: fetchedAt)
        cached = snapshot
        didLoad = true
        persist(snapshot)
    }

    // MARK: - 落盘

    private func persist(_ snapshot: Snapshot) {
        guard let data = try? Self.encoder.encode(snapshot) else { return }
        try? data.write(to: fileURL, options: .atomic)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutable = fileURL
        try? mutable.setResourceValues(values)
    }

    private func quarantine() {
        let stamp = Int(Date().timeIntervalSince1970)
        let backup = fileURL.deletingPathExtension()
            .appendingPathExtension("corrupt-\(stamp).json")
        try? FileManager.default.moveItem(at: fileURL, to: backup)
    }

    private static func standardDirectory() -> URL {
        let manager = FileManager.default
        let base = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? manager.temporaryDirectory
        return base
            .appendingPathComponent("Zhongmiao", isDirectory: true)
            .appendingPathComponent("integrations", isDirectory: true)
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
