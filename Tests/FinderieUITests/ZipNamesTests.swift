import XCTest
import Darwin
@testable import ZipCore

/// 압축할 때 Windows에서 못 쓰는 이름을 고치는지 (ZIP 안의 이름을 다시 읽어 확인한다)
final class ZipNamesTests: XCTestCase {
    private var base: URL!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("ZipNamesTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    /// 이름을 바이트 그대로 만든다 (Foundation은 이름을 자모로 풀어 버린다)
    private func put(_ rel: String) {
        var path = base.path
        let parts = rel.split(separator: "/")
        for dir in parts.dropLast() {
            path += "/" + dir
            mkdir(path, 0o755)
        }
        let fd = open(path + "/" + parts.last!, O_CREAT | O_WRONLY, 0o644)
        XCTAssertGreaterThanOrEqual(fd, 0, rel)
        _ = rel.withCString { write(fd, $0, strlen($0)) }
        close(fd)
    }

    private func names(_ items: [String], _ encoding: NameEncoding = .windowsUTF8) throws -> [String] {
        let zip = base.appendingPathComponent("결과-\(UUID().uuidString).zip")
        _ = try ZipWriter.compress(items.map { base.appendingPathComponent($0) }, to: zip,
                                   options: ZipOptions(nameEncoding: encoding))
        return try ZipReader.entries(of: zip).map(\.name).sorted()
    }

    func testForbiddenReservedAndTrailingNames() throws {
        for name in ["CON.txt", "끝점.", "a:b.txt", "물음?.txt", "보통.txt"] { put("시험/" + name) }
        for encoding in [NameEncoding.windowsUTF8, .windowsCP949] {
            XCTAssertEqual(try names(["시험"], encoding),
                           ["시험/", "시험/CON_.txt", "시험/a-b.txt", "시험/끝점", "시험/물음.txt", "시험/보통.txt"].sorted(),
                           "\(encoding)")
        }
    }

    func testRenamedFolderCarriesItsContents() throws {
        put("시험/AUX/안쪽:폴더/메모.txt")
        XCTAssertEqual(try names(["시험"]),
                       ["시험/", "시험/AUX_/", "시험/AUX_/안쪽-폴더/", "시험/AUX_/안쪽-폴더/메모.txt"].sorted())
    }

    /// 고치지 않아도 되는 이름이 자리를 먼저 잡고, 고친 이름에 번호가 붙는다
    func testCollisionAfterFixingGetsNumber() throws {
        put("시험/a:b.txt")
        put("시험/a-b.txt")
        XCTAssertEqual(try names(["시험"]), ["시험/", "시험/a-b (2).txt", "시험/a-b.txt"].sorted())
    }

    func testMacDefaultKeepsNames() throws {
        put("시험/CON.txt")
        put("시험/끝점.")
        XCTAssertEqual(try names(["시험"], .macDefault), ["시험/", "시험/CON.txt", "시험/끝점."].sorted())
    }

    /// 다른 곳에 있는 같은 이름의 폴더를 함께 압축해도 내용이 섞이지 않는다
    func testSameNamedFoldersStayApart() throws {
        put("가/자료/하나.txt")
        put("나/자료/둘.txt")
        XCTAssertEqual(try names(["가/자료", "나/자료"]),
                       ["자료/", "자료/하나.txt", "자료 (2)/", "자료 (2)/둘.txt"].sorted())
    }
}
