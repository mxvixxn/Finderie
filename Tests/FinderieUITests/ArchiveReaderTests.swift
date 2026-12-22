import XCTest
@testable import ZipCore

/// 7z · tar.gz · gz를 macOS의 bsdtar · gzip으로 만들어 ArchiveReader로 풀어 본다.
final class ArchiveReaderTests: XCTestCase {
    private var work: URL!
    private var out: URL!

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("ArchiveReaderTests-\(UUID().uuidString)")
        work = base.appendingPathComponent("src")
        out = base.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: work.deletingLastPathComponent())
    }

    private func run(_ tool: String, _ args: [String], in dir: URL? = nil) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.currentDirectoryURL = dir ?? work
        try p.run()
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0, "\(tool) \(args)")
    }

    private func write(_ rel: String, _ text: String) throws {
        let url = work.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

    func testTarGzWithOneFolderLandsAsThatFolder() throws {
        try write("자료/보고서.txt", "보고서")
        try write("자료/하위/메모.txt", "메모")
        try write("자료/.DS_Store", "x")
        let archive = out.appendingPathComponent("자료 묶음.tar.gz")
        try run("/usr/bin/bsdtar", ["-czf", archive.path, "자료"])
        let r = try ArchiveReader.extract(archive, to: out)
        XCTAssertEqual(r.destination.lastPathComponent, "자료")
        XCTAssertEqual(read(r.destination.appendingPathComponent("보고서.txt")), "보고서")
        XCTAssertEqual(read(r.destination.appendingPathComponent("하위/메모.txt")), "메모")
        XCTAssertFalse(FileManager.default.fileExists(atPath: r.destination.appendingPathComponent(".DS_Store").path))
        XCTAssertEqual(r.fileCount, 2)
        // 숨긴 임시 폴더가 남지 않는다
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: out.path).contains { $0.hasPrefix(".finderie-") })
    }

    func testSevenZipWithSeveralTopItemsGetsAFolder() throws {
        try write("가.txt", "가")
        try write("나.txt", "나")
        let archive = out.appendingPathComponent("두 파일.7z")
        try run("/usr/bin/bsdtar", ["-cf", archive.path, "--format", "7zip", "가.txt", "나.txt"])
        let r = try ArchiveReader.extract(archive, to: out)
        XCTAssertEqual(r.destination.lastPathComponent, "두 파일")
        XCTAssertEqual(read(r.destination.appendingPathComponent("가.txt")), "가")
        XCTAssertEqual(read(r.destination.appendingPathComponent("나.txt")), "나")
    }

    func testSingleGzipBecomesTheFile() throws {
        try write("기록.txt", "한 줄")
        try run("/usr/bin/gzip", ["-k", "기록.txt"])
        let archive = work.appendingPathComponent("기록.txt.gz")
        let r = try ArchiveReader.extract(archive, to: out)
        XCTAssertEqual(r.destination.lastPathComponent, "기록.txt")
        XCTAssertEqual(read(r.destination), "한 줄")
    }

    func testExistingNameGetsANumber() throws {
        try write("자료/a.txt", "a")
        let archive = out.appendingPathComponent("자료.tar.gz")
        try run("/usr/bin/bsdtar", ["-czf", archive.path, "자료"])
        try FileManager.default.createDirectory(at: out.appendingPathComponent("자료"), withIntermediateDirectories: false)
        let r = try ArchiveReader.extract(archive, to: out)
        XCTAssertEqual(r.destination.lastPathComponent, "자료 2")
    }

    func testPathEscapingIsRefused() throws {
        try write("evil.txt", "x")
        let inner = work.appendingPathComponent("inner")
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        let archive = out.appendingPathComponent("나쁜.tar")
        try run("/usr/bin/bsdtar", ["-cPf", archive.path, "../evil.txt"], in: inner)
        XCTAssertThrowsError(try ArchiveReader.extract(archive, to: out)) { error in
            guard case ZipError.unsafePath = error else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path), ["나쁜.tar"])
    }

    func testCorruptArchiveFails() throws {
        let archive = out.appendingPathComponent("깨진.7z")
        try Data("7z¼¯' broken".utf8).write(to: archive)
        XCTAssertThrowsError(try ArchiveReader.extract(archive, to: out))
    }

    func testStem() {
        XCTAssertEqual(ArchiveReader.stem(URL(fileURLWithPath: "/a/자료.tar.gz")), "자료")
        XCTAssertEqual(ArchiveReader.stem(URL(fileURLWithPath: "/a/자료.TGZ")), "자료")
        XCTAssertEqual(ArchiveReader.stem(URL(fileURLWithPath: "/a/메모.txt.gz")), "메모.txt")
        XCTAssertTrue(ArchiveReader.canExtract(URL(fileURLWithPath: "/a/b.7z")))
        XCTAssertFalse(ArchiveReader.canExtract(URL(fileURLWithPath: "/a/b.zip")))
    }
}
