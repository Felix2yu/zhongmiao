import XCTest
@testable import ZhongmiaoCore

final class LinksFileStoreTests: XCTestCase {

    private var suite: String!
    private var directory: String!

    override func setUpWithError() throws {
        suite = "zhongmiao.tests.links.\(UUID().uuidString)"
        directory = NSTemporaryDirectory() + "zm-links-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        LinksFileStore.clearAuthorization(suiteName: suite)
        if let directory {
            try? FileManager.default.removeItem(atPath: directory)
        }
    }

    func testAppendThroughFolderBookmark() async throws {
        let folder = URL(fileURLWithPath: directory)
        try LinksFileStore.saveAuthorization(picking: folder, suiteName: suite)
        XCTAssertEqual(
            LinksFileStore.authorization(suiteName: suite),
            .granted(displayPath: folder.path)
        )

        let urlA = "https://www.bilibili.com/video/BV1GJ411x7h7"
        try await LinksFileStore.append([urlA], suiteName: suite)
        let file = (directory as NSString).appendingPathComponent("links.txt")
        XCTAssertEqual(try String(contentsOfFile: file, encoding: .utf8), urlA + "\n")

        // 重复追加不产生第二行；文件已含全部链接时视为成功。
        try await LinksFileStore.append([urlA], suiteName: suite)
        XCTAssertEqual(try String(contentsOfFile: file, encoding: .utf8), urlA + "\n")
    }

    func testAppendThroughFileBookmark() async throws {
        let file = (directory as NSString).appendingPathComponent("links.txt")
        try Data("https://old.example/a\n".utf8).write(to: URL(fileURLWithPath: file))
        try LinksFileStore.saveAuthorization(
            picking: URL(fileURLWithPath: file), suiteName: suite
        )

        let urlB = "https://www.bilibili.com/video/BV1p8nh61Efm"
        try await LinksFileStore.append([urlB], suiteName: suite)
        XCTAssertEqual(
            try String(contentsOfFile: file, encoding: .utf8),
            "https://old.example/a\n\(urlB)\n"
        )
    }

    func testAppendWithoutAuthorizationThrows() async {
        do {
            try await LinksFileStore.append(["https://a"], suiteName: suite)
            XCTFail("未授权必须报错")
        } catch let error as LinksFileStore.StoreError {
            guard case .notAuthorized = error else {
                return XCTFail("期望 notAuthorized，得到 \(error)")
            }
        } catch {
            XCTFail("期望 StoreError，得到 \(error)")
        }
    }

    func testClearAuthorization() throws {
        try LinksFileStore.saveAuthorization(
            picking: URL(fileURLWithPath: directory), suiteName: suite
        )
        LinksFileStore.clearAuthorization(suiteName: suite)
        XCTAssertEqual(LinksFileStore.authorization(suiteName: suite), .none)
    }
}
