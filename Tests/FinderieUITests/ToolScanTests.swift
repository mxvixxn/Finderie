import ImageIO
import XCTest
@testable import ConvertCore
@testable import ShrinkCore
@testable import ZipCore

/// 공유 준비 · 용량 줄이기 · 포맷 변경이 파일을 말없이 빠뜨리지 않는지
final class ToolScanTests: XCTestCase {
    private var base: URL!
    private var folder: URL!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("ToolScanTests-\(UUID().uuidString)")
        folder = base.appendingPathComponent("자료")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    private func image(_ name: String, type: String, pages: Int = 1, side: Int = 400) throws {
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(folder.appendingPathComponent(name) as CFURL, type as CFString, pages, nil))
        for page in 0..<pages {
            let ctx = CGContext(data: nil, width: side + page * 10, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            ctx.setFillColor(CGColor(red: Double(page) / 3, green: 0.5, blue: 0.2, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
            CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        }
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }

    private func size(_ path: String) throws -> (pages: Int, width: Int) {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil))
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        return (CGImageSourceGetCount(source), props?[kCGImagePropertyPixelWidth] as? Int ?? 0)
    }

    // MARK: 열 수 없는 폴더

    func testUnreadableFolderIsReported() throws {
        try image("a.jpg", type: "public.jpeg")
        let secret = folder.appendingPathComponent("비밀")
        try FileManager.default.createDirectory(at: secret, withIntermediateDirectories: true)
        chmod(secret.path, 0)
        defer { chmod(secret.path, 0o755) }
        for (name, scan) in [("공유 준비", { _ = try SendPrep.scan([self.folder]) }),
                             ("용량 줄이기", { _ = try Shrink.scan([self.folder]) }),
                             ("포맷 변경", { _ = try Convert.scan([self.folder]) })] as [(String, () throws -> Void)] {
            XCTAssertThrowsError(try scan(), name) { error in
                XCTAssertTrue(error.localizedDescription.precomposedStringWithCanonicalMapping.contains("비밀"), "\(name): \(error.localizedDescription)")
            }
        }
    }

    // MARK: 이름만 같은 파일

    func testShrinkingKeepsFilesWhoseNamesMeet() throws {
        try image("photo.bmp", type: "com.microsoft.bmp")
        try Data("원래 있던 jpg".utf8).write(to: folder.appendingPathComponent("photo.jpg"))
        try Data("메모".utf8).write(to: folder.appendingPathComponent("뒤.txt"))
        let o = try Shrink.apply(try Shrink.scan([folder]), kinds: Set(Shrink.Kind.allCases), level: .medium, mode: .copy)
        let made = try XCTUnwrap(o.folder).path + "/자료"
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: made).map(\.precomposedStringWithCanonicalMapping).sorted(),
                       ["photo 2.jpg", "photo.jpg", "뒤.txt"])
        XCTAssertEqual(try String(contentsOfFile: made + "/photo.jpg", encoding: .utf8), "원래 있던 jpg")
        XCTAssertEqual(o.shrunk, 1)
    }

    func testShrinkingChosenFilesWhoseNamesMeet() throws {
        try image("photo.bmp", type: "com.microsoft.bmp")
        try Data("원래 있던 jpg".utf8).write(to: folder.appendingPathComponent("photo.jpg"))
        let roots = ["photo.bmp", "photo.jpg"].map { folder.appendingPathComponent($0) }
        let o = try Shrink.apply(try Shrink.scan(roots), kinds: Set(Shrink.Kind.allCases), level: .medium, mode: .copy)
        let made = try XCTUnwrap(o.folder).path
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: made).sorted(), ["photo 2.jpg", "photo.jpg"])
        XCTAssertEqual(try String(contentsOfFile: made + "/photo.jpg", encoding: .utf8), "원래 있던 jpg")
    }

    // MARK: 여러 쪽 TIFF

    func testShrinkingLeavesMultiPageTIFFWhole() throws {
        try image("scan.tiff", type: "public.tiff", pages: 3)
        try image("one.tiff", type: "public.tiff")
        let report = try Shrink.scan([folder])
        XCTAssertEqual(report.items.map(\.path), ["자료/one.tiff"])
        let o = try Shrink.apply(report, kinds: Set(Shrink.Kind.allCases), level: .medium, mode: .copy)
        XCTAssertEqual(try size(try XCTUnwrap(o.folder).path + "/자료/scan.tiff").pages, 3)
    }

    func testConvertingMultiPageTIFFMakesOneFilePerPage() throws {
        try image("scan.tiff", type: "public.tiff", pages: 3)
        let o = try Convert.apply(try Convert.scan([folder]), roots: [folder], to: .png)
        let made = try XCTUnwrap(o.folder).path + "/자료"
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: made).sorted(), ["scan-1.png", "scan-2.png", "scan-3.png"])
        XCTAssertEqual(try (1...3).map { try size(made + "/scan-\($0).png").width }, [400, 410, 420])
        XCTAssertEqual(o.made, 3)
        XCTAssertEqual(o.failed, [])
    }
}
