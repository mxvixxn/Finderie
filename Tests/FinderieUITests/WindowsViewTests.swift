import XCTest
import Darwin
@testable import ZipCore

final class WindowsViewTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("WindowsViewTests-\(UUID().uuidString)")
            .appendingPathComponent("자료")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }

    /// 이름을 바이트 그대로 만든다 (Foundation은 이름을 자모로 풀어 버린다)
    private func put(_ name: String, _ text: String = "x") {
        let path = root.path + "/" + name
        let fd = open(path, O_CREAT | O_WRONLY, 0o644)
        XCTAssertGreaterThanOrEqual(fd, 0, name)
        _ = text.withCString { write(fd, $0, strlen($0)) }
        close(fd)
    }

    private func view(_ fixes: Set<SendPrep.Fix>) throws -> [SendPrep.WindowsItem] {
        let report = try SendPrep.scan([root])
        let top = SendPrep.windowsView(report, fixes: fixes)
        XCTAssertEqual(top.count, 1)
        return top[0].children ?? []
    }

    func testFixedNamesAndRemovedJunk() throws {
        put("회의록.txt".decomposedStringWithCanonicalMapping)
        put("일정:초안.txt")
        put("CON.txt")
        put(".DS_Store")
        let items = try view(Set(SendPrep.Fix.allCases))
        let names = items.map(\.name)
        XCTAssertTrue(names.contains("회의록.txt"))
        XCTAssertTrue(names.contains("일정-초안.txt"))
        XCTAssertTrue(names.contains("CON_.txt"))
        XCTAssertEqual(items.last?.name, ".DS_Store")
        XCTAssertEqual(items.last?.removed, true)
        XCTAssertEqual(items.first { $0.name == "일정-초안.txt" }?.original, "일정/초안.txt")
        XCTAssertEqual(items.first { $0.name == "일정-초안.txt" }?.renamed, true)
    }

    func testUnfixedHangulLooksScattered() throws {
        put("회의록.txt".decomposedStringWithCanonicalMapping)
        let items = try view([])
        XCTAssertEqual(items.first?.name, "ㅎㅚㅇㅢㄹㅗㄱ.txt")
        XCTAssertEqual(items.first?.renamed, true)
    }

    func testFoldersFirstAndNaturalOrder() throws {
        put("파일10.txt"); put("파일2.txt")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("폴더"), withIntermediateDirectories: false)
        let items = try view(Set(SendPrep.Fix.allCases))
        XCTAssertEqual(items.map(\.name), ["폴더", "파일2.txt", "파일10.txt"])
        XCTAssertNotNil(items[0].children)
    }

    func testWindowsSize() {
        XCTAssertEqual(SendPrep.windowsSize(0), "0KB")
        XCTAssertEqual(SendPrep.windowsSize(1), "1KB")
        XCTAssertEqual(SendPrep.windowsSize(1_500_000), "1,465KB")
    }
}
