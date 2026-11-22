import Accelerate
import AVFoundation
import ZipCore

/// 파형 그림에 쓸 칸별 크기
public enum Waveform {
    /// buckets칸마다 모든 채널의 최대 절댓값 (0…1). AVAudioFile로 64k 프레임씩 읽는다.
    /// frames를 주면 그 샘플 수까지만 본다 (AudioClip.sampleCount — 손잡이와 같은 길이).
    /// 파일이 생각보다 일찍 끝나면 거기까지만 그린다.
    public static func peaks(_ url: URL, buckets: Int, frames limit: Int? = nil, cancel: CancelToken) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let total = min(Int(file.length), limit ?? Int.max)
        var peaks = [Float](repeating: 0, count: max(buckets, 0))
        guard total > 0, buckets > 0 else { return peaks }
        let chunk: AVAudioFrameCount = 65536
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: chunk),
              let channelData = buffer.floatChannelData else { return peaks }
        let channels = Int(file.processingFormat.channelCount)
        var position = 0
        while position < total {
            if cancel.isCancelled { throw ZipError.cancelled }
            do {
                try file.read(into: buffer, frameCount: AVAudioFrameCount(min(Int(chunk), total - position)))
            } catch where position > 0 {
                break
            }
            let got = Int(buffer.frameLength)
            if got == 0 { break }
            // 이 덩어리를 칸 경계로 나눠 칸마다 최대 크기를 한 번에 구한다
            var s = position
            let chunkEnd = min(position + got, total)
            while s < chunkEnd {
                let bucket = s * buckets / total
                let nextBucketStart = ((bucket + 1) * total + buckets - 1) / buckets
                let segmentEnd = min(nextBucketStart, chunkEnd)
                for c in 0..<channels {
                    var m: Float = 0
                    vDSP_maxmgv(channelData[c] + (s - position), 1, &m, vDSP_Length(segmentEnd - s))
                    peaks[bucket] = max(peaks[bucket], m)
                }
                s = segmentEnd
            }
            position += got
        }
        return peaks.map { min($0, 1) }
    }
}
