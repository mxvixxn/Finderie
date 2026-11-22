import Foundation

/// mp3 파일의 구조: 어떤 프레임이 어디에 있는지와 앞뒤 태그.
/// 모든 바이트 위치는 parse에 넘긴 데이터의 처음(0)부터 센다.
public struct MP3Info: Sendable, Equatable {
    public let sampleRate: Int
    public let channels: Int
    /// MPEG-1 1152, MPEG-2 · 2.5 576
    public let samplesPerFrame: Int
    /// 오디오 프레임의 바이트 범위 (Xing/Info/VBRI 머리 프레임은 빠져 있다)
    public let frames: [Range<Int>]
    /// frames와 같은 순서의 비트레이트 번호 (모두 같으면 CBR)
    public let bitrateIndexes: [UInt8]
    /// 첫 오디오 프레임의 4바이트 머리. 새 Xing 프레임을 만들 때 본뜬다.
    public let firstHeader: UInt32
    /// 맨 앞 ID3v2 태그 (푸터 포함)
    public let id3v2: Range<Int>?
    /// 맨 끝 128바이트 "TAG"
    public let id3v1: Range<Int>?
    /// 원본에 있던 Xing/Info/VBRI 머리 프레임의 종류
    public let headerFrame: MP3.HeaderKind?

    public var frameDuration: Double { Double(samplesPerFrame) / Double(sampleRate) }
    public var duration: Double { Double(frames.count) * frameDuration }
}

/// mp3 프레임 읽기와 자르기. mp3는 약 0.026초짜리 프레임이 이어진 구조라서,
/// 프레임 사이를 끊어 붙이면 다시 인코딩하지 않고(음질 그대로) 자를 수 있다.
public enum MP3 {
    public enum HeaderKind: Sendable, Equatable { case xing, info, vbri }

    /// 프레임 머리 4바이트를 풀어 놓은 것. MPEG-1 · 2 · 2.5 Layer III만 받는다.
    struct FrameHeader: Equatable {
        enum Version: Int { case mpeg25 = 0, mpeg2 = 2, mpeg1 = 3 }

        static let bitratesV1 = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]
        static let bitratesV2 = [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160]

        let raw: UInt32
        let version: Version
        let bitrateIndex: UInt8
        let sampleRateIndex: Int
        let padding: Bool
        let mono: Bool

        init?(_ raw: UInt32) {
            guard raw >> 21 == 0x7FF,                                    // 동기 11비트
                  let version = Version(rawValue: Int((raw >> 19) & 3)),
                  (raw >> 17) & 3 == 1 else { return nil }                // Layer III
            let bitrateIndex = UInt8((raw >> 12) & 0xF)
            let sampleRateIndex = Int((raw >> 10) & 3)
            // 0번은 free-format(길이를 알 수 없음), 15번은 무효
            guard (1...14).contains(bitrateIndex), sampleRateIndex <= 2 else { return nil }
            self.raw = raw
            self.version = version
            self.bitrateIndex = bitrateIndex
            self.sampleRateIndex = sampleRateIndex
            self.padding = (raw >> 9) & 1 == 1
            self.mono = (raw >> 6) & 3 == 3
        }

        var sampleRate: Int {
            switch version {
            case .mpeg1: return [44100, 48000, 32000][sampleRateIndex]
            case .mpeg2: return [22050, 24000, 16000][sampleRateIndex]
            case .mpeg25: return [11025, 12000, 8000][sampleRateIndex]
            }
        }

        var bitrate: Int { (version == .mpeg1 ? Self.bitratesV1 : Self.bitratesV2)[Int(bitrateIndex)] * 1000 }
        var samplesPerFrame: Int { version == .mpeg1 ? 1152 : 576 }
        var length: Int { (version == .mpeg1 ? 144 : 72) * bitrate / sampleRate + (padding ? 1 : 0) }
        /// 머리 바로 뒤 사이드 정보의 길이 (Xing/Info 태그는 그 뒤에 온다)
        var sideInfoLength: Int { version == .mpeg1 ? (mono ? 17 : 32) : (mono ? 9 : 17) }

