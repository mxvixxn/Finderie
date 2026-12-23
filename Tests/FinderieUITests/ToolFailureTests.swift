import AudioCore
import XCTest
@testable import FinderieUI
@testable import ZipCore

/// 모든 도구의 실패 카드가 원인과 해결 방법을 함께 알려 주는지
@MainActor
final class ToolFailureTests: XCTestCase {
    private var dir: URL!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("ToolFailureTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        chmod(dir.path, 0o755)
        try? FileManager.default.removeItem(at: dir)
    }

    func testDiskFullExplainsSpace() {
        let f = ToolFailure(SendPrep.Failure(message: "복사하지 못했어요: a (No space left on device)", code: ENOSPC, path: dir.path))
        XCTAssertTrue(f.reason.hasPrefix("저장 공간이 부족해요."), f.reason)
        XCTAssertTrue(f.hint.contains("필요 없는 파일을 지워"), f.hint)
        XCTAssertEqual(f.location, dir.path)
    }

    /// 쓸 수 없는 폴더에 실제로 복사본을 만들다 막히면 권한을 알려 준다 (영어 시스템 문구가 아니라)
    func testReadOnlyFolderExplainsPermission() throws {
        try Data("x".utf8).write(to: dir.appendingPathComponent("질문?.txt"))
        let report = try SendPrep.scan([dir.appendingPathComponent("질문?.txt")])
        chmod(dir.path, 0o555)
        XCTAssertThrowsError(try SendPrep.apply(report, fixes: [.names], mode: .copy)) { error in
            let f = ToolFailure(error)
            XCTAssertTrue(f.reason.contains("쓸 권한이 없어요"), f.reason)
            XCTAssertTrue(f.hint.contains("Finderie를 허용"), f.hint)
        }
    }

    /// 같은 권한 오류라도 원본을 못 읽는 경우는 다르게 알려 준다
    func testUnreadableFileExplainsReading() throws {
        let file = dir.appendingPathComponent("비밀.txt")
        try Data("x".utf8).write(to: file)
        chmod(file.path, 0)
        let f = ToolFailure(SendPrep.Failure(message: "x", code: EACCES, path: file.path))
        XCTAssertTrue(f.reason.contains("읽을 권한이 없어요"), f.reason)
    }

    func testUnknownErrorKeepsItsMessageAndGivesHint() {
        let f = ToolFailure(SendPrep.Failure(message: "사진을 읽지 못했어요"), hint: ToolFailure.checkFile)
        XCTAssertEqual(f, ToolFailure(reason: "사진을 읽지 못했어요", hint: ToolFailure.checkFile))
    }

    func testAudioErrorsSayWhatToOpen() {
        for error in [AudioError.notAudio, .unreadableMP3, .unsupportedWAV] {
            let f = ToolFailure(error)
            XCTAssertEqual(f.reason, error.errorDescription)
            XCTAssertTrue(f.hint.contains("mp3"), f.hint)
        }
    }

    /// 깨진 ZIP은 미리보기에서도 실패로 표시한다
    func testBrokenZipPreviewFails() async throws {
        let zip = dir.appendingPathComponent("깨진.zip")
        try Data("not a zip".utf8).write(to: zip)
        let preview = PreviewModel(zip: zip, destination: .besideZip)
        preview.load()
        let end = Date().addingTimeInterval(10)
        while preview.loading && Date() < end { try? await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertNotNil(preview.failure)
        XCTAssertEqual(preview.statusItems, [StatusItem("상태", "실패")])
    }
}
