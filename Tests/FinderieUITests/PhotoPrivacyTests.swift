import CoreGraphics
import ImageIO
import XCTest
@testable import ZipCore

/// 사진에서 위치·기기 정보를 지운 사본에 정말 아무것도 남지 않는지, 그리고 화질과 방향은 그대로인지
final class PhotoPrivacyTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("PhotoPrivacyTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    // MARK: 만들기

    private func image(seed: Int) -> CGImage {
        let ctx = CGContext(data: nil, width: 40, height: 24, bitsPerComponent: 8, bytesPerRow: 160,
                            space: CGColorSpace(name: CGColorSpace.displayP3)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let p = ctx.data!.assumingMemoryBound(to: UInt8.self)
        for i in 0..<(160 * 24) { p[i] = UInt8(truncatingIfNeeded: i &* 31 &+ seed &* 77) }
        return ctx.makeImage()!
    }

    /// 위치·기기·일련번호가 든 사진. 방향은 6(오른쪽으로 돌림)
    private func photo(_ name: String, type: String, pages: Int = 1) throws -> String {
        let url = dir.appendingPathComponent(name)
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type as CFString, pages, nil))
        for page in 0..<pages {
            let props: [CFString: Any] = [
                kCGImagePropertyOrientation: 6,
                kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 37.5, kCGImagePropertyGPSLatitudeRef: "N",
                                                kCGImagePropertyGPSLongitude: 127.0, kCGImagePropertyGPSLongitudeRef: "E"],
                kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Zanon", kCGImagePropertyTIFFModel: "Qamera R5",
                                                 kCGImagePropertyTIFFCompression: 5],
                kCGImagePropertyExifDictionary: [kCGImagePropertyExifBodySerialNumber: "SN-000777",
                                                 kCGImagePropertyExifFNumber: 2.8],
            ]
            CGImageDestinationAddImage(dest, image(seed: page), props as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url.path
    }

    // MARK: 보기

    private func source(_ path: String) throws -> CGImageSource {
        try XCTUnwrap(CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil))
    }

    private func props(_ path: String, page: Int = 0) throws -> [CFString: Any] {
        try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source(path), page, nil) as? [CFString: Any])
    }

    private func pixels(_ path: String, page: Int = 0) throws -> Data {
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source(path), page, nil))
        return try XCTUnwrap(image.dataProvider?.data) as Data
    }

    private func assertClean(_ path: String, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(Privacy.inspect(path).map(\.kind), [], file: file, line: line)
        let raw = try Data(contentsOf: URL(fileURLWithPath: path))
        for secret in ["Zanon", "Qamera", "SN-000777"] {
            XCTAssertNil(raw.range(of: Data(secret.utf8)), "\(secret)이(가) 파일 안에 남았다", file: file, line: line)
        }
    }

    // MARK: 테스트

    func testPNGLosesLocationAndDeviceButKeepsPixelsAndOrientation() throws {
        let src = try photo("사진.png", type: "public.png")
        XCTAssertEqual(Privacy.inspect(src).map(\.kind), [.photoLocation, .photoDevice])
        let dst = dir.appendingPathComponent("out.png").path
        try Privacy.strip(src, to: dst)
        try assertClean(dst)
        XCTAssertEqual(try pixels(dst), try pixels(src))
        XCTAssertEqual(try props(dst)[kCGImagePropertyOrientation] as? Int, 6)
        XCTAssertEqual(try props(dst)[kCGImagePropertyProfileName] as? String, try props(src)[kCGImagePropertyProfileName] as? String)
    }

    func testTIFFLosesLocationAndDeviceOnEveryPage() throws {
        let src = try photo("스캔.tiff", type: "public.tiff", pages: 2)
        XCTAssertEqual(Privacy.inspect(src).map(\.kind), [.photoLocation, .photoDevice])
        let dst = dir.appendingPathComponent("out.tiff").path
        try Privacy.strip(src, to: dst)
        try assertClean(dst)
        XCTAssertEqual(CGImageSourceGetCount(try source(dst)), 2)
        for page in 0..<2 {
            let p = try props(dst, page: page)
            XCTAssertNil(p[kCGImagePropertyGPSDictionary])
            XCTAssertEqual(p[kCGImagePropertyOrientation] as? Int, 6)
            let tiff = try XCTUnwrap(p[kCGImagePropertyTIFFDictionary] as? [CFString: Any])
            XCTAssertNil(tiff[kCGImagePropertyTIFFMake])
            XCTAssertEqual(tiff[kCGImagePropertyTIFFCompression] as? Int, 5, "다시 압축하지 않는다")
            let exif = try XCTUnwrap(p[kCGImagePropertyExifDictionary] as? [CFString: Any])
            XCTAssertEqual(exif[kCGImagePropertyExifFNumber] as? Double, 2.8, "촬영 값은 남긴다")
            XCTAssertEqual(try pixels(dst, page: page), try pixels(src, page: page))
        }
    }

    func testJPEGAndHEICStayClean() throws {
        for (name, type) in [("a.jpg", "public.jpeg"), ("b.heic", "public.heic")] {
            let src = try photo(name, type: type)
            let dst = dir.appendingPathComponent("out-" + name).path
            try Privacy.strip(src, to: dst)
            try assertClean(dst)
            XCTAssertEqual(try pixels(dst), try pixels(src), name)
            XCTAssertEqual(try props(dst)[kCGImagePropertyOrientation] as? Int, 6, name)
        }
    }

    /// 지우지 못했는데 지웠다고 하지 않는다
    func testLeftoverInformationIsAnError() throws {
        let dirty = try photo("그대로.jpg", type: "public.jpeg")
        XCTAssertThrowsError(try Privacy.confirmClean(dirty, name: "그대로.jpg"))
        let clean = dir.appendingPathComponent("clean.jpg").path
        try Privacy.strip(dirty, to: clean)
        XCTAssertNoThrow(try Privacy.confirmClean(clean, name: "clean.jpg"))
    }

    // MARK: 직접 쓴 TIFF (ImageIO가 만들지 않는 모양)

    /// 1×1 흑백 TIFF. 큰 끝(MM)이고, 제조사와 설명이 같은 글자 자리를 함께 쓴다.
    private func handmadeTIFF() -> Data {
        var d = Data([0x4D, 0x4D, 0, 42, 0, 0, 0, 8])
        func be16(_ v: Int) -> [UInt8] { [UInt8(v >> 8 & 255), UInt8(v & 255)] }
        func be32(_ v: Int) -> [UInt8] { be16(v >> 16) + be16(v & 0xFFFF) }
        func short(_ tag: Int, _ v: Int) -> [UInt8] { be16(tag) + be16(3) + be32(1) + be16(v) + [0, 0] }
        func long(_ tag: Int, _ v: Int) -> [UInt8] { be16(tag) + be16(4) + be32(1) + be32(v) }
        func text(_ tag: Int, _ count: Int, at offset: Int) -> [UInt8] { be16(tag) + be16(2) + be32(count) + be32(offset) }
        let entries = 11
        let after = 8 + 2 + entries * 12 + 4 // 글자들이 시작하는 자리
        d.append(contentsOf: be16(entries))
        d.append(contentsOf: short(256, 1) + short(257, 1) + short(258, 8) + short(259, 1) + short(262, 1))
        d.append(contentsOf: text(270, 8, at: after) + text(271, 8, at: after) + text(272, 10, at: after + 8))
        d.append(contentsOf: long(273, after + 18) + short(277, 1) + long(279, 1))
        d.append(contentsOf: be32(0))
        d.append(contentsOf: Array("Shared!\0".utf8) + Array("Qamera R5\0".utf8) + [0x80])
        return d
    }

    func testTIFFKeepsValuesSharedWithARemovedTag() throws {
        let src = dir.appendingPathComponent("손.tif")
        try handmadeTIFF().write(to: src)
        XCTAssertEqual(Privacy.inspect(src.path).map(\.kind), [.photoDevice])
        let dst = dir.appendingPathComponent("out.tif").path
        try Privacy.strip(src.path, to: dst)
        try assertClean(dst)
        let tiff = try XCTUnwrap(props(dst)[kCGImagePropertyTIFFDictionary] as? [CFString: Any])
        XCTAssertEqual(tiff[kCGImagePropertyTIFFImageDescription] as? String, "Shared!")
        XCTAssertEqual(try pixels(dst), try pixels(src.path))
    }

    /// 깨진 파일을 받아도 앱이 꺼지지 않고 오류로 끝난다
    func testDamagedFilesDoNotCrash() throws {
        let png = try Data(contentsOf: URL(fileURLWithPath: photo("p.png", type: "public.png")))
        let tiff = try Data(contentsOf: URL(fileURLWithPath: photo("t.tiff", type: "public.tiff")))
        for seed in 0..<3000 {
            for original in [png, tiff, handmadeTIFF()] {
                var broken = [UInt8](original)
                var x = UInt64(seed &* 2_654_435_761 &+ 1)
                for _ in 0..<(1 + seed % 6) {
                    x = x &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                    broken[Int(x >> 33) % broken.count] = UInt8(truncatingIfNeeded: x >> 24)
                }
                if seed % 5 == 0 { broken.removeLast(Int(x >> 40) % broken.count) }
                _ = try? PhotoScrub.png(Data(broken), orientation: 6)
                _ = try? PhotoScrub.tiff(Data(broken))
            }
        }
    }
}
