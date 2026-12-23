import Combine
import XCTest
@testable import FinderieUI

@MainActor
final class SidebarModelTests: XCTestCase {
    private var model: AppModel!
    private var dir: URL!
    private var file: URL!
    private var wav: URL!
    private var wav2: URL!

    override func setUp() async throws {
        let suite = "FinderieUITests"
        UserDefaults().removePersistentDomain(forName: suite)
        model = AppModel(loadsHistory: false, historyDefaults: UserDefaults(suiteName: suite)!)
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("FinderieUITests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        file = dir.appendingPathComponent("a.txt")
        try Data().write(to: file)
        wav = AudioFixture.write(AudioFixture.wav(seconds: 1), "a.wav", in: dir)
        wav2 = AudioFixture.write(AudioFixture.wav(seconds: 1), "b.wav", in: dir)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func testSidebarSectionsOrder() {
        XCTAssertEqual(AppTab.sidebarSections.map(\.title), [nil, "전송", "파일 관리"])
        XCTAssertEqual(AppTab.sidebarSections.flatMap(\.tabs), [.history, .prep, .shrink, .convert, .audio, .zip])
    }

    func testSidebarTitles() {
        XCTAssertEqual(AppTab.allCases.map(\.title),
                       ["Windows와 공유 준비", "용량 줄이기", "사진 포맷 변경", "오디오 편집", "압축 및 풀기", "최근 작업"])
    }

    /// 저장된 @AppStorage("tab") 값이 업데이트 뒤에도 같은 도구를 가리켜야 한다
    func testSavedTabRawValuesUnchanged() {
        XCTAssertEqual(["prep", "shrink", "convert", "audio", "zip", "history"].compactMap(AppTab.init(rawValue:)),
                       [.prep, .shrink, .convert, .audio, .zip, .history])
    }

    func testIsBusyPerTab() {
        AppTab.allCases.forEach { XCTAssertFalse(model.isBusy($0), "\($0)") }
        model.convert = ConvertModel(urls: [file], settings: model.settings) // 처음 상태 .scanning = 일하는 중
        XCTAssertTrue(model.isBusy(.convert))
        XCTAssertFalse(model.isBusy(.prep))
        model.jobs = [Job(kind: .extract, inputs: [file], target: nil)] // .queued
        XCTAssertTrue(model.isBusy(.zip))
        XCTAssertFalse(model.isBusy(.history))
        model.audio = AudioModel(url: file) // 처음 상태 .loading = 일하는 중
        XCTAssertTrue(model.isBusy(.audio))
    }

    func testAcceptOnAudioTabOpensOneFile() {
        model.settings.tab = .audio
        model.accept([wav])
        XCTAssertNotNil(model.audio)
        XCTAssertNil(model.convert)
        XCTAssertTrue(model.jobs.isEmpty)
    }

    /// 여러 개를 놓으면 하나를 골라 열지 않고 안내한다 (놓은 순서를 사용자가 모른다)
    func testManyFilesAreRefused() {
        model.settings.tab = .audio
        model.accept([wav, wav2])
        guard case .failed(let failure, let canRetry) = model.audio?.phase else { return XCTFail("not failed") }
        XCTAssertEqual(failure.reason, "오디오 파일은 한 번에 하나씩 자를 수 있어요")
        XCTAssertFalse(canRetry)
    }

    /// Finder 우클릭 → 소리 자르기 · 바꾸기
    func testAudioNowSwitchesTab() {
        model.settings.tab = .zip
        model.audioNow([wav])
        XCTAssertEqual(model.settings.tab, .audio)
        XCTAssertNotNil(model.audio)
    }

    func testStartAudioIgnoredWhileBusy() {
        model.audioNow([wav])
        let first = model.audio // .loading
        model.audioNow([wav2])
        XCTAssertTrue(model.audio === first)
    }

    /// 도구가 멈추면 사이드바 진행 표시가 꺼지고, 화면이 다시 그려지도록 알린다
    func testBusyTabsClearsWhenToolStops() {
        model.convert = ConvertModel(urls: [file], settings: model.settings)
        XCTAssertEqual(model.busyTabs, [.convert])
        var fired = 0
        let sub = model.objectWillChange.sink { fired += 1 }
        model.convert!.phase = .failed("x", retry: nil)
        XCTAssertEqual(model.busyTabs, [])
        XCTAssertGreaterThan(fired, 0)
        sub.cancel()
    }

    func testBusyTabsFollowsJobPhase() {
        let job = Job(kind: .extract, inputs: [file], target: nil)
        model.jobs = [job]
        XCTAssertEqual(model.busyTabs, [.zip])
        job.phase = .failed
        XCTAssertEqual(model.busyTabs, [])
    }

    /// 최근 작업을 고른 채 Dock 아이콘이나 '다음으로 열기'로 파일이 들어오면 압축 · 풀기로 처리한다
    func testOpenWhileOnHistoryGoesToZip() {
        model.settings.tab = .history
        model.settings.skipCompressOptions = false
        model.open([file])
        XCTAssertEqual(model.settings.tab, .zip)
        XCTAssertNotNil(model.compressDraft)
    }

    /// Finder 우클릭 요청은 다른 도구가 일하는 중이어도 그 도구 화면으로 옮긴다
    func testFinderRequestSwitchesEvenWhenToolBusy() {
        model.settings.tab = .shrink
        model.shrink = ShrinkModel(urls: [file], settings: model.settings)
        model.extractNow([]) // ZIP이 없어 작업은 안 생긴다
        XCTAssertEqual(model.settings.tab, .zip)
    }

    func testSwitchingTabsKeepsToolState() {
        let shrink = ShrinkModel(urls: [file], settings: model.settings)
        model.shrink = shrink
        model.settings.tab = .zip
        model.settings.tab = .shrink
        XCTAssertTrue(model.shrink === shrink)
    }

    /// 최근 작업 화면에 파일을 놓아도 아무 일도 일어나지 않는다
    func testDropOnHistoryIsIgnored() {
        model.settings.tab = .history
        model.accept([file])
        XCTAssertNil(model.prep)
        XCTAssertNil(model.shrink)
        XCTAssertNil(model.convert)
        XCTAssertNil(model.compressDraft)
        XCTAssertTrue(model.jobs.isEmpty)
    }
}
