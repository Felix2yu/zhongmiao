import XCTest
@testable import ZhongmiaoCore

final class ShareLinkNormalizerTests: XCTestCase {

    // MARK: - 抽取

    func testExtractsPlainVideoURL() {
        let urls = ShareLinkNormalizer.extract(
            from: "看看这个 https://www.bilibili.com/video/BV1GJ411x7h7 不错"
        )
        XCTAssertEqual(urls, ["https://www.bilibili.com/video/BV1GJ411x7h7"])
    }

    func testConcatenatedURLsWithoutNewlineAreSplit() {
        // iOS 快捷指令漏写换行时两条 URL 会粘成一条。负向前瞻就是为了这个。
        let text = "https://b23.tv/abc123https://b23.tv/def456"
        XCTAssertEqual(
            ShareLinkNormalizer.extract(from: text),
            ["https://b23.tv/abc123", "https://b23.tv/def456"]
        )
    }

    func testStripsTrailingCJKPunctuation() {
        let cases: [(String, String)] = [
            ("https://b23.tv/abc123。", "https://b23.tv/abc123"),
            ("https://b23.tv/abc123，", "https://b23.tv/abc123"),
            ("https://b23.tv/abc123；", "https://b23.tv/abc123"),
            ("https://b23.tv/abc123）", "https://b23.tv/abc123"),
            ("https://b23.tv/abc123】", "https://b23.tv/abc123"),
            ("https://b23.tv/abc123.", "https://b23.tv/abc123"),
            ("https://b23.tv/abc123;", "https://b23.tv/abc123"),
            ("https://b23.tv/abc123)", "https://b23.tv/abc123"),
            ("https://b23.tv/abc123]", "https://b23.tv/abc123"),
        ]
        for (input, expected) in cases {
            XCTAssertEqual(
                ShareLinkNormalizer.extract(from: input), [expected], "输入：\(input)"
            )
        }
    }

    func testExtractsTitleWrappedShareText() {
        // B 站 App 分享出来的典型文案：标题 + 链接 + 追加正文。
        let text = "【某UP的视频】https://b23.tv/abc123 复制打开"
        XCTAssertEqual(ShareLinkNormalizer.extract(from: text), ["https://b23.tv/abc123"])
    }

    func testRejectsNonHTTPURLs() {
        let text = ["ftp://example.com/a", "file:///etc/passwd", "mailto:a@b.com"]
            .joined(separator: " ")
        XCTAssertEqual(ShareLinkNormalizer.extract(from: text), [])
    }

    func testUppercaseSchemeIsAccepted() {
        XCTAssertEqual(
            ShareLinkNormalizer.extract(from: "HTTPS://B23.TV/abc123"),
            ["HTTPS://B23.TV/abc123"]
        )
    }

    func testNoURLsReturnsEmpty() {
        XCTAssertEqual(ShareLinkNormalizer.extract(from: "今天天气不错\n没有链接"), [])
        XCTAssertEqual(ShareLinkNormalizer.extract(from: ""), [])
    }

    // MARK: - 追踪参数黑名单

    func testStripsBilibiliTrackingParameters() {
        let url = "https://www.bilibili.com/video/BV1GJ411x7h7?spm_id_from=333.999&vd_source=abc"
        XCTAssertEqual(
            ShareLinkNormalizer.strippingTrackingParameters(url),
            "https://www.bilibili.com/video/BV1GJ411x7h7"
        )
    }

    func testKeepsFunctionalParameters() {
        // 多 P 的 p 与进度 t 是功能参数，必须保留。
        let url = "https://www.bilibili.com/video/BV1GJ411x7h7?p=2&t=60"
        XCTAssertEqual(ShareLinkNormalizer.strippingTrackingParameters(url), url)
    }

    func testStripsUtmAndShareFamilies() {
        let url = "https://example.com/v?utm_source=share&utm_medium=ios&share_source=copy_link&keep=1"
        XCTAssertEqual(
            ShareLinkNormalizer.strippingTrackingParameters(url),
            "https://example.com/v?keep=1"
        )
    }

