import XCTest
@testable import FinderieUI

final class WindowSizingTests: XCTestCase {
    private var suite: String!
    private var d: UserDefaults!

    override func setUp() {
        suite = "WindowSizingTests-\(UUID().uuidString)"
        d = UserDefaults(suiteName: suite)!
        d.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        d.removePersistentDomain(forName: suite)
    }

    func testForgetsSavedFrameOnFirstRun() {
        d.set("728 313 650 464 0 0 1800 1130 ", forKey: WindowSizing.frameKey)
        XCTAssertTrue(WindowSizing.forgetFixedFrameOnce(d))
        XCTAssertNil(d.string(forKey: WindowSizing.frameKey))
    }

    func testKeepsFrameSavedAfterFirstRun() {
        WindowSizing.forgetFixedFrameOnce(d)
        d.set("100 100 900 600 0 0 1800 1130 ", forKey: WindowSizing.frameKey) // 사용자가 새로 바꾼 크기
        XCTAssertFalse(WindowSizing.forgetFixedFrameOnce(d))
        XCTAssertEqual(d.string(forKey: WindowSizing.frameKey), "100 100 900 600 0 0 1800 1130 ")
    }

    func testFreshInstallMarksDone() {
        XCTAssertTrue(WindowSizing.forgetFixedFrameOnce(d))
        XCTAssertTrue(d.bool(forKey: WindowSizing.resetDoneKey))
    }

    func testDefaultIsBiggerThanMinimum() {
        XCTAssertGreaterThan(WindowSizing.defaultWidth, WindowSizing.minWidth)
        XCTAssertGreaterThan(WindowSizing.defaultHeight, WindowSizing.minHeight)
    }
}
