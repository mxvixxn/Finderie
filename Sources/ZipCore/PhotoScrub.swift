import CLibdeflate
import Foundation

/// PNG와 TIFF에서 개인정보만 도려낸다. ImageIO의 무재압축 복사는 이 두 형식에서 정보를 남기기 때문에 파일 구조를 직접 다룬다.
/// 픽셀 데이터는 한 바이트도 바꾸지 않는다.
enum PhotoScrub {
    static let damaged = SendPrep.Failure(message: "사진이 손상되어 정보를 지울 수 없어요")

    // MARK: PNG

    /// 지울 조각: Exif(eXIf), 글(tEXt·zTXt·iTXt — XMP와 "Raw profile type exif"가 여기 들어간다), 출처 기록(caBX)
    private static let pngPrivate: Set<String> = ["eXIf", "tEXt", "zTXt", "iTXt", "caBX"]

    /// orientation은 원본의 방향(1~8). Exif를 통째로 빼면 사진이 돌아가 보이므로 방향만 담은 Exif를 새로 넣는다.
    static func png(_ data: Data, orientation: Int) throws -> Data {
        let bytes = [UInt8](data)
        let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        guard bytes.starts(with: signature) else { throw damaged }
        var out = Data(signature)
        out.reserveCapacity(bytes.count)
        var at = 8
        while at < bytes.count {
            guard bytes.count - at >= 12 else { throw damaged }
            let length = bytes[at..<at + 4].reduce(0) { $0 << 8 | Int($1) }
            guard length <= bytes.count - at - 12 else { throw damaged }
            let type = String(decoding: bytes[at + 4..<at + 8], as: UTF8.self)
            let end = at + 12 + length
            if !pngPrivate.contains(type) { out.append(contentsOf: bytes[at..<end]) }
            if type == "IHDR", (2...8).contains(orientation) { out.append(pngOrientation(UInt8(orientation))) }
            if type == "IEND" { return out } // 뒤에 덧붙은 것은 버린다
            at = end
        }
        throw damaged
    }

    /// 방향 태그 하나만 든 eXIf 조각
    private static func pngOrientation(_ value: UInt8) -> Data {
        let body: [UInt8] = Array("eXIf".utf8) + [
            0x4D, 0x4D, 0, 42, 0, 0, 0, 8,              // 큰 끝 TIFF 머리말
            0, 1, 0x01, 0x12, 0, 3, 0, 0, 0, 1, 0, value, 0, 0, // 태그 1개: 방향
            0, 0, 0, 0,                                 // 다음 목록 없음
        ]
        let crc = libdeflate_crc32(0, body, body.count)
        func be32(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8(v >> 16 & 255), UInt8(v >> 8 & 255), UInt8(v & 255)] }
        return Data(be32(UInt32(body.count - 4)) + body + be32(crc))
    }

    // MARK: TIFF

    static func tiff(_ data: Data) throws -> Data {
        var scrubber = try TIFFScrubber(data)
        return try scrubber.run()
    }
}

/// TIFF의 태그 목록(IFD)을 따라가며 개인정보 태그를 목록에서 빼고, 그 값이 있던 자리를 0으로 지운다.
/// 파일 크기와 나머지 값의 위치는 그대로라서 여러 쪽·레이어·압축 방식이 모두 유지된다.
/// BigTIFF(4GB 초과)는 ImageIO가 정보를 읽지 못해 여기까지 오지 않는다.
private struct TIFFScrubber {
    private enum Tag {
        static let subIFDs = 330, exif = 34665, gps = 34853, interop = 40965
        static let personal: Set<Int> = [
            271, 272, 305, 315, 316,   // 제조사, 모델, 소프트웨어, 만든 사람, 컴퓨터
            700, 33723, 34377,         // XMP, IPTC, Photoshop 정보 (위의 값과 위치를 되풀이해 담는다)
            37500,                     // 제조사 메모
            42032, 42033, 42035, 42036, 42037, // 소유자, 본체 일련번호, 렌즈 제조사·모델·일련번호
        ]
    }

    private var bytes: [UInt8]
    private let little: Bool
    private var visited: Set<Int> = []
    private var wipe: [Range<Int>] = []
    private var keep: [Range<Int>] = []

    private static let entrySize = 12

