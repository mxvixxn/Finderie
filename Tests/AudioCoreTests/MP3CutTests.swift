import AVFoundation
import XCTest
@testable import AudioCore

final class MP3CutTests: XCTestCase {
    func testFrameRangeRoundsToNearestBoundary() throws {
        let info = try MP3.parse(Fixture.mp3(frames: 100))
        XCTAssertEqual(MP3.frames(info, start: 0.04, end: 1.0), 2..<38)
    }

    func testFrameRangeClampsAndKeepsOneFrame() throws {
        let info = try MP3.parse(Fixture.mp3(frames: 100))
        XCTAssertEqual(MP3.frames(info, start: -1, end: 999), 0..<100)
        XCTAssertEqual(MP3.frames(info, start: 0.5, end: 0.5), 19..<20)
    }

    /// 곡 정보(ID3v2 · ID3v1)는 그대로, 고른 프레임만 남는다
    func testCutKeepsTagsAndFrames() throws {
        let tag2 = Fixture.id3v2(bodySize: 100)
        let data = Fixture.mp3(frames: 100, head: tag2, tail: Fixture.id3v1)
        let info = try MP3.parse(data)
        let out = MP3.cut(data, info, frames: 10..<20)
        XCTAssertEqual(out, tag2 + data[info.frames[10].lowerBound..<info.frames[19].upperBound] + Fixture.id3v1)
        XCTAssertEqual(MP3.cutSize(info, frames: 10..<20), out.count)
        let back = try MP3.parse(out)
        XCTAssertEqual(back.frames.count, 10)
        XCTAssertNil(back.headerFrame)
    }

    /// 원본의 Info 머리 프레임은 새 프레임 수 · 바이트 수로 다시 쓴다
    func testCutRewritesInfoHeader() throws {
        let data = Fixture.mp3(frames: 100, head: Fixture.headerFrame("Info", frames: 100, bytes: 101 * 417))
        let info = try MP3.parse(data)
        let out = MP3.cut(data, info, frames: 10..<30)
        let back = try MP3.parse(out)
        XCTAssertEqual(back.headerFrame, .info)
        XCTAssertEqual(back.frames.count, 20)
        XCTAssertEqual(String(decoding: out[36..<40], as: UTF8.self), "Info")
        XCTAssertEqual(out.uint32BE(at: 44), 20) // 프레임 수
        XCTAssertEqual(Int(out.uint32BE(at: 48)), back.frames[0].lowerBound + 20 * 417) // 머리 프레임 포함 바이트 수
        XCTAssertEqual(MP3.cutSize(info, frames: 10..<30), out.count)
    }

    /// 비트레이트가 섞인(VBR) 구간은 "Xing" 태그로 쓴다
    func testVBRSourceGetsXingTag() throws {
        let data = Fixture.mp3(frames: 40, bitrates: (0..<40).map { $0 % 2 == 0 ? 9 : 11 },
                               head: Fixture.headerFrame("Xing", frames: 40, bytes: 0))
        let info = try MP3.parse(data)
        let out = MP3.cut(data, info, frames: 5..<25)
        XCTAssertEqual(String(decoding: out[36..<40], as: UTF8.self), "Xing")
        XCTAssertEqual(MP3.cutSize(info, frames: 5..<25), out.count)
    }

    func testVBRIBecomesXing() throws {
        let data = Fixture.mp3(frames: 20, bitrates: (0..<20).map { $0 % 2 == 0 ? 9 : 11 },
                               head: Fixture.headerFrame("VBRI", frames: 20, bytes: 0))
        let out = MP3.cut(data, try MP3.parse(data), frames: 0..<20)
        XCTAssertEqual(try MP3.parse(out).headerFrame, .xing)
        XCTAssertNil(out.range(of: Data("VBRI".utf8)))
    }

    /// 자른 파일을 macOS가 제대로 읽는다 (길이 = 남긴 프레임 × 1152 샘플)
    func testCutDecodesWithAVAudioFile() throws {
        let data = Fixture.mp3(frames: 100, head: Fixture.headerFrame("Info", frames: 100, bytes: 101 * 417))
        let out = MP3.cut(data, try MP3.parse(data), frames: 10..<30)
        let url = Fixture.write(out, "cut-\(UUID().uuidString).mp3", in: FileManager.default.temporaryDirectory)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(try AVAudioFile(forReading: url).length, 20 * 1152)
    }
}
