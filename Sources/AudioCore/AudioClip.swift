import AVFoundation
import Foundation
import ZipCore

/// 소리 파일 형식
public enum AudioFormat: String, Sendable, CaseIterable, Identifiable {
    case mp3, wav

    public var id: String { rawValue }
    public var title: String { rawValue.uppercased() }
}

/// 연 소리 파일 하나. 구간을 고르면 저장될 크기를 알려 주고, 새 파일로 저장한다.
/// 원본은 읽기만 한다 (데이터는 메모리에 올리지 않고 파일을 그대로 비춰 읽는다).
public struct AudioClip: Sendable {
    enum Source: Sendable {
        /// pcmLength: macOS가 풀어 주는 샘플 수 (mp3 → wav의 끝을 여기에 맞춘다)
        case mp3(MP3Info, pcmLength: Int)
        case wav(WAVInfo)
    }

    public let url: URL
    /// 원본 형식
    public let format: AudioFormat
    /// mp3는 프레임 표 기준, wav는 샘플 수 기준
    public let duration: Double
    public let fileSize: UInt64
    public let sampleRate: Int
    public let channels: Int
    let source: Source

    /// 확장자(mp3 · wav · wave, 대소문자 무시)로 형식을 가른다
    public static func open(_ url: URL) throws -> AudioClip {
        switch url.pathExtension.lowercased() {
        case "mp3":
            let data = try map(url)
            let info = try MP3.parse(data)
            let pcmLength: Int
            do {
                // macOS는 Xing 머리의 프레임 수를 믿는다. 실제보다 많게 적힌 파일(내려받다 만 파일 등)이 있어서
                // 프레임 표로 센 샘플 수를 넘지 않게 한다 — 파형 · 손잡이 · wav 저장이 같은 길이를 쓴다.
                pcmLength = min(Int(try AVAudioFile(forReading: url).length), info.frames.count * info.samplesPerFrame)
            } catch {
                throw AudioError.unreadableMP3
            }
            return AudioClip(url: url, format: .mp3, duration: info.duration, fileSize: UInt64(data.count),
                             sampleRate: info.sampleRate, channels: info.channels, source: .mp3(info, pcmLength: pcmLength))
        case "wav", "wave":
            let data = try map(url)
            let info = try WAV.parse(data)
            return AudioClip(url: url, format: .wav, duration: info.duration, fileSize: UInt64(data.count),
                             sampleRate: info.sampleRate, channels: info.channels, source: .wav(info))
        default:
            throw AudioError.notAudio
        }
    }

    /// wav 원본은 언제나 wav로 저장한다 (mp3를 만들 인코더가 없다)
    private func effective(_ output: AudioFormat) -> AudioFormat {
        format == .wav ? .wav : output
    }

    /// 샘플 단위 저장(wav 출력)에서 쓸 수 있는 전체 샘플 수
    private var sampleTotal: Int {
        switch source {
        case .mp3(_, let pcmLength): return pcmLength
        case .wav(let info): return info.frameCount
        }
    }

    /// 샘플 수 (파형과 wav 저장의 기준)
    public var sampleCount: Int { sampleTotal }

    /// 구간을 0…duration 안으로
    private func clamped(_ range: ClosedRange<Double>) -> ClosedRange<Double> {
        let lo = min(max(range.lowerBound, 0), duration)
        return lo...max(lo, min(range.upperBound, duration))
    }

    /// wav로 저장할 샘플 번호 구간
    private func sampleRange(_ range: ClosedRange<Double>) -> Range<Int> {
        let r = clamped(range)
        let sr = Double(sampleRate)
        let lo = min(max(Int((r.lowerBound * sr).rounded()), 0), sampleTotal)
        let hi = min(max(Int((r.upperBound * sr).rounded()), lo), sampleTotal)
        return lo..<hi
    }

    /// 저장할 때 실제로 쓰일 구간 (mp3 → mp3는 프레임 경계, 그 밖은 1/sampleRate 경계)
    public func snapped(_ range: ClosedRange<Double>, to output: AudioFormat) -> ClosedRange<Double> {
        switch (source, effective(output)) {
        case (.mp3(let info, _), .mp3):
            let r = clamped(range)
            let f = MP3.frames(info, start: r.lowerBound, end: r.upperBound)
            return (Double(f.lowerBound) * info.frameDuration)...(Double(f.upperBound) * info.frameDuration)
        default:
            let s = sampleRange(range)
            let sr = Double(sampleRate)
            return (Double(s.lowerBound) / sr)...(Double(s.upperBound) / sr)
        }
    }

    /// 저장될 파일의 바이트 수 그대로 (어림이 아니다)
    public func outputSize(_ range: ClosedRange<Double>, as output: AudioFormat) -> UInt64 {
        switch (source, effective(output)) {
        case (.mp3(let info, _), .mp3):
            let r = clamped(range)
            return UInt64(MP3.cutSize(info, frames: MP3.frames(info, start: r.lowerBound, end: r.upperBound)))
        case (.mp3, .wav):
            return UInt64(WAV.fileSize(formatLength: 16, dataLength: sampleRange(range).count * channels * 2))
        case (.wav(let info), _):
            return UInt64(WAV.fileSize(formatLength: info.format.count, dataLength: sampleRange(range).count * info.blockAlign))
        }
    }

