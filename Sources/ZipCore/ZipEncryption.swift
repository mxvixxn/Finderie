import CommonCrypto
import Foundation

/// 암호가 걸린 ZIP 항목을 푼다.
///
/// - **ZipCrypto** (전통 PKWARE 방식): Windows 탐색기, 알집, Mac `zip -e`가 만드는 방식. 앞에 12바이트 머리가 붙는다.
/// - **WinZip AES** (AE-1 / AE-2, 압축 방식 번호 99): 7-Zip, 반디집, WinZip에서 AES-256 등을 고르면 이 방식.
///   소금(salt) · 암호 확인값 2바이트 · 암호문 · 인증값 10바이트 순서이고, 키는 PBKDF2-HMAC-SHA1(1000회)로 만든다.
///
/// 한글 암호는 프로그램마다 UTF-8 또는 CP949 바이트로 쓰므로 둘 다 맞춰 본다.
enum ZipEncryption {
    /// WinZip AES 보조 필드(0x9901)의 내용
    struct AESInfo: Sendable {
        /// 1 = AE-1(CRC 확인), 2 = AE-2(CRC 기록 안 함)
        let vendorVersion: UInt16
        /// 1 = 128비트, 2 = 192비트, 3 = 256비트
        let strength: UInt8
        /// 해독한 뒤의 실제 압축 방식 (0 저장, 8 deflate)
        let actualMethod: UInt16

        var saltLength: Int { 4 + 4 * Int(strength) }
        var keyLength: Int { 8 + 8 * Int(strength) }

        static func find(in extra: [UInt8]) -> AESInfo? {
            var p = 0
            while p + 4 <= extra.count {
                let id = extra.u16(p)
                let len = Int(extra.u16(p + 2))
                guard p + 4 + len <= extra.count else { return nil }
                if id == 0x9901, len >= 7, extra[p + 6] == 0x41, extra[p + 7] == 0x45 { // "AE"
                    return AESInfo(vendorVersion: extra.u16(p + 4), strength: extra[p + 8], actualMethod: extra.u16(p + 9))
                }
                p += 4 + len
            }
            return nil
        }
    }

    /// 해독을 시작할 준비가 된 항목: 해독기와, 실제 데이터가 시작하는 위치·길이
    struct Opened {
        let decryptor: Decryptor
        /// 항목 데이터 시작에서부터 암호문 본문까지 건너뛸 바이트 수
        let payloadOffset: Int
        let payloadLength: Int
    }

    /// 사용자가 입력한 암호를 바이트로 바꾼 후보들 (UTF-8 먼저, 한글이 있으면 CP949도)
    static func candidates(_ password: String) -> [[UInt8]] {
        var list: [[UInt8]] = [Array(password.precomposedStringWithCanonicalMapping.utf8)]
        if password.unicodeScalars.contains(where: { $0.value >= 0x80 }),
           let cp = password.data(using: Encodings.cp949).map(Array.init), cp != list[0] {
            list.append(cp)
        }
        return list
    }

    /// 암호를 확인하고 해독기를 만든다. 어떤 후보도 맞지 않으면 wrongPassword.
    /// data는 항목 데이터(로컬 머리 뒤)의 시작, length는 압축 크기(암호 머리 포함).
    static func open(_ entry: ZipReader.Entry, data: UnsafeRawPointer, length: Int, password: String) throws -> Opened {
        let bytes = UnsafeRawBufferPointer(start: data, count: length)
        if let aes = entry.aes {
            guard (1...3).contains(aes.strength) else { throw ZipError.encrypted(entry.name) }
            let header = aes.saltLength + 2
            guard length >= header + 10 else { throw ZipError.corrupt(entry.name) }
            let salt = Array(bytes[0..<aes.saltLength])
            let verifier = Array(bytes[aes.saltLength..<header])
            for pw in candidates(password) {
                if let d = AESDecryptor(password: pw, salt: salt, verifier: verifier, keyLength: aes.keyLength) {
                    return Opened(decryptor: d, payloadOffset: header, payloadLength: length - header - 10)
                }
            }
            throw ZipError.wrongPassword(entry.name)
        }
        guard length >= 12 else { throw ZipError.corrupt(entry.name) }
        // 머리 12바이트의 마지막 바이트는 CRC의 최상위 바이트(데이터 설명자를 쓰면 수정 시각의 상위 바이트)
        let checks: Set<UInt8> = [UInt8(entry.crc >> 24), UInt8(entry.dosTime >> 8)]
        for pw in candidates(password) {
            let d = ZipCryptoDecryptor(password: pw)
            var head = Array(bytes[0..<12])
            head.withUnsafeMutableBytes { d.decrypt($0.baseAddress!, 12) }
            if checks.contains(head[11]) {
                return Opened(decryptor: d, payloadOffset: 12, payloadLength: length - 12)
            }
        }
        throw ZipError.wrongPassword(entry.name)
    }
}

