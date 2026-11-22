import Foundation
import ZipCore

/// wav 파일의 구조. 바이트 위치는 parse에 넘긴 데이터의 처음(0)부터 센다.
public struct WAVInfo: Sendable, Equatable {
    /// 'fmt ' 덩어리 본문 그대로 (자른 파일에 똑같이 넣는다)
    public let format: Data
    public let channels: Int
    public let sampleRate: Int
    /// 샘플 프레임 하나(모든 채널)의 바이트 수
    public let blockAlign: Int
    /// 샘플 데이터의 바이트 범위
    public let dataRange: Range<Int>

    public var frameCount: Int { dataRange.count / blockAlign }
    public var duration: Double { Double(frameCount) / Double(sampleRate) }
}

/// wav 읽기와 자르기. 샘플은 비트 하나 바꾸지 않고 그대로 옮긴다.
public enum WAV {
    /// PCM(1) · 실수(3) · EXTENSIBLE(0xFFFE, 하위 형식이 PCM이나 실수)만 받는다. 그 밖은 unsupportedWAV.
    public static func parse(_ data: Data) throws -> WAVInfo {
        try data.withUnsafeBytes { raw -> WAVInfo in
            try parse(raw.bindMemory(to: UInt8.self))
        }
    }

    private static func parse(_ buf: UnsafeBufferPointer<UInt8>) throws -> WAVInfo {
        let n = buf.count
        func ascii(_ at: Int, _ text: String) -> Bool {
            let bytes = Array(text.utf8)
            guard at + bytes.count <= n else { return false }
            return bytes.indices.allSatisfy { buf[at + $0] == bytes[$0] }
        }
        func le32(_ at: Int) -> Int {
            Int(buf[at]) | Int(buf[at + 1]) << 8 | Int(buf[at + 2]) << 16 | Int(buf[at + 3]) << 24
        }
        // RF64(4GB 넘는 wav)는 받지 않는다
        guard n >= 12, ascii(0, "RIFF"), ascii(8, "WAVE") else { throw AudioError.unsupportedWAV }

        var format: Data?
        var dataRange: Range<Int>?
        var i = 12
        while i + 8 <= n {
            let size = le32(i + 4)
            let body = i + 8
            if ascii(i, "fmt ") {
                guard size >= 16, body + size <= n else { throw AudioError.unsupportedWAV }
                format = Data(buf[body..<(body + size)])
            } else if ascii(i, "data") {
                // 길이가 파일 끝을 넘으면(스트리밍 기록기가 0xFFFFFFFF를 남긴 경우 등) 파일 끝까지로 본다
                dataRange = body..<min(body + size, n)
            }
            if format != nil && dataRange != nil { break }
            i = body + size + (size & 1) // 홀수 길이 덩어리는 1바이트 채움이 붙는다
        }
        guard let format, let found = dataRange else { throw AudioError.unsupportedWAV }

        func fmt16(_ at: Int) -> Int { Int(format[at]) | Int(format[at + 1]) << 8 }
        func fmt32(_ at: Int) -> Int { fmt16(at) | fmt16(at + 2) << 16 }
        var tag = fmt16(0)
        if tag == 0xFFFE {
            guard format.count >= 26 else { throw AudioError.unsupportedWAV }
            tag = fmt16(24) // 하위 형식 GUID의 앞 2바이트
        }
        let channels = fmt16(2)
        let sampleRate = fmt32(4)
        let blockAlign = fmt16(12)
        guard tag == 1 || tag == 3, channels > 0, sampleRate > 0, blockAlign > 0 else { throw AudioError.unsupportedWAV }
        let usable = found.count / blockAlign * blockAlign
        return WAVInfo(format: format, channels: channels, sampleRate: sampleRate, blockAlign: blockAlign,
                       dataRange: found.lowerBound..<(found.lowerBound + usable))
    }

    /// RIFF · WAVE · fmt · data 머리 (샘플 데이터 바로 앞까지)
    public static func header(format: Data, dataLength: Int) -> Data {
        var out = Data("RIFF".utf8)
        out += le32(fileSize(formatLength: format.count, dataLength: dataLength) - 8)
        out += Data("WAVE".utf8) + Data("fmt ".utf8) + le32(format.count) + format
        if format.count % 2 == 1 { out.append(0) }
        out += Data("data".utf8) + le32(dataLength)
        return out
    }

    /// header + 샘플 데이터 + (데이터 길이가 홀수면 1바이트 채움)의 전체 크기
    public static func fileSize(formatLength: Int, dataLength: Int) -> Int {
        12 + 8 + formatLength + (formatLength & 1) + 8 + dataLength + (dataLength & 1)
    }

    /// 16비트 PCM fmt 본문 (16바이트)
    public static func pcm16Format(channels: Int, sampleRate: Int) -> Data {
        le16(1) + le16(channels) + le32(sampleRate) + le32(sampleRate * channels * 2) + le16(channels * 2) + le16(16)
    }

    /// 고른 샘플 프레임을 비트 그대로 새 파일에 쓴다. 1 MB씩 나눠 쓰며 멈춤을 확인한다.
    /// 실패하거나 멈추면 만들던 파일을 지운다.
    public static func write(_ data: Data, _ info: WAVInfo, frames: Range<Int>, to url: URL,
                             progress: (Double) -> Void, cancel: CancelToken) throws {
        let lo = min(max(frames.lowerBound, 0), info.frameCount)
        let hi = min(max(frames.upperBound, lo), info.frameCount)
        let start = data.startIndex + info.dataRange.lowerBound + lo * info.blockAlign
        let length = (hi - lo) * info.blockAlign
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
        }
        do {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.write(contentsOf: header(format: info.format, dataLength: length))
            let step = 1 << 20
            var offset = 0
            repeat {
                if cancel.isCancelled { throw ZipError.cancelled }
                let count = min(step, length - offset)
                if count > 0 { try handle.write(contentsOf: data[(start + offset)..<(start + offset + count)]) }
                offset += count
                progress(length == 0 ? 1 : Double(offset) / Double(length))
            } while offset < length
            if length % 2 == 1 { try handle.write(contentsOf: Data([0])) }
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    static func le16(_ v: Int) -> Data { Data([UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)]) }
    static func le32(_ v: Int) -> Data {
        Data([UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)])
    }
}
