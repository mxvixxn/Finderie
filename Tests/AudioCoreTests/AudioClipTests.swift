import XCTest
import ZipCore
@testable import AudioCore

final class AudioClipTests: XCTestCase {
    private var dir: URL!
    private let fd = 1152 / 44100.0

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("AudioClipTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func testOpenMP3AndWAV() throws {
        let mp3 = try AudioClip.open(Fixture.write(Fixture.mp3(frames: 100), "a.MP3", in: dir))
        XCTAssertEqual(mp3.format, .mp3)
        XCTAssertEqual(mp3.duration, 100 * fd, accuracy: 1e-9)
        XCTAssertEqual(mp3.fileSize, 41700)
        let wav = try AudioClip.open(Fixture.write(Fixture.wav(frames: 44100), "b.wav", in: dir))
        XCTAssertEqual(wav.format, .wav)
        XCTAssertEqual(wav.duration, 1.0, accuracy: 1e-9)
    }

    func testOpenRejects() {
        let m4a = Fixture.write(Data(count: 10), "c.m4a", in: dir)
        let broken = Fixture.write(Data(repeating: 0x41, count: 4000), "d.mp3", in: dir)
        XCTAssertThrowsError(try AudioClip.open(m4a)) { XCTAssertEqual($0 as? AudioError, .notAudio) }
        XCTAssertThrowsError(try AudioClip.open(broken)) { XCTAssertEqual($0 as? AudioError, .unreadableMP3) }
    }

    /// mp3로 저장하면 프레임 경계, wav로 저장하면 샘플 경계
    func testSnapping() throws {
        let clip = try AudioClip.open(Fixture.write(Fixture.mp3(frames: 100), "a.mp3", in: dir))
        XCTAssertEqual(clip.snapped(0.04...1.0, to: .mp3), (2 * fd)...(38 * fd))
        XCTAssertEqual(clip.snapped(0.04...1.0, to: .wav), (1764 / 44100.0)...1.0)
    }

    func testOutputSizes() throws {
        let mp3 = try AudioClip.open(Fixture.write(Fixture.mp3(frames: 100), "a.mp3", in: dir))
        let info = try MP3.parse(Data(contentsOf: mp3.url))
        XCTAssertEqual(mp3.outputSize(0.04...1.0, as: .mp3), UInt64(MP3.cutSize(info, frames: 2..<38)))
        XCTAssertEqual(mp3.outputSize(0...1.0, as: .wav), 44 + 44100 * 2 * 2)
        let wav = try AudioClip.open(Fixture.write(Fixture.wav(frames: 44100), "b.wav", in: dir))
        XCTAssertEqual(wav.outputSize(0.5...1.0, as: .wav), UInt64(44 + 22050 * 4))
    }

    func testIsWhole() throws {
        let clip = try AudioClip.open(Fixture.write(Fixture.mp3(frames: 100), "a.mp3", in: dir))
        XCTAssertTrue(clip.isWhole(0...clip.duration, as: .mp3))
        XCTAssertTrue(clip.isWhole(0.01...(clip.duration - 0.01), as: .mp3)) // 프레임 경계로 맞추면 전체
        XCTAssertFalse(clip.isWhole(0...(clip.duration - 0.1), as: .mp3))
    }

    func testOutputURLNaming() throws {
        let src = dir.appendingPathComponent("회의 녹음.mp3")
        XCTAssertEqual(AudioClip.outputURL(for: src, cut: true, as: .mp3).lastPathComponent, "회의 녹음 (자름).mp3")
        XCTAssertEqual(AudioClip.outputURL(for: src, cut: false, as: .wav).lastPathComponent, "회의 녹음.wav")
        try Data().write(to: dir.appendingPathComponent("회의 녹음 (자름).mp3"))
        XCTAssertEqual(AudioClip.outputURL(for: src, cut: true, as: .mp3).lastPathComponent, "회의 녹음 (자름) 2.mp3")
    }

