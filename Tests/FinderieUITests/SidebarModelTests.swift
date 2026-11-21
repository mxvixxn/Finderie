import XCTest
@testable import FinderieUI

@MainActor
final class SidebarModelTests: XCTestCase {
    private var model: AppModel!
    private var dir: URL!
    private var file: URL!

    override func setUp() async throws {
        let suite = "FinderieUITests"
        UserDefaults().removePersistentDomain(forName: suite)
        model = AppModel(loadsHistory: false, historyDefaults: UserDefaults(suiteName: suite)!)
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("FinderieUITests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        file = dir.appendingPathComponent("a.txt")
        try Data().write(to: file)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func testSidebarSectionsOrder() {
        XCTAssertEqual(AppTab.sidebarSections.map(\.title), ["보내기", "바꾸기", "압축", nil])
        XCTAssertEqual(AppTab.sidebarSections.flatMap(\.tabs), [.prep, .shrink, .convert, .zip, .history])
    }

    func testSidebarTitles() {
        XCTAssertEqual(AppTab.allCases.map(\.title),
                       ["Windows로 보낼 준비", "용량 줄이기", "사진 형식 바꾸기", "압축 · 풀기", "최근 작업"])
    }

    /// 저장된 @AppStorage("tab") 값이 업데이트 뒤에도 같은 도구를 가리켜야 한다
    func testSavedTabRawValuesUnchanged() {
        XCTAssertEqual(["prep", "shrink", "convert", "zip"].compactMap(AppTab.init(rawValue:)),
                       [.prep, .shrink, .convert, .zip])
    }

    func testIsBusyPerTab() {
        AppTab.allCases.forEach { XCTAssertFalse(model.isBusy($0), "\($0)") }
        model.convert = ConvertModel(urls: [file], settings: model.settings) // 처음 상태 .scanning = 일하는 중
        XCTAssertTrue(model.isBusy(.convert))
        XCTAssertFalse(model.isBusy(.prep))
        model.jobs = [Job(kind: .extract, inputs: [file], target: nil)] // .queued
        XCTAssertTrue(model.isBusy(.zip))
        XCTAssertFalse(model.isBusy(.history))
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
