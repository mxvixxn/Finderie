import ImageIO
import XCTest
@testable import FinderieUI
@testable import ShrinkCore
@testable import ZipCore

/// 작업이 도중에 멈추거나 실패한 뒤, 그리고 작업 중에 앱을 끌 때
@MainActor
final class InterruptedWorkTests: XCTestCase {
    private var dir: URL!
    private var defaultsName: String!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("InterruptedWorkTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defaultsName = "InterruptedWorkTests-\(UUID().uuidString)"
    }

    override func tearDown() async throws {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] { chflags(dir.path + "/" + name, 0) }
        try? FileManager.default.removeItem(at: dir)
        UserDefaults().removePersistentDomain(forName: defaultsName)
    }

    private func put(_ name: String, _ text: String = "x") -> URL {
        FileManager.default.createFile(atPath: dir.path + "/" + name, contents: Data(text.utf8))
        return dir.appendingPathComponent(name)
    }

    private func wait(_ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<500 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(done(), what)
    }

    private func names() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: dir.path).map(\.precomposedStringWithCanonicalMapping).filter { !$0.hasPrefix(".") }.sorted()
    }

    // MARK: 원본 고치기

    /// 첫 파일의 이름을 바꾼 뒤 잠긴 파일에서 실패한다. 다시 하면 바뀐 이름으로 이어서 할 수 있어야 한다.
    func testFixingOriginalsCanBeRetriedAfterAFailure() async throws {
        let urls = [put("가?.txt"), put("나?.txt")]
        chflags(urls[1].path, UInt32(UF_IMMUTABLE))
        let settings = AppSettings()
        settings.prepMakeZip = false
        let prep = PrepModel(urls: urls, settings: settings)
        prep.scan()
        try await wait("검사") { if case .ready = prep.phase { return true }; return false }
        guard case .ready(let report) = prep.phase else { return }
        prep.start(report, mode: .inPlace)
        try await wait("실패") { if case .failed = prep.phase { return true }; return false }
        XCTAssertEqual(try names(), ["가.txt", "나?.txt"])
        guard case .failed(_, let retry) = prep.phase else { return }
        XCTAssertNil(retry, "옛 경로가 든 보고서로 돌아가지 않는다")

        chflags(urls[1].path, 0)
        prep.scan()
        try await wait("다시 검사") { !prep.isBusy }
        guard case .ready(let again) = prep.phase else { return XCTFail("\(prep.phase)") }
        XCTAssertEqual(again.fileCount, 2)
        prep.start(again, mode: .inPlace)
        try await wait("끝") { !prep.isBusy }
        guard case .done = prep.phase else { return XCTFail("\(prep.phase)") }
        XCTAssertEqual(try names(), ["가.txt", "나.txt"])
    }

    /// 멈추면 고르는 단계로 돌아가되, 이미 바뀐 것을 반영한 새 보고서여야 한다
    func testStoppingWhileFixingOriginalsScansAgain() async throws {
        for i in 0..<1500 { _ = put(String(format: "%04d?.txt", i)) }
        let settings = AppSettings()
        settings.prepMakeZip = false
        let prep = PrepModel(urls: [dir], settings: settings)
        prep.scan()
        try await wait("검사") { if case .ready = prep.phase { return true }; return false }
        guard case .ready(let report) = prep.phase else { return }
        let first = report.issues.count
        prep.start(report, mode: .inPlace)
        try await wait("진행") { prep.fraction > 0 || !prep.isBusy }
        prep.stop()
        try await wait("멈춤") { !prep.isBusy }
        guard case .ready(let again) = prep.phase else { throw XCTSkip("멈추기 전에 끝났다") }
        XCTAssertLessThan(again.issues.count, first)
        prep.start(again, mode: .inPlace)
        try await wait("끝") { !prep.isBusy }
        guard case .done = prep.phase else { return XCTFail("\(prep.phase)") }
        XCTAssertFalse(try names().contains { $0.contains("?") })
    }

    /// 용량 줄이기의 "원본 바꾸기"도 같다
    func testShrinkingOriginalsFollowsRenamedFiles() throws {
        let bmp = dir.appendingPathComponent("사진.bmp")
        let ctx = CGContext(data: nil, width: 400, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let dest = CGImageDestinationCreateWithURL(bmp as CFURL, "com.microsoft.bmp" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        CGImageDestinationFinalize(dest)
        var moved: [Int: URL?] = [:]
        let o = try Shrink.apply(try Shrink.scan([bmp, put("메모.txt")]), kinds: [.photo], level: .medium, mode: .inPlace,
                                 rootDone: { moved[$0] = $1 })
        defer { for url in o.trashed { try? FileManager.default.removeItem(at: url) } }
        XCTAssertEqual(try names(), ["메모.txt", "사진.jpg"])
        XCTAssertEqual(moved[0]??.lastPathComponent.precomposedStringWithCanonicalMapping, "사진.jpg")
        XCTAssertEqual(moved[1]??.lastPathComponent.precomposedStringWithCanonicalMapping, "메모.txt")
        XCTAssertEqual(o.items.map { $0.lastPathComponent.precomposedStringWithCanonicalMapping }, ["사진.jpg", "메모.txt"])
    }

    // MARK: 앱 끄기

    func testQuittingStopsWorkAndCleansUp() async throws {
        let m = AppModel(loadsHistory: false, historyDefaults: UserDefaults(suiteName: defaultsName)!)
        XCTAssertFalse(m.isWorking)
        let big = dir.appendingPathComponent("큰 파일.bin")
        FileManager.default.createFile(atPath: big.path, contents: nil)
        truncate(big.path, 3 << 30)
        m.compressNow([big])
        m.compressNow([put("작은 것.txt")])
        XCTAssertTrue(m.isWorking)
        m.stopAll()
        await m.waitUntilIdle(timeout: .seconds(20))
        XCTAssertFalse(m.isWorking)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).map(\.precomposedStringWithCanonicalMapping).sorted(),
                       ["작은 것.txt", "큰 파일.bin"], "만들다 만 ZIP이 남지 않는다")
    }

    func testToolsCountAsWork() async throws {
        let m = AppModel(loadsHistory: false, historyDefaults: UserDefaults(suiteName: defaultsName)!)
        for i in 0..<1500 { _ = put(String(format: "%04d?.txt", i)) }
        m.startPrep([dir])
        XCTAssertFalse(m.isWorking, "검사만 하는 동안은 꺼도 잃을 것이 없다")
        let prep = try XCTUnwrap(m.prep)
        try await wait("검사") { !prep.isBusy }
        guard case .ready(let report) = prep.phase else { return XCTFail("\(prep.phase)") }
        prep.start(report, mode: .copy)
        XCTAssertTrue(m.isWorking)
        m.stopAll()
        await m.waitUntilIdle(timeout: .seconds(20))
        XCTAssertFalse(m.isWorking)
    }
}
