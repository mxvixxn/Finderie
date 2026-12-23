import XCTest
@testable import FinderieUI
@testable import ZipCore

/// 인터넷에서 받은 압축 파일의 표시(com.apple.quarantine)가 푼 파일에도 남는지. 이 표시가 있어야 macOS가 앱을 처음 열 때 확인한다.
final class QuarantineTests: XCTestCase {
    private static let mark = "0083;65f00000;Safari;12345678-1234-1234-1234-123456789012"
    private var base: URL!
    private var out: URL!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("QuarantineTests-\(UUID().uuidString)")
        out = base.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try run("""
        mkdir -p 앱.app/Contents && echo hi > 앱.app/Contents/실행 && chmod 555 앱.app/Contents/실행 && ln -s 실행 앱.app/Contents/링크
        ditto -c -k --keepParent 앱.app a.zip && bsdtar -czf a.tar.gz 앱.app && bsdtar --format 7zip -cf a.7z 앱.app
        """)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    private func run(_ command: String) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-ec", command]
        p.currentDirectoryURL = base
        try p.run()
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0, command)
    }

    private func quarantine(_ path: String) -> String? {
        var buffer = [UInt8](repeating: 0, count: 512)
        let n = getxattr(path, "com.apple.quarantine", &buffer, buffer.count, 0, XATTR_NOFOLLOW)
        return n < 0 ? nil : String(decoding: buffer[..<n], as: UTF8.self)
    }

    private func extract(_ name: String) throws -> URL {
        let url = base.appendingPathComponent(name)
        if name.hasSuffix("7z") {
            return try SevenZip.extract(url, to: out, password: nil).destination
        }
        return try AppModel.extract(url, to: out, options: ZipOptions(), progress: { _, _ in }, cancel: CancelToken()).destination
    }

    func testDownloadedArchivesMarkWhatComesOut() throws {
        for name in ["a.zip", "a.tar.gz", "a.7z"] {
            let path = base.appendingPathComponent(name).path
            XCTAssertEqual(setxattr(path, "com.apple.quarantine", Self.mark, Self.mark.utf8.count, 0, 0), 0)
            let made = try extract(name).path
            for part in ["", "/Contents", "/Contents/실행"] {
                XCTAssertEqual(quarantine(made + part), Self.mark, name + part)
            }
            // tar는 원래부터 소유자 쓰기를 열어 둔다
            var st = stat()
            XCTAssertEqual(lstat(made + "/Contents/실행", &st), 0)
            XCTAssertEqual(st.st_mode & 0o777, name == "a.tar.gz" ? 0o755 : 0o555, "\(name): 권한은 그대로")
            try FileManager.default.removeItem(atPath: made)
        }
    }

    func testOrdinaryArchivesAreNotMarked() throws {
        for name in ["a.zip", "a.tar.gz", "a.7z"] {
            let made = try extract(name).path
            XCTAssertNil(quarantine(made + "/Contents/실행"), name)
            try FileManager.default.removeItem(atPath: made)
        }
    }
}
