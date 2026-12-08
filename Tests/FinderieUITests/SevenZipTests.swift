import XCTest
@testable import FinderieUI
@testable import ZipCore

/// 암호 걸린 7z를 앱 안의 7-Zip(개발 중에는 Vendor/7zip/7zz)으로 만들어 풀어 본다.
final class SevenZipTests: XCTestCase {
    private var work: URL!
    private var out: URL!

    override func setUpWithError() throws {
        try XCTSkipUnless(SevenZip.isAvailable, "Vendor/7zip/fetch.sh로 7zz를 먼저 받아야 해요")
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("SevenZipTests-\(UUID().uuidString)")
        work = base.appendingPathComponent("src")
        out = base.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: work.appendingPathComponent("비밀 자료"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try "계약 내용".write(to: work.appendingPathComponent("비밀 자료/계약.txt"), atomically: true, encoding: .utf8)
        try "x".write(to: work.appendingPathComponent("비밀 자료/.DS_Store"), atomically: true, encoding: .utf8)
    }

    override func tearDownWithError() throws {
        if let work { try? FileManager.default.removeItem(at: work.deletingLastPathComponent()) }
    }

    /// 7zz로 암호 7z를 만든다. hideNames면 파일 이름까지 숨긴다(-mhe).
    /// 암호는 표준 입력으로 넘긴다: Process는 인자의 한글을 자모로 풀어(NFD) 넘겨서 다른 암호가 된다.
    private func make(_ name: String, password: String, hideNames: Bool) throws -> URL {
        let archive = out.appendingPathComponent(name)
        let p = Process()
        p.executableURL = SevenZip.executable
        p.arguments = ["a", "-bso0", "-bsp0", "-p"] + (hideNames ? ["-mhe=on"] : []) + [archive.path, "비밀 자료"]
        p.currentDirectoryURL = work
        p.environment = SevenZip.environment
        let input = Pipe()
        p.standardInput = input
        try p.run()
        input.fileHandleForWriting.write(Data("\(password)\n\(password)\n".utf8))
        try input.fileHandleForWriting.close()
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0)
        return archive
    }

    private func extract(_ url: URL, password: String?) throws -> ZipReader.Result {
        var options = ZipOptions()
        options.password = password
        return try AppModel.extract(url, to: out, options: options, progress: { _, _ in }, cancel: CancelToken())
    }

    func testNoPasswordAsksForOne() throws {
        for hide in [false, true] {
            let archive = try make("잠금\(hide).7z", password: "열려라참깨", hideNames: hide)
            XCTAssertThrowsError(try extract(archive, password: nil)) { error in
                guard case ZipError.passwordRequired = error else { return XCTFail("\(hide): \(error)") }
            }
        }
        // 실패해도 아무것도 남기지 않는다
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: out.path).allSatisfy { $0.hasSuffix(".7z") })
    }

    func testWrongPassword() throws {
        let archive = try make("잠금.7z", password: "열려라참깨", hideNames: true)
        XCTAssertThrowsError(try extract(archive, password: "틀림")) { error in
            guard case ZipError.wrongPassword = error else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path), ["잠금.7z"])
    }

    func testRightPasswordWithKoreanPassword() throws {
        let archive = try make("잠금.7z", password: "열려라참깨", hideNames: true)
        let r = try extract(archive, password: "열려라참깨")
        XCTAssertEqual(r.destination.lastPathComponent, "비밀 자료")
        XCTAssertEqual(try String(contentsOf: r.destination.appendingPathComponent("계약.txt"), encoding: .utf8), "계약 내용")
        XCTAssertFalse(FileManager.default.fileExists(atPath: r.destination.appendingPathComponent(".DS_Store").path))
        XCTAssertEqual(r.fileCount, 1)
    }
}