/// 암호문을 제자리에서 평문으로 바꾼다. 한 항목에 하나씩, 앞에서부터 순서대로 쓴다.
class Decryptor {
    /// 마지막 조각이 아니면 count는 16의 배수여야 한다 (AES 블록 경계).
    func decrypt(_ p: UnsafeMutableRawPointer, _ count: Int) {}
    /// 다 푼 뒤 인증값을 확인한다 (AES만). trailer는 암호문 바로 뒤의 10바이트.
    func verify(trailer: UnsafeRawPointer) -> Bool { true }
}

// MARK: - ZipCrypto

final class ZipCryptoDecryptor: Decryptor {
    private var k0: UInt32 = 0x1234_5678
    private var k1: UInt32 = 0x2345_6789
    private var k2: UInt32 = 0x3456_7890

    private static let table: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    init(password: [UInt8]) {
        super.init()
        for b in password { update(b) }
    }

    @inline(__always) private func update(_ b: UInt8) {
        Self.table.withUnsafeBufferPointer { t in
            k0 = (k0 >> 8) ^ t[Int((k0 ^ UInt32(b)) & 0xFF)]
            k1 = (k1 &+ (k0 & 0xFF)) &* 134_775_813 &+ 1
            k2 = (k2 >> 8) ^ t[Int((k2 ^ (k1 >> 24)) & 0xFF)]
        }
    }

    override func decrypt(_ p: UnsafeMutableRawPointer, _ count: Int) {
        let bytes = p.assumingMemoryBound(to: UInt8.self)
        Self.table.withUnsafeBufferPointer { t in
            var a = k0, b = k1, c = k2
            for i in 0..<count {
                let temp = (c | 2) & 0xFFFF
                let plain = bytes[i] ^ UInt8(truncatingIfNeeded: (temp &* (temp ^ 1)) >> 8)
                bytes[i] = plain
                a = (a >> 8) ^ t[Int((a ^ UInt32(plain)) & 0xFF)]
                b = (b &+ (a & 0xFF)) &* 134_775_813 &+ 1
                c = (c >> 8) ^ t[Int((c ^ (b >> 24)) & 0xFF)]
            }
            k0 = a; k1 = b; k2 = c
        }
    }
}

// MARK: - WinZip AES

/// AES-CTR(카운터는 1부터, 리틀 엔디언) + HMAC-SHA1. CommonCrypto의 CTR은 빅 엔디언이라
/// 카운터 블록을 직접 만들어 ECB로 암호화한 뒤 XOR한다.
final class AESDecryptor: Decryptor {
    private var cryptor: CCCryptorRef?
    private var hmac = CCHmacContext()
    private var counter: UInt64 = 1
    private var keystream = [UInt8](repeating: 0, count: 64 * 1024)
    private var blocks = [UInt8](repeating: 0, count: 64 * 1024)

    /// 암호 확인값이 맞지 않으면 nil
    init?(password: [UInt8], salt: [UInt8], verifier: [UInt8], keyLength: Int) {
        var derived = [UInt8](repeating: 0, count: keyLength * 2 + 2)
        let rc = password.withUnsafeBufferPointer { pw in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                                 UnsafeRawPointer(pw.baseAddress ?? UnsafePointer(bitPattern: 1)!)
                                     .assumingMemoryBound(to: CChar.self), pw.count,
                                 salt, salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), 1000,
                                 &derived, derived.count)
        }
        guard rc == kCCSuccess, Array(derived[(keyLength * 2)...]) == verifier else { return nil }
        super.init()
        let key = Array(derived[0..<keyLength])
        let authKey = Array(derived[keyLength..<(keyLength * 2)])
        guard CCCryptorCreate(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode),
                              key, key.count, nil, &cryptor) == kCCSuccess else { return nil }
        CCHmacInit(&hmac, CCHmacAlgorithm(kCCHmacAlgSHA1), authKey, authKey.count)
    }

    deinit { if let cryptor { CCCryptorRelease(cryptor) } }

    override func decrypt(_ p: UnsafeMutableRawPointer, _ count: Int) {
        CCHmacUpdate(&hmac, p, count) // 인증값은 암호문으로 계산한다
        let bytes = p.assumingMemoryBound(to: UInt8.self)
        var done = 0
        while done < count {
            let n = min(count - done, keystream.count)
            let nBlocks = (n + 15) / 16
            blocks.withUnsafeMutableBytes { b in
                for i in 0..<nBlocks {
                    b.storeBytes(of: (counter &+ UInt64(i)).littleEndian, toByteOffset: i * 16, as: UInt64.self)
                    b.storeBytes(of: UInt64(0), toByteOffset: i * 16 + 8, as: UInt64.self)
                }
            }
            counter &+= UInt64(nBlocks)
            var moved = 0
            CCCryptorUpdate(cryptor, blocks, nBlocks * 16, &keystream, nBlocks * 16, &moved)
            keystream.withUnsafeBufferPointer { ks in
                for i in 0..<n { bytes[done + i] ^= ks[i] }
            }
            done += n
        }
    }

    override func verify(trailer: UnsafeRawPointer) -> Bool {
        var mac = [UInt8](repeating: 0, count: Int(CC_SHA1_DIGEST_LENGTH))
        CCHmacFinal(&hmac, &mac)
        return mac.prefix(10).elementsEqual(UnsafeRawBufferPointer(start: trailer, count: 10))
    }
}
