import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 通知缩略图的下载、转码与缓存。演出封面与通用通知图标共用同一条管线。
///
/// 为什么不能把远程 URL 直接交给 `UNNotificationAttachment`：系统只收本地文件 URL。
/// 为什么不保留原始 WebP / AVIF：通知附件对编码格式的支持随系统版本波动，
/// 统一转成 JPEG 最稳，也顺手把大图缩到通知需要的尺寸（避免几 MB 的附件）。
///
/// 失败一律静默返回 nil——缩略图只是锦上添花，不能拖累通知本身。
actor ThumbnailStore {

    /// 缓存分区。分开存放便于按用途清理，也避免两边的 URL 哈希意外撞车。
    enum Namespace: String, Sendable {
        /// 演出封面。
        case shows = "show-covers"
        /// 通用通知（feed / ntfy / 中继）的图标。
        case notifications = "notification-icons"
    }

    static let shared = ThumbnailStore()

    /// 单张图片的下载上限。正常缩略图几十 KB，8MB 已经足够宽容。
    private static let maxDownloadBytes = 8 << 20
    /// 通知缩略图的最大边长（像素）。横幅里只占一小块，480 足够清晰。
    private static let maxPixelSize = 480
    /// 缓存保留期。通知最多排 14 天，留一倍余量再清理。
    private static let retention: TimeInterval = 30 * 24 * 3600
    /// 没有走通知投递的临时副本，一天后回收。
    private static let temporaryRetention: TimeInterval = 24 * 3600

    /// 根目录是 `Application Support/Zhongmiao`，两个分区各占一个子目录。
    private let root: URL
    private let session: URLSession
    private let fileManager = FileManager.default
    private var lastPrunedAt: Date?

    init(directory: URL? = nil, session: URLSession? = nil) {
        self.root = directory ?? Self.standardDirectory()
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.default
            configuration.waitsForConnectivity = false
            configuration.timeoutIntervalForRequest = 10
            configuration.timeoutIntervalForResource = 15
            configuration.httpAdditionalHeaders = ["User-Agent": "Zhongmiao/0.1"]
            self.session = URLSession(configuration: configuration)
        }
        for namespace in [Namespace.shows, .notifications] {
            try? FileManager.default.createDirectory(
                at: self.directory(for: namespace),
                withIntermediateDirectories: true
            )
        }
    }

    static func standardDirectory() -> URL {
        let manager = FileManager.default
        let base = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? manager.temporaryDirectory
        return base.appendingPathComponent("Zhongmiao", isDirectory: true)
    }

    /// 取本地缩略图。命中缓存直接返回，否则下载并转码。
    func thumbnail(for remote: URL, namespace: Namespace) async -> URL? {
        let fileURL = directory(for: namespace)
            .appendingPathComponent(Self.fileName(for: remote))
        if fileManager.fileExists(atPath: fileURL.path) {
            return fileURL
        }
        do {
            let data = try await download(remote)
            try writeThumbnail(data, to: fileURL)
            return fileURL
        } catch {
            NSLog(
                "[ZMThumbnail] 下载或转码失败 %@：%@",
                Self.logURL(remote),
                error.localizedDescription
            )
            return nil
        }
    }

    /// 为 `UNNotificationAttachment` 准备一份独立副本。
    ///
    /// 系统投递通知时会把附件文件移出原位置。若直接把缓存文件交给它，
    /// 下一次需要同一张图时缓存就已经被搬空了，只能重新下载。
    func attachmentCopy(for remote: URL, namespace: Namespace) async -> URL? {
        guard let cached = await thumbnail(for: remote, namespace: namespace) else {
            return nil
        }
        do {
            return try copyForAttachment(cached)
        } catch {
            NSLog(
                "[ZMThumbnail] 创建附件副本失败 %@：%@",
                Self.logURL(remote),
                error.localizedDescription
            )
            return nil
        }
    }

    /// 清理长期没用到的缓存文件。每天最多扫一次，避免每次同步都遍历目录。
    func pruneIfNeeded(now: Date = .now) {
        if let lastPrunedAt, now.timeIntervalSince(lastPrunedAt) < 86_400 {
            return
        }
        lastPrunedAt = now
        for namespace in [Namespace.shows, .notifications] {
            prune(directory: directory(for: namespace), olderThan: Self.retention, now: now)
        }
        prune(
            directory: Self.temporaryDirectory(),
            olderThan: Self.temporaryRetention,
            now: now
        )
    }

    // MARK: - 路径

    private nonisolated func directory(for namespace: Namespace) -> URL {
        root.appendingPathComponent(namespace.rawValue, isDirectory: true)
    }

    private static func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("Zhongmiao", isDirectory: true)
            .appendingPathComponent("notification-attachments", isDirectory: true)
    }

    // MARK: - 清理

    private func prune(directory: URL, olderThan retention: TimeInterval, now: Date) {
        guard let files = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey]
        ) else {
            return
        }
        for file in files {
            let modified = (try? file.resourceValues(
                forKeys: [.contentModificationDateKey]
            ).contentModificationDate) ?? .distantPast
            guard now.timeIntervalSince(modified) > retention else { continue }
            try? fileManager.removeItem(at: file)
        }
    }

    // MARK: - 下载与转码

    private func download(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)

        if let http = response as? HTTPURLResponse,
           !(200..<300).contains(http.statusCode) {
            NSLog("[ZMThumbnail] HTTP %d %@", http.statusCode, Self.logURL(url))
            throw URLError(.badServerResponse)
        }
        guard !data.isEmpty, data.count <= Self.maxDownloadBytes else {
            throw URLError(.cannotDecodeContentData)
        }
        return data
    }

    /// 用 ImageIO 解码并重编码。ImageIO 能吃系统支持的位图格式（含 WebP / AVIF），
    /// 输出统一 JPEG，通知附件不会再遇到格式兼容问题。
    private func writeThumbnail(_ data: Data, to fileURL: URL) throws {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            throw URLError(.cannotDecodeContentData)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Self.maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(
            source,
            0,
            options as CFDictionary
        ) else {
            throw URLError(.cannotDecodeContentData)
        }

        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            throw URLError(.cannotDecodeContentData)
        }
        let properties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.8
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw URLError(.cannotDecodeContentData)
        }
        try (output as Data).write(to: fileURL, options: .atomic)
    }

    private func copyForAttachment(_ source: URL) throws -> URL {
        let directory = Self.temporaryDirectory()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent("\(UUID().uuidString).jpg")
        try fileManager.copyItem(at: source, to: destination)
        return destination
    }

    /// 文件名由 URL 的稳定哈希决定：换图自然换文件，不必做失效判断；
    /// 也避免把 URL 里的路径字符带进本地文件系统。
    private static func fileName(for url: URL) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in url.absoluteString.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return "image-\(String(hash, radix: 16)).jpg"
    }

    /// 日志里去掉 query / fragment：封面地址可能带签名参数，不该落进用户可见日志。
    private static func logURL(_ url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url.absoluteString
        }
        components.query = nil
        components.fragment = nil
        return components.string ?? url.absoluteString
    }
}
