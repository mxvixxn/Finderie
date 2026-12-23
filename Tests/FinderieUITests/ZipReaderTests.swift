import XCTest
@testable import FinderieUI
@testable import ZipCore

/// 다른 프로그램이 만들었거나 손상된 ZIP을 풀 때
final class ZipReaderTests: XCTestCase {
    private var base: URL!
    private var out: URL!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("ZipReaderTests-\(UUID().uuidString)")
        out = base.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    // MARK: 도구

    private struct Item {
        var name: String
        var data = ""
        var mode: UInt32 = 0o100644
        /// 목록에 적을 값을 바꿔치기한다 (Zip64 보조 필드로)
        var size: UInt64?, compressed: UInt64?, offset: UInt64?
    }

    /// 압축하지 않는 ZIP을 바이트로 직접 만든다. tail로 목록 위치 같은 값을 망가뜨릴 수 있다.
    private func zip(_ items: [Item], centralOffset: UInt64? = nil, centralSize: UInt64? = nil, zip64EndAt: UInt64? = nil) throws -> URL {
        var d = Data(), central = Data()
        for item in items {
            let name = Array(item.name.utf8), body = Array(item.data.utf8), crc = CRC32.checksum(body)
            let at = UInt64(d.count)
            d.le32(0x0403_4B50); d.le16(20); d.le16(1 << 11); d.le16(0); d.le16(0); d.le16(0x21)
            d.le32(crc); d.le32(UInt32(body.count)); d.le32(UInt32(body.count)); d.le16(UInt16(name.count)); d.le16(0)
            d.append(contentsOf: name); d.append(contentsOf: body)
            let odd = item.size != nil || item.compressed != nil || item.offset != nil
            central.le32(0x0201_4B50); central.le16(3 << 8 | 45); central.le16(45); central.le16(1 << 11); central.le16(0)
            central.le16(0); central.le16(0x21); central.le32(crc)
            central.le32(odd ? .max : UInt32(body.count)); central.le32(odd ? .max : UInt32(body.count))
            central.le16(UInt16(name.count)); central.le16(odd ? 28 : 0); central.le16(0); central.le16(0); central.le16(0)
            central.le32(item.mode << 16); central.le32(odd ? .max : UInt32(at))
            central.append(contentsOf: name)
            if odd {
                central.le16(1); central.le16(24)
                central.le64(item.size ?? UInt64(body.count)); central.le64(item.compressed ?? UInt64(body.count)); central.le64(item.offset ?? at)
            }
        }
        let start = UInt64(d.count)
        d.append(central)
        let end = UInt64(d.count)
        if centralOffset != nil || centralSize != nil || zip64EndAt != nil {
            d.le32(0x0606_4B50); d.le64(44); d.le16(45); d.le16(45); d.le32(0); d.le32(0)
            d.le64(UInt64(items.count)); d.le64(UInt64(items.count))
            d.le64(centralSize ?? UInt64(central.count)); d.le64(centralOffset ?? start)
            d.le32(0x0706_4B50); d.le32(0); d.le64(zip64EndAt ?? end); d.le32(1)
            d.le32(0x0605_4B50); d.le32(0); d.le16(.max); d.le16(.max); d.le32(.max); d.le32(.max); d.le16(0)
        } else {
            d.le32(0x0605_4B50); d.le32(0); d.le16(UInt16(items.count)); d.le16(UInt16(items.count))
            d.le32(UInt32(central.count)); d.le32(UInt32(start)); d.le16(0)
        }
        let url = base.appendingPathComponent("묶음-\(UUID().uuidString.prefix(4)).zip")
        try d.write(to: url)
        return url
    }