        /// 한 파일 안의 프레임은 판 · 샘플레이트 · 모노 여부가 같아야 한다
        func matches(_ other: FrameHeader) -> Bool {
            version == other.version && sampleRateIndex == other.sampleRateIndex && mono == other.mono
        }
    }

    /// 데이터 전체를 훑어 프레임 목록을 만든다. 프레임이 하나도 없으면 unreadableMP3.
    public static func parse(_ data: Data) throws -> MP3Info {
        try data.withUnsafeBytes { raw -> MP3Info in
            let buf = raw.bindMemory(to: UInt8.self)
            return try parse(buf)
        }
    }

    private static func parse(_ buf: UnsafeBufferPointer<UInt8>) throws -> MP3Info {
        let n = buf.count
        func ascii(_ at: Int, _ text: String) -> Bool {
            let bytes = Array(text.utf8)
            guard at >= 0, at + bytes.count <= n else { return false }
            return bytes.indices.allSatisfy { buf[at + $0] == bytes[$0] }
        }
        func le32(_ at: Int) -> Int {
            Int(buf[at]) | Int(buf[at + 1]) << 8 | Int(buf[at + 2]) << 16 | Int(buf[at + 3]) << 24
        }

        // 앞: ID3v2
        var start = 0
        var id3v2: Range<Int>?
        if n >= 10, ascii(0, "ID3") {
            let size = (Int(buf[6] & 0x7F) << 21) | (Int(buf[7] & 0x7F) << 14) | (Int(buf[8] & 0x7F) << 7) | Int(buf[9] & 0x7F)
            let total = 10 + size + (buf[5] & 0x10 != 0 ? 10 : 0)
            if total <= n {
                id3v2 = 0..<total
                start = total
            }
        }

        // 뒤: ID3v1, 그 앞의 APE 꼬리
        var end = n
        var id3v1: Range<Int>?
        if n - start >= 128, ascii(n - 128, "TAG") {
            id3v1 = (n - 128)..<n
            end = n - 128
        }
        if end - start >= 32, ascii(end - 32, "APETAGEX") {
            let size = le32(end - 32 + 12)
            let hasHeader = le32(end - 32 + 20) & Int(0x8000_0000) != 0
            let tagStart = end - size - (hasHeader ? 32 : 0)
            if tagStart >= start { end = tagStart }
        }

        func header(at i: Int) -> FrameHeader? {
            guard i + 4 <= end else { return nil }
            return FrameHeader(UInt32(buf[i]) << 24 | UInt32(buf[i + 1]) << 16 | UInt32(buf[i + 2]) << 8 | UInt32(buf[i + 3]))
        }

        // 프레임 훑기. 처음 잡을 때와 쓰레기를 넘은 뒤에는 다음 머리까지 맞아야 받는다 (우연한 0xFF 막기).
        var lock: FrameHeader?
        var synced = false
        var frames: [Range<Int>] = []
        var rates: [UInt8] = []
        var firstFrameHeader: FrameHeader?
        var i = start
        while i + 4 <= end {
            guard let h = header(at: i), lock.map(h.matches) ?? true else {
                i += 1
                synced = false
                continue
            }
            let next = i + h.length
            if next > end { break } // 끝이 잘린 마지막 프레임은 버린다
            if !synced, next + 4 <= end {
                guard let h2 = header(at: next), h2.matches(h) else {
                    i += 1
                    continue
                }
            }
            if lock == nil {
                lock = h
                firstFrameHeader = h
            }
            synced = true
            frames.append(i..<next)
            rates.append(h.bitrateIndex)
            i = next
        }

        guard let lock, let first = frames.first, let firstFrameHeader else { throw AudioError.unreadableMP3 }

        // 첫 프레임이 Xing/Info/VBRI 머리 프레임이면 오디오에서 뺀다
        var headerFrame: HeaderKind?
        let tagAt = first.lowerBound + 4 + firstFrameHeader.sideInfoLength
        if tagAt + 4 <= first.upperBound, ascii(tagAt, "Xing") {
            headerFrame = .xing
        } else if tagAt + 4 <= first.upperBound, ascii(tagAt, "Info") {
            headerFrame = .info
        } else if first.lowerBound + 40 <= first.upperBound, ascii(first.lowerBound + 36, "VBRI") {
            headerFrame = .vbri
        }
        if headerFrame != nil {
            frames.removeFirst()
            rates.removeFirst()
        }
        guard let audioFirst = frames.first, let firstAudio = header(at: audioFirst.lowerBound) else {
            throw AudioError.unreadableMP3
        }

        return MP3Info(sampleRate: lock.sampleRate, channels: lock.mono ? 1 : 2, samplesPerFrame: lock.samplesPerFrame,
                       frames: frames, bitrateIndexes: rates, firstHeader: firstAudio.raw,
                       id3v2: id3v2, id3v1: id3v1, headerFrame: headerFrame)
    }
}

// MARK: - 자르기

