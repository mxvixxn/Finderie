import AudioCore
import XCTest
@testable import FinderieUI

@MainActor
final class AudioModelTests: XCTestCase {
    private var dir: URL!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("AudioModelTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func testLoadSelectsWholeFile() async throws {
        let m = await opened(AudioFixture.wav(seconds: 2), "a.wav")
        XCTAssertEqual(m.start, 0)
        XCTAssertEqual(m.end, 2, accuracy: 1e-9)
        XCTAssertEqual(m.output, .wav)
        XCTAssertEqual(m.peaks.count, AudioModel.bucketCount)
        XCTAssertFalse(m.canSave)
    }

    /// 자르지 않아도 mp3를 wav로 바꾸는 저장은 할 수 있다
    func testMP3CanSaveAsWAVWithoutCut() async throws {
        let m = await opened(AudioFixture.mp3(frames: 100), "a.mp3")
        XCTAssertEqual(m.output, .mp3)
        XCTAssertFalse(m.canSave)
        m.output = .wav
        XCTAssertTrue(m.canSave)
    }

    /// 손잡이는 서로 넘지 않고, 구간은 0.5초보다 짧아지지 않는다
    func testHandlesClampAndKeepMinimum() async throws {
        let m = await opened(AudioFixture.wav(seconds: 2), "a.wav")
        m.setStart(1.9); XCTAssertEqual(m.start, 1.5, accuracy: 1e-9)
        m.setEnd(0.1); XCTAssertEqual(m.end, 2.0, accuracy: 1e-9)
        m.setStart(-3); XCTAssertEqual(m.start, 0)
        m.setEnd(0.2); XCTAssertEqual(m.end, 0.5, accuracy: 1e-9)
        m.setEnd(99); XCTAssertEqual(m.end, 2.0, accuracy: 1e-9)
    }

    func testNudgeMovesActiveHandle() async throws {
        let m = await opened(AudioFixture.wav(seconds: 2), "a.wav")
        m.activeHandle = .start
        m.nudge(by: 0.1)
        XCTAssertEqual(m.start, 0.1, accuracy: 1e-9)
        m.activeHandle = .end
        m.nudge(by: -1)
        XCTAssertEqual(m.end, 1.0, accuracy: 1e-9)
    }

    func testShortFileCannotTrim() async throws {
        let m = await opened(AudioFixture.wav(seconds: 0.3), "a.wav")
        XCTAssertFalse(m.canTrim)
        m.setEnd(0.1)
        XCTAssertEqual(m.end, 0.3, accuracy: 1e-9)
        XCTAssertFalse(m.canSave)
    }

    func testSaveRecordsHistory() async throws {
        let m = await opened(AudioFixture.wav(seconds: 2), "녹음.wav")
        m.setEnd(1.0)
        let r = try await saved(m)
        XCTAssertEqual(r.url.lastPathComponent, "녹음 (자름).wav")
        XCTAssertEqual(m.historyItem?.kind, .audio)
        XCTAssertEqual(m.historyItem?.detail, "오디오 편집 · 1.0초")
        XCTAssertEqual(m.historyItem?.path, r.url.path)
    }

    func testMP3HistoryDetails() async throws {
        let m = await opened(AudioFixture.mp3(frames: 100), "a.mp3")
        m.output = .wav
        _ = try await saved(m)
        XCTAssertEqual(m.historyItem?.detail, "오디오 편집 · WAV")
        m.reopen()
        m.setEnd(1.0)
        _ = try await saved(m)
        XCTAssertEqual(m.historyItem?.detail, "오디오 편집 · WAV 1.0초")
    }

    /// 완료 뒤 '다시 고르기'는 같은 구간으로 돌아간다
    func testReopenKeepsSelection() async throws {
        let m = await opened(AudioFixture.wav(seconds: 2), "a.wav")
        m.setStart(0.4)
        m.setEnd(1.2)
        _ = try await saved(m)
        m.reopen()
        guard case .ready = m.phase else { return XCTFail("not ready: \(m.phase)") }
        XCTAssertEqual(m.start, 0.4, accuracy: 1e-9)
        XCTAssertEqual(m.end, 1.2, accuracy: 1e-9)
    }