    /// 저장 경계로 맞추면 파일 전체인지 (그러면 자른 게 아니다)
    public func isWhole(_ range: ClosedRange<Double>, as output: AudioFormat) -> Bool {
        switch (source, effective(output)) {
        case (.mp3(let info, _), .mp3):
            let r = clamped(range)
            return MP3.frames(info, start: r.lowerBound, end: r.upperBound) == 0..<info.frames.count
        default:
            return sampleRange(range) == 0..<sampleTotal
        }
    }

    /// 원본 옆에 새 파일을 만들고 그 주소를 돌려준다. 실패하거나 멈추면 만들던 파일을 지운다.
    public func save(_ range: ClosedRange<Double>, as output: AudioFormat,
                     progress: @escaping @Sendable (Double) -> Void, cancel: CancelToken) throws -> URL {
        let output = effective(output)
        let dst = Self.outputURL(for: url, cut: !isWhole(range, as: output), as: output)
        switch (source, output) {
        case (.mp3(let info, _), .mp3):
            if cancel.isCancelled { throw ZipError.cancelled }
            let r = clamped(range)
            let out = MP3.cut(try Self.map(url), info, frames: MP3.frames(info, start: r.lowerBound, end: r.upperBound))
            do {
                try out.write(to: dst, options: .withoutOverwriting)
            } catch {
                try? FileManager.default.removeItem(at: dst)
                throw error
            }
            progress(1)
        case (.mp3, .wav):
            try decodeToWAV(sampleRange(range), to: dst, progress: progress, cancel: cancel)
        case (.wav(let info), _):
            try WAV.write(try Self.map(url), info, frames: sampleRange(range), to: dst, progress: progress, cancel: cancel)
        }
        return dst
    }

    /// mp3를 풀어서 16비트 PCM wav로 쓴다. 머리는 직접 쓴다
    /// (Core Audio의 wav 기록기는 FLLR 덩어리를 붙여서 크기가 계산과 달라진다).
    private func decodeToWAV(_ samples: Range<Int>, to dst: URL,
                             progress: (Double) -> Void, cancel: CancelToken) throws {
        let file = try AVAudioFile(forReading: url)
        let fileChannels = Int(file.processingFormat.channelCount)
        let count = samples.count
        guard FileManager.default.createFile(atPath: dst.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: dst.path])
        }
        do {
            let handle = try FileHandle(forWritingTo: dst)
            defer { try? handle.close() }
            try handle.write(contentsOf: WAV.header(format: WAV.pcm16Format(channels: channels, sampleRate: sampleRate),
                                                    dataLength: count * channels * 2))
            let chunk: AVAudioFrameCount = 65536
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: chunk),
                  let source = buffer.floatChannelData else { throw AudioError.unreadableMP3 }
            file.framePosition = AVAudioFramePosition(samples.lowerBound)
            var written = 0
            while written < count {
                if cancel.isCancelled { throw ZipError.cancelled }
                do {
                    try file.read(into: buffer, frameCount: AVAudioFrameCount(min(Int(chunk), count - written)))
                } catch where written > 0 {
                    break // 파일이 생각보다 일찍 끝남 — 남은 자리는 아래에서 무음으로 채운다
                }
                let got = Int(buffer.frameLength)
                if got == 0 { break }
                var out = Data(count: got * channels * 2)
                out.withUnsafeMutableBytes { raw in
                    let pcm = raw.bindMemory(to: Int16.self)
                    for i in 0..<got {
                        for c in 0..<channels {
                            let x = source[min(c, fileChannels - 1)][i]
                            pcm[i * channels + c] = Int16((max(-1, min(1, x)) * 32767).rounded()).littleEndian
                        }
                    }
                }
                try handle.write(contentsOf: out)
                written += got
                progress(Double(written) / Double(count))
            }
            // 디코더가 덜 주면 남은 자리를 무음으로 채워 머리에 적은 길이와 맞춘다
            if written < count { try handle.write(contentsOf: Data(count: (count - written) * channels * 2)) }
        } catch {
            try? FileManager.default.removeItem(at: dst)
            throw error
        }
    }

    /// 잘랐으면 "<이름> (자름).<확장자>", 형식만 바꿨으면 "<이름>.wav". 같은 이름이 있으면 " 2", " 3" …
    public static func outputURL(for source: URL, cut: Bool, as output: AudioFormat) -> URL {
        let dir = source.deletingLastPathComponent()
        let base = source.deletingPathExtension().lastPathComponent
        let name = cut ? "\(base) (자름)" : base
        var candidate = dir.appendingPathComponent("\(name).\(output.rawValue)")
        var n = 2
        while POSIX.inode(candidate.path) != nil {
            candidate = dir.appendingPathComponent("\(name) \(n).\(output.rawValue)")
            n += 1
        }
        return candidate
    }

    private static func map(_ url: URL) throws -> Data {
        try Data(contentsOf: url, options: .alwaysMapped)
    }
}
