import Foundation

/// 分享扩展写入留影链接文件的通道：主 App 里用文件选择器授权一个位置
/// （iCloud Drive 文件夹或 links.txt），安全作用域书签存进 App Group，
/// 扩展凭书签读改写。
///
/// 为什么不走 iCloud 容器：个人免费签名档不支持 iCloud 能力（provisioning 直接拒绝）。
/// 用户经选择器授权的 iCloud Drive 文件不受此限——访问权来自用户的这次授权，
/// 不需要 App 声明 iCloud 能力；文件本身的同步仍由系统完成，留影照常轮询。
public enum LinksFileStore {

    public static let appGroupID = "group.im.yufei.zhongmiao"
    static let bookmarkKey = "liuying.linksBookmark"
    static let displayPathKey = "liuying.linksDisplayPath"

    public enum StoreError: LocalizedError {
        case notAuthorized
        case bookmarkUnresolvable
        case timeout
        case writeFailed(String)

        public var errorDescription: String? {
            switch self {
            case .notAuthorized:
                "尚未授权链接文件。请打开众妙 → 设置 → 留影分享，选择 iCloud Drive 里的文件夹（快捷指令 → Bili）。"
            case .bookmarkUnresolvable:
                "授权已失效（文件夹可能被移动或删除），请到 设置 → 留影分享 重新选择。"
            case .timeout:
                "写入超时，请稍后重试。"
            case .writeFailed(let message):
                "写入失败：\(message)"
            }
        }
    }

    public enum Authorization: Equatable {
        case none
        case granted(displayPath: String)
        case stale(displayPath: String)
    }

    /// - Parameter suiteName: 测试注入用；生产走 App Group。
    static func defaults(suiteName: String?) -> UserDefaults {
        if let suiteName, let suite = UserDefaults(suiteName: suiteName) { return suite }
        return UserDefaults(suiteName: appGroupID) ?? .standard
    }

    // MARK: - 授权（主 App）

    /// 保存文件选择器返回的 URL。目录与文件都接受：目录写其下 `links.txt`，文件直接追加。
    public static func saveAuthorization(picking url: URL, suiteName: String? = nil) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try url.bookmarkData(
            options: [],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        let defaults = defaults(suiteName: suiteName)
        defaults.set(data, forKey: bookmarkKey)
        defaults.set(url.path, forKey: displayPathKey)
    }

    public static func clearAuthorization(suiteName: String? = nil) {
        let defaults = defaults(suiteName: suiteName)
        defaults.removeObject(forKey: bookmarkKey)
        defaults.removeObject(forKey: displayPathKey)
    }

    public static func authorization(suiteName: String? = nil) -> Authorization {
        let defaults = defaults(suiteName: suiteName)
        guard let data = defaults.data(forKey: bookmarkKey) else { return .none }
        let display = defaults.string(forKey: displayPathKey) ?? ""
        var stale = false
        guard (try? URL(
            resolvingBookmarkData: data, options: [], relativeTo: nil,
            bookmarkDataIsStale: &stale
        )) != nil else {
            return .stale(displayPath: display)
        }
        return .granted(displayPath: display)
    }

    // MARK: - 写入（分享扩展）

    /// 追加链接。已存在的链接跳过；文件已包含全部链接时视为成功。
    public static func append(
        _ urls: [String],
        suiteName: String? = nil,
        timeout: TimeInterval = 15
    ) async throws {
        guard !urls.isEmpty else { return }
        let box = ResultBox()
        // 放到非结构化任务里：安全作用域与文件协调可能卡在 syscall 上不理会取消，
        // 结构化并发会等它到死，扩展就一起陪葬。超时只放弃等待，进程退出时自然清掉。
        Task.detached(priority: .userInitiated) {
            do {
                try performAppend(urls, suiteName: suiteName)
                box.finish(.success(()))
            } catch {
                box.finish(.failure(error))
            }
        }
        let deadline = Task {
            try? await Task.sleep(for: .seconds(timeout))
            box.finish(.failure(StoreError.timeout))
        }
        defer { deadline.cancel() }
        try await box.wait()
    }

    private static func performAppend(_ urls: [String], suiteName: String?) throws {
        let defaults = defaults(suiteName: suiteName)
        guard let data = defaults.data(forKey: bookmarkKey) else {
            throw StoreError.notAuthorized
        }
        var stale = false
        guard let resolved = try? URL(
            resolvingBookmarkData: data, options: [], relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) else {
            throw StoreError.bookmarkUnresolvable
        }
        if stale, let refreshed = try? resolved.bookmarkData(
            options: [], includingResourceValuesForKeys: nil, relativeTo: nil
        ) {
            defaults.set(refreshed, forKey: bookmarkKey)
            defaults.set(resolved.path, forKey: displayPathKey)
        }

        let scoped = resolved.startAccessingSecurityScopedResource()
        defer { if scoped { resolved.stopAccessingSecurityScopedResource() } }

        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: resolved.path, isDirectory: &isDirectory) else {
            throw StoreError.bookmarkUnresolvable
        }
        let target: URL
        if isDirectory.boolValue {
            target = resolved.appendingPathComponent("links.txt")
        } else {
            target = resolved
        }

        let existing = (try? String(contentsOf: target, encoding: .utf8)) ?? ""
        guard let merged = LinksFileContent.appending(urls, to: existing) else { return }
        guard let payload = merged.data(using: .utf8) else { return }
        try coordinatedWrite(payload, to: target)
    }

    /// 文件协调写：留影在 Mac 上也在改这个文件，裸 write 可能互相覆盖。
    private static func coordinatedWrite(_ data: Data, to url: URL) throws {
        var coordinationError: NSError?
        var innerError: (any Error)?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(writingItemAt: url, options: .forMerging, error: &coordinationError) { actual in
            do {
                try data.write(to: actual, options: .atomic)
            } catch {
                innerError = error
            }
        }
        if let coordinationError {
            throw StoreError.writeFailed(coordinationError.localizedDescription)
        }
        if let innerError {
            throw StoreError.writeFailed(innerError.localizedDescription)
        }
    }

    /// 一次性的结果箱：先到的完成者胜出，超时与真实结果互斥。
    private final class ResultBox: @unchecked Sendable {
        private let lock = NSLock()
        private var result: Result<Void, any Error>?
        private var waiters: [CheckedContinuation<Void, any Error>] = []

        func finish(_ outcome: Result<Void, any Error>) {
            lock.lock()
            guard result == nil else {
                lock.unlock()
                return
            }
            result = outcome
            let pending = waiters
            waiters.removeAll()
            lock.unlock()
            for waiter in pending {
                waiter.resume(with: outcome)
            }
        }

        func wait() async throws {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                lock.lock()
                if let result {
                    lock.unlock()
                    continuation.resume(with: result)
                } else {
                    waiters.append(continuation)
                    lock.unlock()
                }
            }
        }
    }
}
