import Foundation
import Observation
import ZhongmiaoCore

@MainActor
@Observable
final class QbhiveModel {

    enum Filter: String, CaseIterable, Identifiable {
        case all
        case downloading
        case seeding
        case stopped
        case errored

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: "全部"
            case .downloading: "下载中"
            case .seeding: "做种"
            case .stopped: "已停止"
            case .errored: "错误"
            }
        }
    }

    enum Sort: String, CaseIterable, Identifiable {
        case addedOn = "added_on"
        case name
        case size
        case progress
        case dlspeed
        case upspeed

        var id: String { rawValue }

        var title: String {
            switch self {
            case .addedOn: "添加时间"
            case .name: "名称"
            case .size: "大小"
            case .progress: "进度"
            case .dlspeed: "下载速度"
            case .upspeed: "上传速度"
            }
        }
    }

    let service: ServiceDefinition
    let baseURL: URL
    let center: IntegrationCenter

    private(set) var snapshot: QbhiveSnapshot?
    private(set) var lastUpdated: Date?
    private(set) var isLoading = false
    private(set) var error: String?
    private(set) var busyHashes: Set<String> = []
    var filter: Filter = .all
    var sort: Sort = .addedOn
    var sortAscending = false
    var expandedHash: String?

    // 全局限速。
    private(set) var limiter: QbhiveLimiterConfig?
    private(set) var isLoadingLimiter = false
    private(set) var limiterError: String?

    init(service: ServiceDefinition, baseURL: URL, center: IntegrationCenter) {
        self.service = service
        self.baseURL = baseURL
        self.center = center
    }

    private var client: QbhiveClient {
        QbhiveClient(baseURL: baseURL, token: center.credential(for: "qbhive")?.bearer ?? "")
    }

    func loadCache() async {
        guard snapshot == nil else { return }
        if let cached = await center.cache.load(QbhiveSnapshot.self, serviceID: "qbhive") {
            snapshot = cached.payload
            lastUpdated = cached.fetchedAt
        }
    }

    func refreshIfNeeded() async {
        if let lastUpdated, Date().timeIntervalSince(lastUpdated) < 120 { return }
        await refresh()
    }

    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        do {
            async let stats = client.stats()
            async let torrents = client.torrents(
                sort: sort.rawValue,
                reverse: !sortAscending
            )
            let feeds = (try? await client.feeds()) ?? []
            let value = QbhiveSnapshot(
                stats: try? await stats,
                torrents: try await torrents,
                feeds: feeds
            )
            snapshot = value
            lastUpdated = .now
            center.markValid(serviceID: "qbhive")
            await center.cache.save(value, serviceID: "qbhive")
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "qbhive")
        }
        isLoading = false
    }

    func perform(_ action: String, on torrent: QbhiveTorrent, isOffline: Bool = false) async {
        guard !busyHashes.contains(torrent.hash) else { return }
        if isOffline {
            let actionTitle: String
            switch action {
            case "pause": actionTitle = "暂停"
            case "resume": actionTitle = "继续"
            case "recheck": actionTitle = "校验"
            default: actionTitle = action
            }
            center.enqueueDraft(OfflineDraft(
                serviceID: "qbhive",
                kind: .qbhiveAction,
                title: "\(actionTitle)下载：\(torrent.name)",
                payload: ["hash": torrent.hash, "action": action]
            ))
            return
        }
        busyHashes.insert(torrent.hash)
        do {
            try await client.perform(action, hash: torrent.hash)
            await refresh()
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "qbhive")
        }
        busyHashes.remove(torrent.hash)
    }

    /// 单任务上传限速，`kb` 为 0 表示不限速。
    func setUploadLimit(_ kb: Int, on torrent: QbhiveTorrent, isOffline: Bool = false) async {
        guard !busyHashes.contains(torrent.hash) else { return }
        if isOffline {
            center.enqueueDraft(OfflineDraft(
                serviceID: "qbhive",
                kind: .qbhiveUploadLimit,
                title: "上传限速 \(kb == 0 ? "不限" : "\(kb) KB/s")：\(torrent.name)",
                payload: ["hash": torrent.hash, "kb": String(kb)]
            ))
            return
        }
        busyHashes.insert(torrent.hash)
        do {
            try await client.setUploadLimit(hash: torrent.hash, kb: kb)
        } catch {
            self.error = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "qbhive")
        }
        busyHashes.remove(torrent.hash)
    }

    /// 添加下载。返回错误文案；nil 表示已提交并刷新。
    func addTorrent(
        urls: String,
        savePath: String,
        category: String,
        tags: String,
        stopped: Bool,
        isOffline: Bool = false
    ) async -> String? {
        if isOffline {
            center.enqueueDraft(OfflineDraft(
                serviceID: "qbhive",
                kind: .qbhiveAddTorrent,
                title: "添加下载：\(urls.prefix(40))",
                payload: [
                    "urls": urls,
                    "save_path": savePath,
                    "category": category,
                    "tags": tags,
                    "stopped": stopped ? "1" : "0"
                ]
            ))
            return nil
        }
        do {
            try await client.addTorrent(
                urls: urls,
                savePath: savePath,
                category: category,
                tags: tags,
                stopped: stopped
            )
            await refresh()
            return nil
        } catch {
            let message = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            self.error = message
            center.reportError(error, for: "qbhive")
            return message
        }
    }

    /// 删除任务。返回错误文案；nil 表示已提交并刷新。
    func deleteTorrent(_ torrent: QbhiveTorrent, deleteFiles: Bool, isOffline: Bool = false) async -> String? {
        guard !busyHashes.contains(torrent.hash) else { return nil }
        if isOffline {
            center.enqueueDraft(OfflineDraft(
                serviceID: "qbhive",
                kind: .qbhiveDeleteTorrent,
                title: "删除下载：\(torrent.name)",
                payload: ["hash": torrent.hash, "delete_files": deleteFiles ? "1" : "0"]
            ))
            return nil
        }
        busyHashes.insert(torrent.hash)
        defer { busyHashes.remove(torrent.hash) }
        do {
            try await client.deleteTorrent(hash: torrent.hash, deleteFiles: deleteFiles)
            await refresh()
            return nil
        } catch {
            let message = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            self.error = message
            center.reportError(error, for: "qbhive")
            return message
        }
    }

    // MARK: - 全局限速

    func loadLimiter() async {
        guard !isLoadingLimiter else { return }
        isLoadingLimiter = true
        limiterError = nil
        defer { isLoadingLimiter = false }
        do {
            limiter = try await client.limiterConfig()
        } catch {
            limiterError = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            center.reportError(error, for: "qbhive")
        }
    }

    func saveLimiter(_ config: QbhiveLimiterConfig, isOffline: Bool = false) async -> String? {
        if isOffline {
            guard let data = try? JSONEncoder().encode(config),
                  let text = String(data: data, encoding: .utf8) else {
                return "无法保存全局限速配置"
            }
            center.enqueueDraft(OfflineDraft(
                serviceID: "qbhive",
                kind: .qbhiveLimiter,
                title: "全局限速",
                payload: ["config": text]
            ))
            limiter = config
            return nil
        }
        do {
            try await client.saveLimiterConfig(config)
            limiter = config
            return nil
        } catch {
            let message = (error as? IntegrationAPIError)?.userMessage ?? error.localizedDescription
            limiterError = message
            center.reportError(error, for: "qbhive")
            return message
        }
    }

    var torrents: [QbhiveTorrent] {
        let all = snapshot?.torrents ?? []
        switch filter {
        case .all: return all
        case .downloading: return all.filter(\.isDownloading)
        case .seeding: return all.filter(\.isSeeding)
        case .stopped: return all.filter(\.isStopped)
        case .errored: return all.filter(\.isErrored)
        }
    }
}