    func testSaveMP3CutLeavesOriginal() throws {
        let data = Fixture.mp3(frames: 100, head: Fixture.id3v2(bodySize: 50), tail: Fixture.id3v1)
        let src = Fixture.write(data, "곡.mp3", in: dir)
        let clip = try AudioClip.open(src)
        let out = try clip.save(0.04...1.0, as: .mp3, progress: { _ in }, cancel: CancelToken())
        XCTAssertEqual(out.lastPathComponent, "곡 (자름).mp3")
        XCTAssertEqual(try Data(contentsOf: out), MP3.cut(data, try MP3.parse(data), frames: 2..<38))
        XCTAssertEqual(try Data(contentsOf: src), data)
    }

    func testSaveMP3ToWAV() throws {
        let clip = try AudioClip.open(Fixture.write(Fixture.mp3(frames: 100), "a.mp3", in: dir))
        let out = try clip.save(0...1.0, as: .wav, progress: { _ in }, cancel: CancelToken())
        let bytes = try Data(contentsOf: out)
        let info = try WAV.parse(bytes)
        XCTAssertEqual([info.channels, info.sampleRate, info.frameCount], [2, 44100, 44100])
        XCTAssertEqual(UInt64(bytes.count), clip.outputSize(0...1.0, as: .wav))
        XCTAssertTrue(bytes[info.dataRange].allSatisfy { $0 == 0 })
    }

    func testSaveWAVCut() throws {
        let clip = try AudioClip.open(Fixture.write(Fixture.wav(frames: 44100), "b.wav", in: dir))
        let out = try clip.save(0.5...1.0, as: .wav, progress: { _ in }, cancel: CancelToken())
        XCTAssertEqual(try WAV.parse(Data(contentsOf: out)).frameCount, 22050)
        XCTAssertEqual(out.lastPathComponent, "b (자름).wav")
    }

    func testCancelledSaveLeavesNoFile() throws {
        let clip = try AudioClip.open(Fixture.write(Fixture.mp3(frames: 100), "a.mp3", in: dir))
        let token = CancelToken()
        token.cancel()
        XCTAssertThrowsError(try clip.save(0...1.0, as: .wav, progress: { _ in }, cancel: token))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("a (자름).wav").path))
    }

    /// Xing 프레임 수가 실제보다 많은 mp3(내려받다 만 파일, 엉성하게 자른 파일)도 열리고, 파형과 wav 저장이 된다
    func testStaleXingCountStillOpens() throws {
        let data = Fixture.mp3(frames: 500, head: Fixture.headerFrame("Info", frames: 1000, bytes: 1001 * 417))
        let url = Fixture.write(data, "half.mp3", in: dir)
        let clip = try AudioClip.open(url)
        XCTAssertEqual(clip.duration, 500 * fd, accuracy: 1e-9)
        XCTAssertEqual(clip.sampleCount, 500 * 1152)
        XCTAssertTrue(clip.isWhole(0...clip.duration, as: .wav))
        let peaks = try Waveform.peaks(url, buckets: 100, frames: clip.sampleCount, cancel: CancelToken())
        XCTAssertEqual(peaks.count, 100)
        let out = try clip.save(0...1.0, as: .wav, progress: { _ in }, cancel: CancelToken())
        XCTAssertEqual(try WAV.parse(Data(contentsOf: out)).frameCount, 44100)
    }

    func testPeaks() throws {
        let samples = [Int16](repeating: 0, count: 5000) + [Int16](repeating: 16384, count: 5000)
        let url = Fixture.write(Fixture.wavPCM16(sampleRate: 8000, samples: samples), "p.wav", in: dir)
        let peaks = try Waveform.peaks(url, buckets: 10, cancel: CancelToken())
        XCTAssertEqual(peaks.count, 10)
        XCTAssertEqual(peaks[0..<5].max()!, 0, accuracy: 0.001)
        XCTAssertEqual(peaks[5..<10].min()!, 0.5, accuracy: 0.01)
    }
}
