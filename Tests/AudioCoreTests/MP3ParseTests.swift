import XCTest
@testable import AudioCore

final class MP3ParseTests: XCTestCase {
    func testParsesPlainCBR() throws {
        let info = try MP3.parse(Fixture.mp3(frames: 100))
        XCTAssertEqual(info.frames.count, 100)
        XCTAssertEqual([info.sampleRate, info.channels, info.samplesPerFrame], [44100, 2, 1152])
        XCTAssertEqual(info.duration, 100 * 1152 / 44100.0, accuracy: 1e-9)
        XCTAssertNil(info.id3v2)
        XCTAssertNil(info.id3v1)
        XCTAssertNil(info.headerFrame)
    }

    /// 큰 ID3v2(푸터 포함)와 ID3v1, Info 머리 프레임을 건너뛰고 오디오 프레임만 센다
    func testSkipsTagsAndHeaderFrame() throws {
        let head = Fixture.id3v2(bodySize: 5000, footer: true) + Fixture.headerFrame("Info", frames: 100, bytes: 101 * 417)
        let data = Fixture.mp3(frames: 100, head: head, tail: Fixture.id3v1)
        let info = try MP3.parse(data)
        XCTAssertEqual(info.frames.count, 100)
        XCTAssertEqual(info.id3v2, 0..<5020)
        XCTAssertEqual(info.id3v1, (data.count - 128)..<data.count)
        XCTAssertEqual(info.headerFrame, .info)
        XCTAssertEqual(info.frames.first?.lowerBound, 5020 + 417)
    }

    func testVBRIHeaderFrameIsDropped() throws {
        let info = try MP3.parse(Fixture.mp3(frames: 10, head: Fixture.headerFrame("VBRI", frames: 10, bytes: 0)))
        XCTAssertEqual(info.headerFrame, .vbri)
        XCTAssertEqual(info.frames.count, 10)
    }

    /// 프레임 사이 쓰레기 바이트를 넘어 다음 프레임을 다시 찾는다
    func testResyncsOverJunk() throws {
        let junk = Data((0..<37).map { UInt8($0 % 200) }) // 0xFF 없음
        let info = try MP3.parse(Fixture.mp3(frames: 10) + junk + Fixture.mp3(frames: 10))
        XCTAssertEqual(info.frames.count, 20)
    }

    /// 내려받다 만 파일: 끝이 잘린 마지막 프레임은 버린다
    func testDropsTruncatedLastFrame() throws {
        let info = try MP3.parse(Fixture.mp3(frames: 10) + Fixture.frame().prefix(200))
        XCTAssertEqual(info.frames.count, 10)
    }

    func testMPEG2Mono() throws {
        let info = try MP3.parse(Data((0..<20).flatMap { _ in Fixture.mpeg2Mono64k() }))
        XCTAssertEqual([info.sampleRate, info.channels, info.samplesPerFrame, info.frames.count], [22050, 1, 576, 20])
        XCTAssertEqual(info.frames[1].lowerBound, 208)
    }

    func testVBRBitratesAreRecorded() throws {
        let info = try MP3.parse(Fixture.mp3(frames: 4, bitrates: [9, 11, 9, 11]))
        XCTAssertEqual(info.bitrateIndexes, [9, 11, 9, 11])
    }

    func testRejectsNonMP3() {
        XCTAssertThrowsError(try MP3.parse(Data(repeating: 0x41, count: 4000))) {
            XCTAssertEqual($0 as? AudioError, .unreadableMP3)
        }
    }

    func testRejectsLayerIIAndFreeFormat() {
        let layer2 = Data((0..<10).flatMap { _ in [0xFF, 0xFD, 0x90, 0x00] + [UInt8](repeating: 0, count: 413) })
        let free = Data((0..<10).flatMap { _ in [0xFF, 0xFB, 0x00, 0x00] + [UInt8](repeating: 0, count: 413) })
        for data in [layer2, free] {
            XCTAssertThrowsError(try MP3.parse(data)) { XCTAssertEqual($0 as? AudioError, .unreadableMP3) }
        }
    }
}