    init(_ data: Data) throws {
        bytes = [UInt8](data)
        guard bytes.count >= 8, bytes[0] == bytes[1], bytes[0] == 0x49 || bytes[0] == 0x4D else { throw PhotoScrub.damaged }
        little = bytes[0] == 0x49
        guard try read(2, 2) == 42 else { throw PhotoScrub.damaged }
    }

    mutating func run() throws -> Data {
        _ = try chain(from: try read(4, 4), eraseAll: false)
        for range in wipe {
            // 남긴 태그가 같은 자리를 함께 쓰면 그 부분은 지켜야 한다
            let shared = keep.filter { $0.overlaps(range) }
            for i in range where !shared.contains(where: { $0.contains(i) }) { bytes[i] = 0 }
        }
        return Data(bytes)
    }

    /// 이어진 목록을 모두 손본다. 첫 목록에 남은 태그 수를 돌려준다.
    private mutating func chain(from start: Int, eraseAll: Bool) throws -> Int {
        var at = start
        var first: Int?
        while at != 0 {
            guard visited.insert(at).inserted else { break } // 제자리를 도는 깨진 목록
            let result = try directory(at: at, eraseAll: eraseAll)
            first = first ?? result.kept
            at = result.next
        }
        return first ?? 0
    }

    private mutating func directory(at start: Int, eraseAll: Bool) throws -> (kept: Int, next: Int) {
        let count = try read(start, 2)
        let entries = start + 2
        guard count <= (bytes.count - entries) / Self.entrySize else { throw PhotoScrub.damaged }
        let end = entries + count * Self.entrySize
        let next = try read(end, 4)

        var kept = 0
        for i in 0..<count {
            let entry = entries + i * Self.entrySize
            guard try !isPersonal(entry, eraseAll: eraseAll) else { continue }
            let target = entries + kept * Self.entrySize
            if target != entry { for b in 0..<Self.entrySize { bytes[target + b] = bytes[entry + b] } }
            kept += 1
        }
        // 줄어든 목록 뒤로 "다음 목록" 위치를 당기고, 남은 자리를 지운다
        write(kept, at: start, 2)
        let tail = entries + kept * Self.entrySize
        write(eraseAll ? 0 : next, at: tail, 4)
        for b in tail + 4..<end + 4 { bytes[b] = 0 }
        return (kept, next)
    }

    /// 뺄 태그인지. 값이 목록 밖에 있으면 그 자리를 지울 곳이나 지킬 곳으로 적어 둔다.
    private mutating func isPersonal(_ entry: Int, eraseAll: Bool) throws -> Bool {
        let tag = try read(entry, 2)
        let count = try read(entry + 4, 4)
        let valueAt = entry + 8
        let unit = Self.unitSize(try read(entry + 2, 2))
        let size = unit * count
        let external = size > 4
        let place = external ? try read(valueAt, 4) : valueAt

        var personal = eraseAll || Tag.personal.contains(tag)
        switch tag {
        case Tag.gps:
            _ = try chain(from: try read(valueAt, 4), eraseAll: true)
            personal = true
        case Tag.exif, Tag.interop:
            if try chain(from: try read(valueAt, 4), eraseAll: eraseAll) == 0 { personal = true }
        case Tag.subIFDs where size <= bytes.count && unit == 4:
            for i in 0..<count { _ = try chain(from: try read(place + i * unit, unit), eraseAll: eraseAll) }
        default:
            break
        }
        if external, place < bytes.count {
            let range = place..<min(place + size, bytes.count)
            if personal { wipe.append(range) } else { keep.append(range) }
        }
        return personal
    }

    private static func unitSize(_ type: Int) -> Int {
        switch type {
        case 3, 8: return 2
        case 4, 9, 11, 13: return 4
        case 5, 10, 12, 16, 17, 18: return 8
        default: return 1
        }
    }

    private func read(_ at: Int, _ size: Int) throws -> Int {
        guard at >= 0, at <= bytes.count - size else { throw PhotoScrub.damaged }
        var value = 0
        for i in 0..<size { value = value << 8 | Int(bytes[little ? at + size - 1 - i : at + i]) }
        return value
    }

    private mutating func write(_ value: Int, at: Int, _ size: Int) {
        for i in 0..<size { bytes[little ? at + i : at + size - 1 - i] = UInt8(truncatingIfNeeded: value >> (8 * i)) }
    }
}
