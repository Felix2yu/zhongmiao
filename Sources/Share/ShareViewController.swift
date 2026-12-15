import Social
import UIKit
import UniformTypeIdentifiers
import ZhongmiaoCore

/// 系统分享面板里的「众妙」入口：收链接 → 清洗 → 写进 iCloud → 交给留影轮询。
/// Principal class 由 Info.plist 按 `$(PRODUCT_MODULE_NAME).ShareViewController` 查找。
final class ShareViewController: SLComposeServiceViewController {

    /// 清洗后待写入的链接（剥完追踪参数；短链展开完成后会替换成规范地址）。
    private var preparedURLs: [String] = []
    private var expandTask: Task<[String], Never>?
    private var isCompleting = false

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "众妙"
        textView.isEditable = false
        textView.text = "正在读取分享内容…"
        loadSharedText { [weak self] text in
            Task { @MainActor in
                self?.prepare(from: text)
            }
        }
    }

    override func isContentValid() -> Bool {
        !preparedURLs.isEmpty
    }

    override func didSelectPost() {
        guard !isCompleting, !preparedURLs.isEmpty else { return }
        isCompleting = true
        Task { @MainActor in
            // 短链展开可能还在跑：等它（内置 5s/条死线），拿最终地址落盘。
            let urls = await expandTask?.value ?? preparedURLs
            do {
                try await LinksFileStore.append(urls)
                extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
            } catch {
                isCompleting = false
                presentError(error)
            }
        }
    }

    override func didSelectCancel() {
        expandTask?.cancel()
        extensionContext?.cancelRequest(
            withError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError, userInfo: nil)
        )
    }

    // MARK: - 清洗与预览

    private func prepare(from text: String?) {
        guard let text, !text.isEmpty else {
            textView.text = "没有识别到可分享的内容。"
            return
        }
        let normalized = ShareLinkNormalizer.normalize(text)
        guard !normalized.isEmpty else {
            textView.text = "没有识别到 http(s) 链接。"
            return
        }
        preparedURLs = normalized
        textView.text = "正在展开短链…\n\n" + normalized.joined(separator: "\n")
        validateContent()
        expandTask = Task { [weak self] in
            let expanded = await ShareLinkNormalizer.expandShortLinks(normalized, timeout: 5)
            await MainActor.run {
                guard let self, !self.isCompleting else { return }
                self.preparedURLs = expanded
                self.textView.text = expanded.joined(separator: "\n")
                self.validateContent()
            }
            return expanded
        }
    }

    // MARK: - 读取分享内容

    /// 同时收集 url 与 plain-text：分享源常常把干净链接放 url、把「标题 + 链接」放 text，
    /// 只取其一会丢内容。抽取去重在 `ShareLinkNormalizer` 里统一做。
    private func loadSharedText(completion: @escaping @Sendable (String?) -> Void) {
        guard let item = extensionContext?.inputItems.first as? NSExtensionItem,
              let attachments = item.attachments, !attachments.isEmpty
        else {
            completion(nil)
            return
        }

        let collector = TextCollector()
        let group = DispatchGroup()
        for provider in attachments {
            if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                group.enter()
                // iOS 27 起 `loadItem` 已废弃，统一走按类加载：值已桥接成 Swift 类型，
                // 不再需要 `as? URL` / `as? String` 这种运行时猜类型。
                _ = provider.loadObject(ofClass: URL.self) { value, _ in
                    if let url = value {
                        collector.append(url.absoluteString)
                    }
                    group.leave()
                }
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                group.enter()
                // 富文本来源（备忘录、邮件）只认 NSAttributedString，纯文本来源只认 String：
                // 先问能否按 String 加载，不行再退到富文本，两种都不丢。
                if provider.canLoadObject(ofClass: String.self) {
                    _ = provider.loadObject(ofClass: String.self) { value, _ in
                        if let text = value {
                            collector.append(text)
                        }
                        group.leave()
                    }
                } else {
                    // NSAttributedString 不是 `_ObjectiveCBridgeable`，只能走接受
                    // `any NSItemProviderReading.Type` 的那个重载。
                    _ = provider.loadObject(ofClass: Self.richTextClass) { value, _ in
                        if let text = value as? NSAttributedString {
                            collector.append(text.string)
                        }
                        group.leave()
                    }
                }
            }
        }
        group.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
            completion(collector.merged())
        }
    }

    /// 富文本的加载类。写成 `any NSItemProviderReading.Type` 是为了选中非泛型重载。
    private static let richTextClass: any NSItemProviderReading.Type = NSAttributedString.self

    private func presentError(_ error: Error) {
        let alert = UIAlertController(
            title: "无法发送到众妙",
            message: error.localizedDescription,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "好", style: .default))
        present(alert, animated: true)
    }
}

/// 多个 NSItemProvider 回调并发到达，结果用锁收拢。
private final class TextCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var parts: [String] = []

    func append(_ part: String) {
        let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        lock.lock()
        parts.append(trimmed)
        lock.unlock()
    }

    func merged() -> String? {
        lock.lock()
        defer { lock.unlock() }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }
}