    func testAllParamsStrippedLeavesNoQuestionMark() {
        let url = "https://example.com/v?utm_source=x"
        XCTAssertEqual(ShareLinkNormalizer.strippingTrackingParameters(url), "https://example.com/v")
    }

    func testURLWithoutQueryReturnsUnchanged() {
        let url = "https://b23.tv/abc123"
        XCTAssertEqual(ShareLinkNormalizer.strippingTrackingParameters(url), url)
    }

    func testNormalizeDedupesAfterStripping() {
        // 只差追踪参数的两条链接剥完是同一条，只能留下一份。
        let text = """
        https://www.bilibili.com/video/BV1GJ411x7h7?spm_id_from=333.1
        https://www.bilibili.com/video/BV1GJ411x7h7?spm_id_from=333.2
        """
        XCTAssertEqual(
            ShareLinkNormalizer.normalize(text),
            ["https://www.bilibili.com/video/BV1GJ411x7h7"]
        )
    }

    func testNormalizeFullShareText() {
        let text = "【标题】https://www.bilibili.com/video/BV1GJ411x7h7?spm_id_from=333.999&vd_source=abc 快来看"
        XCTAssertEqual(
            ShareLinkNormalizer.normalize(text),
            ["https://www.bilibili.com/video/BV1GJ411x7h7"]
        )
    }

    // MARK: - 短链识别

    func testShortLinkHosts() {
        XCTAssertTrue(ShareLinkNormalizer.isShortLink("https://b23.tv/abc"))
        XCTAssertTrue(ShareLinkNormalizer.isShortLink("https://xhslink.com/aBc"))
        XCTAssertTrue(ShareLinkNormalizer.isShortLink("https://t.co/xyz"))
        XCTAssertTrue(ShareLinkNormalizer.isShortLink("https://v.douyin.com/iRNBho6u/"))
        XCTAssertFalse(ShareLinkNormalizer.isShortLink("https://www.bilibili.com/video/BV1"))
        XCTAssertFalse(ShareLinkNormalizer.isShortLink("https://xiaohongshu.com/explore/a"))
        XCTAssertFalse(ShareLinkNormalizer.isShortLink("https://evil.com/b23.tv"))
    }

    func testExpandKeepsNonShortLinksUntouched() async {
        let url = "https://www.bilibili.com/video/BV1GJ411x7h7"
        let result = await ShareLinkNormalizer.expandShortLinks([url], timeout: 1)
        XCTAssertEqual(result, [url])
    }

    func testExpandEmptyList() async {
        let result = await ShareLinkNormalizer.expandShortLinks([], timeout: 1)
        XCTAssertEqual(result, [])
    }
}

final class LinksFileContentTests: XCTestCase {

    func testAppendsToEmptyContent() {
        XCTAssertEqual(
            LinksFileContent.appending(["https://a"], to: ""),
            "https://a\n"
        )
    }

    func testAppendsAfterExistingLines() {
        let existing = "https://old\nhttps://older\n"
        XCTAssertEqual(
            LinksFileContent.appending(["https://new"], to: existing),
            "https://old\nhttps://older\nhttps://new\n"
        )
    }

    func testSkipsExactDuplicates() {
        let existing = "https://a\nhttps://b\n"
        XCTAssertNil(LinksFileContent.appending(["https://a"], to: existing))
        XCTAssertEqual(
            LinksFileContent.appending(["https://b", "https://c"], to: existing),
            "https://a\nhttps://b\nhttps://c\n"
        )
    }

    func testFixesMissingTrailingNewline() {
        // 快捷指令实测漏写换行：不补的话新链接会和旧行粘成一条。
        let existing = "https://old"
        XCTAssertEqual(
            LinksFileContent.appending(["https://new"], to: existing),
            "https://old\nhttps://new\n"
        )
    }

    func testEmptyURLsAndBlankExisting() {
        XCTAssertNil(LinksFileContent.appending([], to: "https://a\n"))
        XCTAssertNil(LinksFileContent.appending(["   "], to: ""))
        XCTAssertEqual(LinksFileContent.appending(["https://a"], to: "\n\n"), "https://a\n")
    }
}
