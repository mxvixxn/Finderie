import AppKit
@testable import ConvertCore
import ShrinkCore
import SwiftUI
import XCTest
@testable import FinderieUI
@testable import ZipCore

/// 아래 알약이 화면의 상태와 같은 말을 하는지
@MainActor
final class StatusItemsTests: XCTestCase {
    private var dir: URL!
    private var settings: AppSettings!
    private let done = StatusItem("상태", "끝났어요")
    private let failed = StatusItem("상태", "실패")

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("StatusItemsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: dir.appendingPathComponent("질문?.txt"))
        settings = AppSettings()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func labels(_ items: [StatusItem]) -> [String] { items.map(\.label) }

    /// 다 고친 뒤에는 "고칠 것"이 남아 있지 않다
    func testPrepDoneHasNothingLeftToFix() throws {
        let prep = PrepModel(urls: [dir], settings: settings)
        let report = try SendPrep.scan([dir])
        prep.phase = .ready(report)
        XCTAssertEqual(prep.statusItems.last, StatusItem("고칠 것", "1개", accent: true))
        prep.phase = .done(report, SendPrep.Outcome(items: [], folder: nil), zip: nil)
        XCTAssertFalse(labels(prep.statusItems).contains("고칠 것"))
        XCTAssertEqual(prep.statusItems.last, done)
    }

    /// 다시 해 볼 수 있는 실패도 실패라고 알려 준다
    func testRetryableFailuresSayFailed() throws {
        let prep = PrepModel(urls: [dir], settings: settings)
        prep.phase = .failed("x", retry: try SendPrep.scan([dir]))
        XCTAssertEqual(prep.statusItems, [failed])
        let shrink = ShrinkModel(urls: [dir], settings: settings)
        shrink.phase = .failed("x", retry: try Shrink.scan([dir]))
        XCTAssertEqual(shrink.statusItems, [failed])
        let convert = ConvertModel(urls: [dir], settings: settings)
        convert.phase = .failed("x", retry: [])
        XCTAssertEqual(convert.statusItems, [failed])
        let audio = AudioModel(url: dir)
        audio.phase = .failed("x", canRetry: true)
        XCTAssertEqual(audio.statusItems, [failed])
    }

    /// 사진 장수는 완료 카드처럼 이미 그 형식이던 것까지 센다
    func testConvertDoneCountsSameFormatPhotos() {
        let convert = ConvertModel(urls: [dir], settings: settings)
        var outcome = Convert.Outcome()
        outcome.made = 2
        outcome.same = 1
        convert.phase = .done(outcome)
        XCTAssertEqual(convert.statusItems, [StatusItem("사진", "3장"), done])
    }

    /// 일하는 중에는 진행률만 강조한다
    func testOnlyProgressIsAccentedWhileWorking() throws {
        let prep = PrepModel(urls: [dir], settings: settings)
        prep.phase = .working(try SendPrep.scan([dir]))
        XCTAssertEqual(prep.statusItems.filter(\.accent).map(\.label), ["진행"])
        let convert = ConvertModel(urls: [dir], settings: settings)
        convert.phase = .working([])
        XCTAssertEqual(convert.statusItems.filter(\.accent).map(\.label), ["진행"])
    }

    /// 할 일이 없으면 결과를 예상하지 않는다
    func testNothingToDoShowsNoEstimate() throws {
        let shrink = ShrinkModel(urls: [dir], settings: settings)
        shrink.phase = .ready(try Shrink.scan([dir]))
        XCTAssertEqual(labels(shrink.statusItems), ["파일", "지금"])
        let convert = ConvertModel(urls: [dir], settings: settings)
        convert.phase = .ready([])
        XCTAssertEqual(convert.statusItems, [StatusItem("사진", "0장")])
    }

    /// 오디오 저장 크기는 실제로 저장될 크기라 "약"을 붙이지 않는다
    func testAudioSizeIsExact() async throws {
        let url = dir.appendingPathComponent("a.wav")
        try AudioFixture.wav(seconds: 2).write(to: url)
        let audio = AudioModel(url: url)
        audio.load()
        let end = Date().addingTimeInterval(10)
        while audio.clip == nil && Date() < end { try? await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(audio.statusItems.last, StatusItem("저장 크기", Fmt.bytes(audio.estimatedSize), accent: true))
    }

    /// 실패한 압축 · 풀기는 끝난 작업과 따로 센다
    func testFailedJobsAreCountedApart() {
        let model = AppModel(loadsHistory: false)
        let ok = Job(kind: .compress, inputs: [dir], target: nil), bad = Job(kind: .extract, inputs: [dir], target: nil)
        ok.phase = .done
        bad.phase = .failed
        model.jobs = [ok, bad]
        XCTAssertEqual(model.jobStatusItems, [StatusItem("완료", "1개"), StatusItem("실패", "1개")])
    }

    /// 성공 · 경고 색 글자는 라이트 · 다크 카드 위에서 모두 읽을 수 있다 (WCAG AA 4.5:1)
    func testStatusColorsAreReadable() throws {
        for (name, card) in [(NSAppearance.Name.aqua, 0xF7), (.darkAqua, 0x3E)] {
            for color in [Theme.success, Theme.warning] {
                let ratio = try contrast(color, onGray: Double(card) / 255, NSAppearance(named: name)!)
                XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(name.rawValue) \(color)")
            }
        }
    }

    private func contrast(_ color: Color, onGray gray: Double, _ appearance: NSAppearance) throws -> Double {
        var rgb: NSColor?
        appearance.performAsCurrentDrawingAppearance { rgb = NSColor(color).usingColorSpace(.sRGB) }
        let c = try XCTUnwrap(rgb)
        func linear(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let text = 0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) + 0.0722 * linear(c.blueComponent)
        let back = linear(gray)
        return (max(text, back) + 0.05) / (min(text, back) + 0.05)
    }
}