    private func run(_ command: String) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-c", command]
        p.currentDirectoryURL = base
        try p.run()
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0, command)
    }

    private func contents(_ folder: URL) throws -> [String: String] {
        var found: [String: String] = [:]
        for rel in try FileManager.default.subpathsOfDirectory(atPath: folder.path) {
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: folder.path + "/" + rel, isDirectory: &isDir)
            if !isDir.boolValue {
                found[rel.precomposedStringWithCanonicalMapping] = try String(contentsOfFile: folder.path + "/" + rel, encoding: .utf8)
            }
        }
        return found
    }

    // MARK: 손상된 Zip64

    func testDamagedZip64IsAnErrorNotACrash() throws {
        let max = UInt64.max
        XCTAssertEqual(try ZipReader.entries(of: zip([Item(name: "a", data: "x")], centralOffset: nil, centralSize: nil, zip64EndAt: nil)).count, 1)
        let broken = [
            try zip([Item(name: "a", data: "x")], centralOffset: max - 10),
            try zip([Item(name: "a", data: "x")], centralSize: max - 10),
            try zip([Item(name: "a", data: "x")], zip64EndAt: max - 10),
            try zip([Item(name: "a", data: "x", size: max - 1)]),
            try zip([Item(name: "a", data: "x", compressed: max - 1)]),
            try zip([Item(name: "a", data: "x", offset: max - 1)]),
            try zip([Item(name: "a", data: "x", size: 1 << 62), Item(name: "b", data: "y", size: 1 << 62), Item(name: "c", data: "z", size: 1 << 62)]),
        ]
        for (i, url) in broken.enumerated() {
            XCTAssertThrowsError(try ZipReader.entries(of: url), "\(i)") { error in
                guard case ZipError.corrupt = error else { return XCTFail("\(i): \(error)") }
            }
            XCTAssertThrowsError(try ZipReader.extract(url, to: out, options: ZipOptions()), "\(i)")
        }
    }

    // MARK: 이름 겹침

    func testNamesDifferingOnlyInCaseAreBothKept() throws {
        let url = try zip([Item(name: "d/Readme.txt", data: "하나"), Item(name: "d/readme.txt", data: "둘"), Item(name: "d/README.TXT", data: "셋")])
        let r = try ZipReader.extract(url, to: out, options: ZipOptions())
        XCTAssertEqual(try contents(r.destination), ["Readme.txt": "하나", "readme (2).txt": "둘", "README (3).TXT": "셋"])
        XCTAssertEqual(r.fileCount, 3)
    }

    func testFileNamedLikeAFolderIsKept() throws {
        let url = try zip([Item(name: "d/Data", data: "파일"), Item(name: "d/data/안.txt", data: "안")])
        let r = try ZipReader.extract(url, to: out, options: ZipOptions())
        XCTAssertEqual(try contents(r.destination), ["Data (2)": "파일", "data/안.txt": "안"])
    }

    func testSamePathTwiceUsesTheLaterOne() throws {
        let url = try zip([Item(name: "d/a.txt", data: "옛것"), Item(name: "d/a.txt", data: "새것")])
        let r = try ZipReader.extract(url, to: out, options: ZipOptions())
        XCTAssertEqual(try contents(r.destination), ["a.txt": "새것"])
    }

    // MARK: 심볼릭 링크

    func testSymbolicLinksAreRestored() throws {
        try run("mkdir -p App.app/Versions/A && echo hi > App.app/Versions/A/실행 && ln -s A App.app/Versions/Current && ditto -c -k --keepParent App.app 앱.zip")
        let r = try ZipReader.extract(base.appendingPathComponent("앱.zip"), to: out, options: ZipOptions())
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: r.destination.path + "/Versions/Current"), "A")
        XCTAssertEqual(try String(contentsOfFile: r.destination.path + "/Versions/Current/실행", encoding: .utf8), "hi\n")
        XCTAssertEqual(r.fileCount, 1)
    }

    func testNothingIsWrittenThroughALink() throws {
        let victim = base.appendingPathComponent("victim")
        try FileManager.default.createDirectory(at: victim, withIntermediateDirectories: true)
        try "keep".write(to: victim.appendingPathComponent("data.txt"), atomically: true, encoding: .utf8)
        let link: UInt32 = 0o120755
        for items in [
            [Item(name: "x/a", data: victim.path, mode: link), Item(name: "x/a/data.txt", data: "덮어쓰기")],
            [Item(name: "x/a", data: victim.path, mode: link), Item(name: "x/a/data.txt", data: "/nowhere", mode: link)],
            [Item(name: "x/a", data: victim.path, mode: link), Item(name: "x/A/data.txt", data: "덮어쓰기")],
        ] {
            _ = try? ZipReader.extract(try zip(items), to: out, options: ZipOptions())
            XCTAssertEqual(try contents(victim), ["data.txt": "keep"])
            XCTAssertNil(try? FileManager.default.destinationOfSymbolicLink(atPath: victim.path + "/data.txt"))
        }
    }

    func testCompressingKeepsLinks() throws {
        try run("mkdir -p 앱/v1 && echo hi > 앱/v1/f && ln -s v1 앱/현재")
        for encoding in NameEncoding.allCases {
            let url = base.appendingPathComponent("\(encoding).zip")
            try ZipWriter.compress([base.appendingPathComponent("앱")], to: url, options: ZipOptions(nameEncoding: encoding))
            let r = try ZipReader.extract(url, to: out, options: ZipOptions())
            XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: r.destination.path + "/현재"), "v1", "\(encoding)")
        }
        // 다른 프로그램도 링크로 읽는다
        try run("mkdir sys && ditto -x -k macDefault.zip sys && unzip -tq macDefault.zip")
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: base.path + "/sys/앱/현재"), "v1")
    }

    // MARK: 큰 파일 하나

    /// 진행률이 중간값을 알리고, 도중에 멈출 수 있는지
    private func assertProgressAndCancel(_ url: URL, password: String?, file: StaticString = #filePath, line: UInt = #line) throws {
        var options = ZipOptions()
        options.password = password
        let seen = Seen()
        let r = try ZipReader.extract(url, to: out, options: options, progress: { f, _ in seen.add(f) })
        XCTAssertTrue(seen.values.contains { $0 > 0 && $0 < 1 }, "중간 진행률이 없다: \(seen.values)", file: file, line: line)
        XCTAssertEqual(seen.values, seen.values.sorted(), "뒤로 가지 않는다", file: file, line: line)
        try FileManager.default.removeItem(at: r.destination)

        let token = CancelToken()
        XCTAssertThrowsError(try ZipReader.extract(url, to: out, options: options, progress: { _, _ in token.cancel() }, cancel: token),
                             file: file, line: line) { error in
            guard case ZipError.cancelled = error else { return XCTFail("\(error)", file: file, line: line) }
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path), [], file: file, line: line)
    }

    func testOneBigFileReportsProgressAndStops() throws {
        try run("mkfile -n 200m big.bin && zip -1q big.zip big.bin")
        try assertProgressAndCancel(base.appendingPathComponent("big.zip"), password: nil)
    }

    func testOneBigEncryptedFileReportsProgressAndStops() throws {
        try run("mkfile -n 20m big.bin && zip -0q -P 1234 big.zip big.bin")
        try assertProgressAndCancel(base.appendingPathComponent("big.zip"), password: "1234")
    }

    // MARK: 아주 깊은 폴더

    func testVeryDeepPathDoesNotCrash() throws {
        let url = try zip([Item(name: String(repeating: "a/", count: 32_000) + "f.txt", data: "x"), Item(name: "보통/메모.txt", data: "y")])
        let tree = PreviewTree.build(try ZipReader.entries(of: url))
        XCTAssertEqual(tree.files, 2)
        XCTAssertEqual(tree.hidden, 1)
        XCTAssertEqual(tree.rows.map(\.name), ["보통", "메모.txt"])
        XCTAssertThrowsError(try ZipReader.extract(url, to: out, options: ZipOptions()))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path), [])
    }
}

private final class Seen: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [Double] = []
    func add(_ f: Double) { lock.lock(); all.append(f); lock.unlock() }
    var values: [Double] { lock.lock(); defer { lock.unlock() }; return all }
}
