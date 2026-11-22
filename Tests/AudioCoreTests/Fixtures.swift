import Foundation

/// 테스트용 소리 파일 조각. 컴퓨터에 mp3 인코더가 없어서, 올바른 머리를 가진 무음 프레임을 직접 만든다.
enum Fixture {
    /// MPEG-1 Layer III 비트레이트 (kbps)
    static let mpeg1Bitrates = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]

    /// MPEG-1 Layer III 44.1kHz 스테레오, CRC 없음, 머리 뒤는 0(무음). 9번(128kbps)은 417바이트.
    static func frame(bitrateIndex: UInt8 = 9, padding: Bool = false) -> Data {
        let length = 144 * mpeg1Bitrates[Int(bitrateIndex)] * 1000 / 44100 + (padding ? 1 : 0)
        var data = Data([0xFF, 0xFB, (bitrateIndex << 4) | (padding ? 0x02 : 0), 0x00])
        data.append(Data(count: length - 4))
        return data
    }

    /// MPEG-2 Layer III 22.05kHz 모노 64kbps, 208바이트
    static func mpeg2Mono64k() -> Data {
        Data([0xFF, 0xF3, 0x80, 0xC0]) + Data(count: 204)
    }

    /// frame(9)의 4+32 위치에 머리 태그를 넣은 프레임. "VBRI"가 아니면 그 뒤에 flags 3 · frames · bytes.
    static func headerFrame(_ tag: String, frames: Int, bytes: Int) -> Data {
        var data = frame()
        data.replaceSubrange(36..<40, with: Data(tag.utf8))
        if tag != "VBRI" {
            data.replaceSubrange(40..<44, with: be32(3))
            data.replaceSubrange(44..<48, with: be32(UInt32(frames)))
            data.replaceSubrange(48..<52, with: be32(UInt32(bytes)))
        }
        return data
    }

    /// ID3v2.4 태그 (본문은 0). footer면 10바이트 꼬리가 붙는다.
    static func id3v2(bodySize: Int, footer: Bool = false) -> Data {
        let size = [UInt8((bodySize >> 21) & 0x7F), UInt8((bodySize >> 14) & 0x7F),
                    UInt8((bodySize >> 7) & 0x7F), UInt8(bodySize & 0x7F)]
        var data = Data("ID3".utf8) + Data([4, 0, footer ? 0x10 : 0]) + Data(size)
        data.append(Data(count: bodySize))
        if footer { data += Data("3DI".utf8) + Data([4, 0, 0x10]) + Data(size) }
        return data
    }

    /// ID3v1 태그 ("TAG" + 125바이트)
    static let id3v1 = Data("TAG".utf8) + Data(count: 125)

    /// head + 프레임 N개 + tail. bitrates를 주면 프레임마다 그 비트레이트 번호.
    static func mp3(frames: Int, bitrates: [UInt8]? = nil, head: Data = Data(), tail: Data = Data()) -> Data {
        var data = head
        for i in 0..<frames { data += frame(bitrateIndex: bitrates?[i] ?? 9) }
        return data + tail
    }

    static func write(_ data: Data, _ name: String, in dir: URL) -> URL {
        let url = dir.appendingPathComponent(name)
        try! data.write(to: url)
        return url
    }

    static func be32(_ value: UInt32) -> Data {
        Data([UInt8(value >> 24), UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)])
    }
}

extension Data {
    /// offset 위치의 빅엔디언 UInt32 (startIndex 기준)
    func uint32BE(at offset: Int) -> UInt32 {
        let i = startIndex + offset
        return (UInt32(self[i]) << 24) | (UInt32(self[i + 1]) << 16) | (UInt32(self[i + 2]) << 8) | UInt32(self[i + 3])
    }
}

// MARK: - wav

extension Fixture {
    static func le16(_ v: Int) -> Data { Data([UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)]) }
    static func le32(_ v: Int) -> Data { Data([UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)]) }

    static func chunk(_ id: String, _ body: Data) -> Data {
        Data(id.utf8) + le32(body.count) + body + (body.count % 2 == 1 ? Data([0]) : Data())
    }

    /// wav 파일. 샘플 바이트의 k번째 값은 UInt8(truncatingIfNeeded: k) — 비트 그대로 옮겼는지 비교하려고.
    static func wav(channels: Int = 2, sampleRate: Int = 44100, bits: Int = 16, frames: Int, formatTag: UInt16 = 1,
                    extensible: Bool = false, oddChunkBefore: Bool = false, listAfter: Bool = false) -> Data {
        let blockAlign = channels * bits / 8
        var fmt = le16(extensible ? 0xFFFE : Int(formatTag)) + le16(channels) + le32(sampleRate)
            + le32(sampleRate * blockAlign) + le16(blockAlign) + le16(bits)
        if extensible {
            // cbSize 22, 유효 비트, 채널 마스크, 하위 형식 GUID (앞 2바이트가 형식 번호)
            fmt += le16(22) + le16(bits) + le32(3) + le16(Int(formatTag))
                + Data([0x00, 0x00, 0x00, 0x00, 0x10, 0x00, 0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71])
        }
        let samples = Data((0..<(frames * blockAlign)).map { UInt8(truncatingIfNeeded: $0) })
        var body = Data("WAVE".utf8)
        if oddChunkBefore { body += chunk("junk", Data([1, 2, 3])) }
        body += chunk("fmt ", fmt) + chunk("data", samples)
        if listAfter { body += chunk("LIST", Data("INFO".utf8)) }
        return Data("RIFF".utf8) + le32(body.count) + body
    }

    /// 모노 16비트 PCM wav
    static func wavPCM16(sampleRate: Int, samples: [Int16]) -> Data {
        let fmt = le16(1) + le16(1) + le32(sampleRate) + le32(sampleRate * 2) + le16(2) + le16(16)
        var pcm = Data(capacity: samples.count * 2)
        for s in samples { pcm += le16(Int(UInt16(bitPattern: s))) }
        let body = Data("WAVE".utf8) + chunk("fmt ", fmt) + chunk("data", pcm)
        return Data("RIFF".utf8) + le32(body.count) + body
    }
}
