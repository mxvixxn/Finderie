import XCTest
@testable import ZipCore

/// 심볼릭 링크가 든 tar. 링크를 따라 풀 폴더 바깥을 건드리면 안 된다.
/// bsdtar로는 만들 수 없는 순서라서 tar 헤더를 직접 쓴다.
final class ArchiveLinkTests: XCTestCase {
    private var base: URL!
    private var out: URL!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("ArchiveLinkTests-\(UUID().uuidString)")
        out = base.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    private enum Item {
        case file(String, String)
        case link(String, to: String)
    }

    private func tar(_ items: [Item]) throws -> URL {
        var data = Data()
        for item in items {
            var header = [UInt8](repeating: 0, count: 512)
            func put(_ s: String, at offset: Int) { for (i, b) in s.utf8.enumerated() { header[offset + i] = b } }
            var body = Data()
            switch item {
            case .file(let name, let text):
                put(name, at: 0); put("0", at: 156)
                body = Data(text.utf8)
            case .link(let name, let target):
                put(name, at: 0); put("2", at: 156); put(target, at: 157)
            }
            put("0000644", at: 100); put("0000000", at: 108); put("0000000", at: 116)
            put(String(format: "%011o", body.count), at: 124)
            put("00000000000", at: 136)
            put("ustar", at: 257); put("00", at: 263)
            put("        ", at: 148)
            put(String(format: "%06o", header.reduce(0) { $0 + Int($1) }) + "\0 ", at: 148)
            data.append(contentsOf: header)
            data.append(body)
            data.append(Data(count: (512 - body.count % 512) % 512))
        }
        data.append(Data(count: 1024))
        let url = base.appendingPathComponent("묶음.tar")
        try data.write(to: url)
        return url
    }

    func testLinkUnderLinkCannotDeleteFilesOutside() throws {
        let precious = base.appendingPathComponent("victim/precious/data.txt")
        try FileManager.default.createDirectory(at: precious.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "keep".write(to: precious, atomically: true, encoding: .utf8)
        // out/.finderie-…/x/a → victim, 그다음 x/a/precious 자리에 링크를 만들려고 한다
        let archive = try tar([.link("x/a", to: "../../../victim"), .link("x/a/precious", to: "/nowhere")])

        XCTAssertThrowsError(try ArchiveReader.extract(archive, to: out)) { error in
            guard case ZipError.unsafePath = error else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(try? String(contentsOf: precious, encoding: .utf8), "keep")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path), [], "풀다 만 것이 남지 않는다")
    }

    /// 폴더 항목 없이 하드 링크만 있는 tar (GNU tar로 파일만 골라 묶으면 이렇게 된다)
    func testHardLinkInAFolderNotListed() throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-ec", "mkdir a b && echo hi > a/f && ln a/f b/g && tar cf h.tar a/f b/g"]
        p.currentDirectoryURL = base
        try p.run()
        p.waitUntilExit()
        let r = try ArchiveReader.extract(base.appendingPathComponent("h.tar"), to: out)
        XCTAssertEqual(try String(contentsOfFile: r.destination.path + "/a/f", encoding: .utf8), "hi\n")
        XCTAssertEqual(try String(contentsOfFile: r.destination.path + "/b/g", encoding: .utf8), "hi\n")
    }

    func testOrdinaryLinksAreKept() throws {
        let archive = try tar([.file("앱/v1/읽어 주세요.txt", "안녕"), .link("앱/현재", to: "v1"), .link("앱/v1/바깥", to: "/usr/share")])
        let r = try ArchiveReader.extract(archive, to: out)
        let fm = FileManager.default
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: r.destination.path + "/현재"), "v1")
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: r.destination.path + "/v1/바깥"), "/usr/share")
        XCTAssertEqual(try String(contentsOfFile: r.destination.path + "/현재/읽어 주세요.txt", encoding: .utf8), "안녕")
    }
}