extension MP3 {
    /// 가장 가까운 프레임 경계로 맞춘 프레임 번호 구간. 0…frames.count 안이고, 최소 1프레임이다.
    public static func frames(_ info: MP3Info, start: Double, end: Double) -> Range<Int> {
        let count = info.frames.count
        func boundary(_ t: Double) -> Int {
            let v = (t / info.frameDuration).rounded()
            guard v.isFinite else { return v > 0 ? count : 0 }
            return Int(min(max(v, 0), Double(count)))
        }
        var lo = boundary(start)
        var hi = boundary(end)
        if hi <= lo {
            hi = min(lo + 1, count)
            if hi <= lo { lo = max(hi - 1, 0) }
        }
        return lo..<hi
    }

    /// ID3v2 + (원본에 머리 프레임이 있었으면) 새 Xing/Info 프레임 + 고른 프레임 + ID3v1.
    /// 프레임 바이트는 그대로 옮긴다 (다시 인코딩하지 않는다). APE 태그는 옮기지 않는다.
    public static func cut(_ data: Data, _ info: MP3Info, frames range: Range<Int>) -> Data {
        func bytes(_ r: Range<Int>) -> Data { data[(data.startIndex + r.lowerBound)..<(data.startIndex + r.upperBound)] }
        var out = Data()
        out.reserveCapacity(cutSize(info, frames: range))
        if let id3v2 = info.id3v2 { out.append(bytes(id3v2)) }
        if let header = newHeaderFrame(info, frames: range) { out.append(header) }
        // 이어진 프레임은 한 번에 옮긴다
        var run: Range<Int>?
        for frame in info.frames[range] {
            if let current = run, current.upperBound == frame.lowerBound {
                run = current.lowerBound..<frame.upperBound
            } else {
                if let current = run { out.append(bytes(current)) }
                run = frame
            }
        }
        if let current = run { out.append(bytes(current)) }
        if let id3v1 = info.id3v1 { out.append(bytes(id3v1)) }
        return out
    }

    /// cut(...).count와 항상 같다 (데이터 없이 계산)
    public static func cutSize(_ info: MP3Info, frames range: Range<Int>) -> Int {
        (info.id3v2?.count ?? 0)
            + (info.headerFrame == nil ? 0 : headerFrameShape(info).length)
            + audioBytes(info, frames: range)
            + (info.id3v1?.count ?? 0)
    }

    private static func audioBytes(_ info: MP3Info, frames range: Range<Int>) -> Int {
        info.frames[range].reduce(0) { $0 + $1.count }
    }

    /// 새 머리 프레임의 머리: 첫 오디오 프레임을 본떠 padding 0, CRC 없음.
    /// 태그와 숫자가 들어가지 않을 만큼 짧으면 비트레이트 번호를 올린다.
    private static func headerFrameShape(_ info: MP3Info) -> FrameHeader {
        var raw = (info.firstHeader & ~(UInt32(1) << 9)) | (UInt32(1) << 16)
        var shape = FrameHeader(raw)!
        let needed = 4 + shape.sideInfoLength + 16
        var index = shape.bitrateIndex
        while shape.length < needed && index < 14 {
            index += 1
            raw = (raw & ~(UInt32(0xF) << 12)) | (UInt32(index) << 12)
            shape = FrameHeader(raw)!
        }
        return shape
    }

    /// 원본에 Xing/Info/VBRI가 있었을 때만 새로 쓴다. 남길 프레임의 비트레이트가 모두 같으면 "Info", 아니면 "Xing".
    /// flags 3(프레임 수 · 바이트 수)만 넣고 TOC · LAME 확장 정보(앞뒤 무음 길이)는 넣지 않는다 — 자른 뒤에는 맞지 않는다.
    private static func newHeaderFrame(_ info: MP3Info, frames range: Range<Int>) -> Data? {
        guard info.headerFrame != nil else { return nil }
        let shape = headerFrameShape(info)
        let rates = info.bitrateIndexes[range]
        let isCBR = rates.allSatisfy { $0 == rates.first }
        var frame = Data(count: shape.length)
        func put(_ value: UInt32, at offset: Int) {
            frame[offset] = UInt8(value >> 24)
            frame[offset + 1] = UInt8((value >> 16) & 0xFF)
            frame[offset + 2] = UInt8((value >> 8) & 0xFF)
            frame[offset + 3] = UInt8(value & 0xFF)
        }
        put(shape.raw, at: 0)
        let tagAt = 4 + shape.sideInfoLength
        frame.replaceSubrange(tagAt..<(tagAt + 4), with: Data((isCBR ? "Info" : "Xing").utf8))
        put(3, at: tagAt + 4)
        put(UInt32(range.count), at: tagAt + 8)
        put(UInt32(shape.length + audioBytes(info, frames: range)), at: tagAt + 12)
        return frame
    }
}
