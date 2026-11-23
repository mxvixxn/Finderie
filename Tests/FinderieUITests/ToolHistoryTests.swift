import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import FinderieUI

@MainActor
final class ToolHistoryTests: XCTestCase {
    private var model: AppModel!
    private var dir: URL!
    private var png: URL!

    override func setUp() async throws {
        let suite = "FinderieUITests"
        UserDefaults().removePersistentDomain(forName: suite)
        model = AppModel(loadsHistory: false, historyDefaults: UserDefaults(suiteName: suite)!)
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("FinderieUITests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        png = dir.appendingPathComponent("a.png")
        try Self.writePNG(to: png)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func testConvertResultIsRecorded() async throws {
        model.settings.convertFormat = .jpg
        model.convertNow([png])
        await waitUntil { if case .ready = self.model.convert?.phase { return true }; return false }
        guard case .ready(let items) = model.convert!.phase else { return XCTFail("not ready: \(model.convert!.phase)") }
        model.convert!.run(items)
        await waitUntil { !self.model.history.isEmpty }
        let item = try XCTUnwrap(model.history.first)
        XCTAssertEqual(item.kind, .convert)
        XCTAssertEqual(item.detail, "사진 포맷 변경 · JPG 1장")
        guard case .done(let outcome) = model.convert!.phase else { return XCTFail("not done: \(model.convert!.phase)") }
        XCTAssertEqual(item.path, outcome.folder?.path)
    }

    /// 사진이 모두 실패한 변환은 '끝남'이어도 최근 작업에 남기지 않는다
    func testAllFailedConvertLeavesNoHistory() async throws {
        let bad = dir.appendingPathComponent("bad.png")
        try Data("not a png".utf8).write(to: bad)
        model.settings.convertFormat = .jpg
        model.convertNow([bad])
        await waitUntil { if case .ready = self.model.convert?.phase { return true }; return false }
        guard case .ready(let items) = model.convert!.phase else { return XCTFail("not ready: \(model.convert!.phase)") }
        XCTAssertEqual(items.count, 1)
        model.convert!.run(items)
        await waitUntil { if case .done = self.model.convert?.phase { return true }; return false }
        guard case .done(let outcome) = model.convert!.phase else { return XCTFail("not done: \(model.convert!.phase)") }
        XCTAssertEqual(outcome.made + outcome.same, 0)
        XCTAssertTrue(model.history.isEmpty)
    }

    /// 이미 그 형식이라 그대로 복사한 사진도 장수에 센다 (완료 카드와 같은 수)
    func testSameFormatPhotoCountsInHistory() async throws {
        let jpg = dir.appendingPathComponent("b.jpg")
        try Self.writeImage(to: jpg, type: .jpeg)
        model.settings.convertFormat = .jpg
        model.convertNow([jpg])
        await waitUntil { if case .ready = self.model.convert?.phase { return true }; return false }
        guard case .ready(let items) = model.convert!.phase else { return XCTFail("not ready: \(model.convert!.phase)") }
        model.convert!.run(items)
        await waitUntil { !self.model.history.isEmpty }
        XCTAssertEqual(model.history.first?.detail, "사진 포맷 변경 · JPG 1장")
    }

    /// 실패한 도구 작업은 최근 작업에 남기지 않는다
    func testFailedToolLeavesNoHistory() {
        let convert = ConvertModel(urls: [png], settings: model.settings)
        convert.phase = .failed("x", retry: nil)
        XCTAssertNil(convert.historyItem)
    }

    // MARK: 도우미

    /// 조건이 참이 될 때까지 50ms 간격으로 최대 timeout초 기다린다
    private func waitUntil(timeout: TimeInterval = 10, _ condition: () -> Bool) async {
        let end = Date().addingTimeInterval(timeout)
        while !condition() && Date() < end {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    /// 4×4 빨간 PNG
    private static func writePNG(to url: URL) throws {
        try writeImage(to: url, type: .png)
    }

    /// 4×4 빨간 그림을 주어진 형식으로
    private static func writeImage(to url: URL, type: UTType) throws {
        let ctx = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
    }
}
