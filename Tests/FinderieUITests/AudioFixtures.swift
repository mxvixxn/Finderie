import AudioCore
import Foundation

/// 화면 상태 테스트용 소리 파일
enum AudioFixture {
    /// 모노 16비트 wav (조용하지 않은 사인파)
    static func wav(seconds: Double, sampleRate: Int = 8000) -> Data {
        let count = Int((seconds * Double(sampleRate)).rounded())
        var pcm = Data(capacity: count * 2)
        for i in 0..<count {
            let v = UInt16(bitPattern: Int16(8000 * sin(Double(i) * 0.05)))
            pcm.append(UInt8(v & 0xFF))
            pcm.append(UInt8(v >> 8))
        }
        return WAV.header(format: WAV.pcm16Format(channels: 1, sampleRate: sampleRate), dataLength: pcm.count) + pcm
    }

    /// MPEG-1 128kbps 44.1kHz 스테레오 무음 프레임 N개 (프레임 하나 1152샘플)
    static func mp3(frames: Int) -> Data {
        var data = Data()
        for _ in 0..<frames { data += Data([0xFF, 0xFB, 0x90, 0x00]) + Data(count: 413) }
        return data
    }

    static func write(_ data: Data, _ name: String, in dir: URL) -> URL {
        let url = dir.appendingPathComponent(name)
        try! data.write(to: url)
        return url
    }
}
