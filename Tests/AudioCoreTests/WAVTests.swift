import AVFoundation
import XCTest
import ZipCore
@testable import AudioCore

final class WAVTests: XCTestCase {
    func testParsesPCM16() throws {
        let info = try WAV.parse(Fixture.wav(frames: 1000))
        XCTAssertEqual([info.channels, info.sampleRate, info.blockAlign, info.frameCount], [2, 44100, 4, 1000])
        XCTAssertEqual(info.dataRange.lowerBound, 44)
    }

    /// 24비트 EXTENSIBLE, 앞에 홀수 길이 덩어리, 뒤에 LIST
    func testParsesExtensible24WithOddChunks() throws {
        let info = try WAV.parse(Fixture.wav(bits: 24, frames: 1001, extensible: true, oddChunkBefore: true, listAfter: true))
        XCTAssertEqual([info.blockAlign, info.frameCount], [6, 1001])
    }

    func testRejectsADPCMAndNonRIFF() {
        for data in [Fixture.wav(frames: 10, formatTag: 0x0011), Data("hello".utf8)] {
            XCTAssertThrowsError(try WAV.parse(data)) { XCTAssertEqual($0 as? AudioError, .unsupportedWAV) }
        }
    }

    func testWriteIsBitExact() throws {
        let data = Fixture.wav(frames: 1000)
        let info = try WAV.parse(data)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try WAV.write(data, info, frames: 100..<400, to: url, progress: { _ in }, cancel: CancelToken())
        let out = try Data(contentsOf: url)
        let back = try WAV.parse(out)
        XCTAssertEqual(back.format, info.format)
        XCTAssertEqual(back.frameCount, 300)
        XCTAssertEqual(out[back.dataRange], data[(44 + 400)..<(44 + 1600)])
        XCTAssertEqual(out.count, WAV.fileSize(formatLength: 16, dataLength: 1200))
        XCTAssertEqual(try AVAudioFile(forReading: url).length, 300)
    }

    func testFileSizePadsOddData() {
        XCTAssertEqual(WAV.fileSize(formatLength: 16, dataLength: 3), 48)
    }

    /// 스트리밍 기록기가 data 길이를 0xFFFFFFFF로 남긴 파일도 읽는다
    func testDataLengthBeyondFileIsClamped() throws {
        var data = Fixture.wav(frames: 100)
        data.replaceSubrange(40..<44, with: [0xFF, 0xFF, 0xFF, 0xFF])
        XCTAssertEqual(try WAV.parse(data).frameCount, 100)
    }
}
