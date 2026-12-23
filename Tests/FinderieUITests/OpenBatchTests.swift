import XCTest
@testable import FinderieUI

/// 한 번에 연 파일은 SwiftUI가 둘로 나눠 준다: 첫 파일은 onOpenURL, 나머지는 application(_:open:).
/// 둘을 한 묶음으로 모아서 넘기는지 확인한다.
@MainActor
final class OpenBatchTests: XCTestCase {
    private var model: AppModel!
    private var dir: URL!
    private var files: [URL] = []

    override func setUp() async throws {
        let suite = "FinderieUITests"
        UserDefaults().removePersistentDomain(forName: suite)
        model = AppModel(loadsHistory: false, historyDefaults: UserDefaults(suiteName: suite)!)
        model.settings.skipCompressOptions = false
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("FinderieUITests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        files = try ["a.txt", "b.txt", "c.txt"].map {
            let url = dir.appendingPathComponent($0)
            try Data("x".utf8).write(to: url)
            return url
        }
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    /// 메인 큐에 먼저 들어간 일이 끝날 때까지 기다린다
    private func drainMainQueue() async {
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }

    func testFirstFileAndRestArriveTogetherInOrder() async {
        var batches: [[URL]] = []
        let batch = OpenBatch { batches.append($0) }
        batch.add([files[0]])
        batch.add([files[1], files[2]])
        XCTAssertEqual(batches, [], "나머지를 받기 전에 넘기면 안 된다")
        await drainMainQueue()
        XCTAssertEqual(batches, [files])
    }

    /// 파일 하나를 열면 application(_:open:)은 빈 목록으로 불린다
    func testSingleFile() async {
        var batches: [[URL]] = []
        let batch = OpenBatch { batches.append($0) }
        batch.add([files[0]])
        batch.add([])
        await drainMainQueue()
        XCTAssertEqual(batches, [[files[0]]])
    }

    /// finderie:// 주소를 열 때도 application(_:open:)이 빈 목록으로 불린다
    func testNothingToOpen() async {
        var batches: [[URL]] = []
        let batch = OpenBatch { batches.append($0) }
        batch.add([])
        await drainMainQueue()
        XCTAssertEqual(batches, [])
    }

    func testNextOpenIsSeparateBatch() async {
        var batches: [[URL]] = []
        let batch = OpenBatch { batches.append($0) }
        batch.add([files[0]])
        await drainMainQueue()
        batch.add([files[1]])
        await drainMainQueue()
        XCTAssertEqual(batches, [[files[0]], [files[1]]])
    }

    /// 여러 파일을 받는 도구마다 모두 한 작업으로 들어간다
    func testAllFilesReachEachTool() async {
        let batch = OpenBatch { [model] in model!.open($0) }
        for tab in [AppTab.prep, .shrink, .convert, .zip] {
            model.settings.tab = tab
            batch.add([files[0]])
            batch.add([files[1], files[2]])
            await drainMainQueue()
        }
        XCTAssertEqual(model.prep?.urls, files)
        XCTAssertEqual(model.shrink?.urls, files)
        XCTAssertEqual(model.convert?.urls, files)
        XCTAssertEqual(model.compressDraft?.urls, files)
    }
}