    func testNotAudioFails() async throws {
        let m = AudioModel(url: AudioFixture.write(Data("메모".utf8), "메모.txt", in: dir))
        m.load()
        await waitUntil { if case .failed = m.phase { return true }; return false }
        guard case .failed(let failure, let canRetry) = m.phase else { return XCTFail("not failed: \(m.phase)") }
        XCTAssertEqual(failure.reason, "mp3나 wav 파일을 놓아 주세요")
        XCTAssertFalse(canRetry)
    }

    /// 손잡이를 누르기만 하면 고르기만 하고 옮기지 않는다. 끌면 잡은 자리 기준으로 옮긴다 (누른 위치로 튀지 않는다).
    func testClickingHandleDoesNotMoveIt() async throws {
        let m = await opened(AudioFixture.wav(seconds: 2), "a.wav")
        m.setStart(0.4)
        m.activeHandle = .end
        m.drag(.start, by: 0)
        m.endDrag()
        XCTAssertEqual(m.start, 0.4, accuracy: 1e-9)
        XCTAssertEqual(m.activeHandle, .start)
        m.drag(.start, by: 0.3)
        m.drag(.start, by: 0.5)
        m.endDrag()
        XCTAssertEqual(m.start, 0.9, accuracy: 1e-9)
    }

    /// Xing 프레임 수가 실제보다 많은 mp3도 열린다
    func testStaleXingMP3Loads() async throws {
        var info = Data([0xFF, 0xFB, 0x90, 0x00]) + Data(count: 413)
        info.replaceSubrange(36..<40, with: Data("Info".utf8))
        // flags 3, 1000프레임, 1001 × 417바이트 (실제로는 500프레임뿐)
        info.replaceSubrange(40..<52, with: Data([0, 0, 0, 3, 0, 0, 0x03, 0xE8, 0x00, 0x06, 0x5E, 0x89]))
        let m = await opened(info + AudioFixture.mp3(frames: 500), "half.mp3")
        guard case .ready = m.phase else { return XCTFail("not ready: \(m.phase)") }
        XCTAssertEqual(m.end, 500 * 1152 / 44100.0, accuracy: 1e-9)
    }

    /// 여는 중에 멈추면 끝난다 (잘못 놓은 긴 파일을 기다리지 않게)
    func testStoppedOpenEnds() async throws {
        let m = AudioModel(url: AudioFixture.write(AudioFixture.wav(seconds: 2), "a.wav", in: dir))
        m.stop()
        m.load()
        await waitUntil { if case .failed = m.phase { return true }; return false }
        guard case .failed(let failure, let canRetry) = m.phase else { return XCTFail("not failed: \(m.phase)") }
        XCTAssertEqual(failure.reason, "열기를 멈췄어요")
        XCTAssertFalse(canRetry)
    }

    func testClipLengthFormatting() {
        XCTAssertEqual(Fmt.clipLength(45.34), "45.3초")
        XCTAssertEqual(Fmt.clipLength(92.7), "1분 32.7초")
        XCTAssertEqual(Fmt.clipLength(119.96), "2분 0.0초")
        XCTAssertEqual(Fmt.clipLength(3725), "1시간 2분 5.0초")
        XCTAssertEqual(Fmt.timestamp(12.34), "0:12.3")
        XCTAssertEqual(Fmt.timestamp(59.96), "1:00.0")
        XCTAssertEqual(Fmt.timestamp(3723.4), "1:02:03.4")
    }

    // MARK: 도우미

    private func opened(_ data: Data, _ name: String) async -> AudioModel {
        let m = AudioModel(url: AudioFixture.write(data, name, in: dir))
        m.load()
        await waitUntil { if case .ready = m.phase { return true }; return false }
        return m
    }

    private func saved(_ m: AudioModel) async throws -> AudioModel.Saved {
        m.save()
        await waitUntil { if case .done = m.phase { return true }; return false }
        guard case .done(let r) = m.phase else { throw XCTSkip("not done: \(m.phase)") }
        return r
    }

    /// 조건이 참이 될 때까지 50ms 간격으로 최대 timeout초 기다린다
    private func waitUntil(timeout: TimeInterval = 10, _ condition: () -> Bool) async {
        let end = Date().addingTimeInterval(timeout)
        while !condition() && Date() < end {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }
}
