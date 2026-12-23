import AVFoundation
import XCTest
@testable import ZipCore

/// 영상의 촬영 위치를 형식마다 찾고, 지운 사본에 남지 않는지
final class VideoPrivacyTests: XCTestCase {
    private static let place = "+37.5000+127.0000/"
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("VideoPrivacyTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    /// 두 장짜리 짧은 영상
    private func video(_ name: String, type: AVFileType, metadata: [AVMetadataItem] = [],
                       trackMetadata: [AVMetadataItem] = []) async throws -> String {
        let url = dir.appendingPathComponent(name)
        let writer = try AVAssetWriter(outputURL: url, fileType: type)
        writer.metadata = metadata
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64,
        ])
        input.metadata = trackMetadata
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<2 {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &buffer)
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            XCTAssertTrue(adaptor.append(try XCTUnwrap(buffer), withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        return url.path
    }

    private func item(_ identifier: AVMetadataIdentifier) -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = identifier
        item.value = Self.place as NSString
        return item
    }

    /// 안드로이드 휴대폰처럼 moov/udta/©xyz에 위치를 넣는다
    private func addAndroidLocation(_ path: String) throws {
        var d = try Data(contentsOf: URL(fileURLWithPath: path))
        func be32(_ v: Int) -> Data { Data([UInt8(v >> 24 & 255), UInt8(v >> 16 & 255), UInt8(v >> 8 & 255), UInt8(v & 255)]) }
        let text = Data([0, UInt8(Self.place.utf8.count), 0x15, 0xC7]) + Data(Self.place.utf8)
        let xyz = be32(8 + text.count) + Data([0xA9, 0x78, 0x79, 0x7A]) + text
        let udta = be32(8 + xyz.count) + Data("udta".utf8) + xyz
        // moov가 파일 맨 끝에 있어야 뒤에 덧붙여도 다른 위치가 밀리지 않는다
        var at = 0
        while at < d.count {
            var size = d[at..<at + 4].reduce(0) { $0 << 8 | Int($1) }
            if size == 1 { size = d[at + 8..<at + 16].reduce(0) { $0 << 8 | Int($1) } } // 64비트 크기
            guard size >= 8 else { return XCTFail("상자 크기가 이상하다") }
            if d[at + 4..<at + 8] == Data("moov".utf8) {
                XCTAssertEqual(at + size, d.count)
                d.replaceSubrange(at..<at + 4, with: be32(size + udta.count))
                d.append(udta)
                return try d.write(to: URL(fileURLWithPath: path))
            }
            at += size
        }
        XCTFail("moov가 없다")
    }

    private func assertFoundAndRemoved(_ path: String, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(Privacy.inspect(path).map(\.kind), [.videoLocation], file: file, line: line)
        let dst = dir.appendingPathComponent("out." + (path as NSString).pathExtension).path
        try Privacy.strip(path, to: dst)
        XCTAssertEqual(Privacy.inspect(dst).map(\.kind), [], file: file, line: line)
        let raw = try Data(contentsOf: URL(fileURLWithPath: dst))
        XCTAssertNil(raw.range(of: Data("+37.5".utf8)), file: file, line: line)
        XCTAssertNil(raw.range(of: Data("loci".utf8)), file: file, line: line)
    }

    func testMOVLocation() async throws {
        try assertFoundAndRemoved(try await video("아이폰.mov", type: .mov, metadata: [item(.quickTimeMetadataLocationISO6709)]))
    }

    func testMP4Location() async throws {
        try assertFoundAndRemoved(try await video("영상.mp4", type: .mp4, metadata: [item(.identifier3GPUserDataLocation)]))
    }

    func testM4VLocation() async throws {
        try assertFoundAndRemoved(try await video("영상.m4v", type: .m4v, metadata: [item(.identifier3GPUserDataLocation)]))
    }

    func testAndroidLocation() async throws {
        let path = try await video("VID_android.mp4", type: .mp4)
        try addAndroidLocation(path)
        try assertFoundAndRemoved(path)
    }

    func testLocationWrittenOnTheTrack() async throws {
        try assertFoundAndRemoved(try await video("트랙.mov", type: .mov, trackMetadata: [item(.quickTimeMetadataLocationISO6709)]))
    }

    func testVideoWithoutLocationIsNotReported() async throws {
        let title = AVMutableMetadataItem()
        title.identifier = .commonIdentifierTitle
        title.value = "location" as NSString
        let path = try await video("제목만.mp4", type: .mp4, metadata: [title])
        XCTAssertEqual(Privacy.inspect(path).map(\.kind), [])
    }
}
