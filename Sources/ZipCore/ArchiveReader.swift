import Darwin
import Foundation
import CLibarchive

/// ZIP이 아닌 압축 파일(7z, RAR, tar.gz, tar.bz2, tar.xz, gz 등)을 macOS에 들어 있는 libarchive로 푼다.
/// ZIP은 더 빠르고 한글 이름 복원·암호를 지원하는 `ZipReader`가 맡는다.
///
/// 결과 자리는 ZIP과 같다: 맨 위 항목이 하나면 그대로, 여러 개면 압축 파일 이름의 폴더에 담는다.
/// 목록을 미리 읽으려면 tar.gz는 한 번 더 풀어야 하므로, 숨긴 임시 폴더에 한 번에 풀어 놓고 끝나면 옮긴다.
public enum ArchiveReader {
    /// 여러 단계 확장자 (긴 것부터 비교)
    static let compoundSuffixes = [".tar.gz", ".tar.bz2", ".tar.xz", ".tar.zst", ".tar.lz4"]
    /// libarchive로 푸는 확장자
    public static let extensions: Set<String> = [
        "7z", "rar", "tar", "tgz", "tbz", "tbz2", "txz", "tzst", "gz", "bz2", "xz", "zst", "lz4",
    ]
    /// 묶음 없이 파일 하나만 압축하는 형식 (tar가 아니면 그 파일 하나가 나온다)
    static let singleFileCompressors: Set<String> = ["gz", "bz2", "xz", "zst", "lz4"]

    /// ZipReader 말고 이걸로 풀어야 하는 파일인지
    public static func canExtract(_ url: URL) -> Bool {
        extensions.contains(url.pathExtension.lowercased())
    }

    /// 압축 파일 이름에서 확장자를 뗀 이름 ("자료.tar.gz" → "자료", "메모.txt.gz" → "메모.txt")
    public static func stem(_ url: URL) -> String {
        let name = url.lastPathComponent
        let lower = name.lowercased()
        for suffix in compoundSuffixes where lower.hasSuffix(suffix) {
            return String(name.dropLast(suffix.count))
        }
        return (name as NSString).deletingPathExtension
    }

    public static func extract(
        _ url: URL,
        to directory: URL? = nil,
        excludeMacFiles: Bool = true,
        progress: ProgressHandler? = nil,
        cancel: CancelToken? = nil
    ) throws -> ZipReader.Result {
        let fm = FileManager.default
        let parent = directory ?? url.deletingLastPathComponent()
        let staging = parent.appendingPathComponent(".finderie-\(UUID().uuidString)")
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        let archiveSize = max(1, (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) } ?? 1)
        let report = ProgressThrottle(progress)

        guard let a = archive_read_new() else { throw ZipError.cannotRead(url.path) }
        defer { archive_read_free(a) }
        archive_read_support_filter_all(a)
        archive_read_support_format_all(a)
        let ext = url.pathExtension.lowercased()
        let mayBeSingleFile = singleFileCompressors.contains(ext) && !compoundSuffixes.contains { url.lastPathComponent.lowercased().hasSuffix($0) }
        if mayBeSingleFile { archive_read_support_format_raw(a) }

        guard archive_read_open_filename(a, url.path, 1 << 16) == ARCHIVE_OK else {
            throw failure(a, name: url.lastPathComponent, entry: nil)
        }

        var fileCount = 0
        var usedCP949 = false
        var links: [(path: String, relative: String, target: String)] = []
        var hardlinks: [(path: String, source: String)] = []
        var entry: OpaquePointer?

        while true {
            if cancel?.isCancelled == true { throw ZipError.cancelled }
            let r = archive_read_next_header(a, &entry)
            if r == ARCHIVE_EOF { break }
            guard let entry, r >= ARCHIVE_WARN else { throw failure(a, name: url.lastPathComponent, entry: entry) }

            // 이름: 단일 파일 압축이면 압축 파일 이름에서, 아니면 항목 이름에서
            var name: String
            if archive_format(a) & ARCHIVE_FORMAT_BASE_MASK == ARCHIVE_FORMAT_RAW {
                name = stem(url)
            } else {
                let (decoded, cp949) = decodeName(utf8: archive_entry_pathname_utf8(entry), raw: archive_entry_pathname(entry))
                name = decoded
                usedCP949 = usedCP949 || cp949
            }
            let parts = try safeParts(name)
            if parts.isEmpty || (excludeMacFiles && parts.contains(where: MacJunk.isJunk(component:))) {
                archive_read_data_skip(a)
                continue
            }
            let relative = parts.joined(separator: "/")
            let dest = staging.path + "/" + relative
            report.report(Double(archive_filter_bytes(a, -1)) / Double(archiveSize), relative)

            if archive_entry_is_encrypted(entry) != 0 { throw ZipError.archiveEncrypted(relative) }

            if let hard = archive_entry_hardlink_utf8(entry) ?? archive_entry_hardlink(entry) {
                let source = try safeParts(String(cString: hard)).joined(separator: "/")
                hardlinks.append((dest, staging.path + "/" + source))
                archive_read_data_skip(a)
                continue
            }

            switch archive_entry_filetype(entry) & S_IFMT {
            case S_IFDIR:
                try makeDirectory(dest)
            case S_IFLNK:
                // 링크는 모든 파일을 쓴 뒤에 만든다 (링크를 따라 바깥에 쓰는 일을 막는다)
                if let target = archive_entry_symlink_utf8(entry) ?? archive_entry_symlink(entry) {
                    try makeDirectory((dest as NSString).deletingLastPathComponent)
                    links.append((dest, relative, String(cString: target)))
                }
                archive_read_data_skip(a)
            case S_IFREG:
                try makeDirectory((dest as NSString).deletingLastPathComponent)
                try writeFile(a, entry: entry, to: dest, name: relative, archiveName: url.lastPathComponent,
                              cancel: cancel) {
                    report.report(Double(archive_filter_bytes(a, -1)) / Double(archiveSize), relative)
                }
                fileCount += 1
            default:
                archive_read_data_skip(a) // 장치 파일 등은 건너뛴다
            }
        }

        for h in hardlinks where fm.fileExists(atPath: h.source) {
            try makeDirectory((h.path as NSString).deletingLastPathComponent) // 폴더 항목이 따로 없는 tar도 있다
            try? fm.removeItem(atPath: h.path)
            try fm.copyItem(atPath: h.source, toPath: h.path)
            fileCount += 1
        }
        for l in links {
            // 앞에서 만든 링크 아래에 또 링크를 두면, 그 자리를 비우다가 링크가 가리키는 바깥 파일을 지우게 된다
            if passesThroughLink(l.relative, in: staging.path) { throw ZipError.unsafePath(l.relative) }
            try? fm.removeItem(atPath: l.path)
            if symlink(l.target, l.path) != 0 { throw ZipError.posix(l.path, writing: true) }
        }

        Quarantine.copy(from: url.path, to: staging.path)
        let destination = try place(staging, in: parent, stem: stem(url))
        report.report(1, "", force: true)
        return ZipReader.Result(destination: destination, fileCount: fileCount,
                                encoding: usedCP949 ? .cp949 : .ascii, sequentialIO: true)
    }

    // MARK: - 도움

    /// 임시 폴더에 푼 것을 제자리로: 맨 위 항목이 하나면 그대로, 여러 개면 압축 파일 이름의 폴더로. 이름이 겹치면 번호를 붙인다.
    static func place(_ staging: URL, in parent: URL, stem: String) throws -> URL {
        let fm = FileManager.default
        let tops = (try fm.contentsOfDirectory(atPath: staging.path)).sorted()
        if tops.count == 1, let top = tops.first {
            var isDir: ObjCBool = false
            fm.fileExists(atPath: staging.path + "/" + top, isDirectory: &isDir)
            let base = isDir.boolValue ? top : (top as NSString).deletingPathExtension
            let ext = isDir.boolValue ? "" : (top as NSString).pathExtension
            let destination = ZipWriter.uniqueURL(in: parent, base: base, ext: ext)
            try fm.moveItem(at: staging.appendingPathComponent(top), to: destination)
            return destination
        }
        let destination = ZipWriter.uniqueURL(in: parent, base: stem, ext: "")
        try fm.moveItem(at: staging, to: destination)
        return destination
    }

    /// libarchive가 UTF-8로 바꿔 주면 그대로, 못 바꾸면(tar의 바이트 이름) UTF-8 → CP949 순서로 읽는다.
    static func decodeName(utf8: UnsafePointer<CChar>?, raw: UnsafePointer<CChar>?) -> (String, Bool) {
        if let utf8 { return (String(cString: utf8).precomposedStringWithCanonicalMapping, false) }
        guard let raw else { return ("", false) }
        let bytes = Data(bytes: raw, count: strlen(raw))
        if let s = String(data: bytes, encoding: .utf8) { return (s.precomposedStringWithCanonicalMapping, false) }
        let cp949 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosKorean.rawValue)))
        if let s = String(data: bytes, encoding: cp949) { return (s, true) }
        return (String(decoding: bytes, as: UTF8.self), false)
    }

    /// 바깥으로 나가는 경로(../, 절대 경로)를 막고 조각으로 나눈다
    static func safeParts(_ name: String) throws -> [String] {
        let parts = name.replacingOccurrences(of: "\\", with: "/").split(separator: "/").map(String.init)
            .filter { $0 != "." && !$0.isEmpty }
        if parts.contains("..") { throw ZipError.unsafePath(name) }
        return parts
    }

    /// 항목까지 가는 길(항목 자신은 빼고)에 심볼릭 링크가 있는지. 대소문자만 다른 이름도 잡히도록 디스크에서 직접 본다.
    static func passesThroughLink(_ relative: String, in root: String) -> Bool {
        var path = root
        for part in relative.split(separator: "/").dropLast() {
            path += "/" + part
            var st = stat()
            if lstat(path, &st) == 0, st.st_mode & S_IFMT == S_IFLNK { return true }
        }
        return false
    }

    private static func makeDirectory(_ path: String) throws {
        do {
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        } catch {
            throw ZipError.posix(path, writing: true)
        }
    }

    private static func writeFile(_ a: OpaquePointer, entry: OpaquePointer, to path: String, name: String,
                                  archiveName: String, cancel: CancelToken?, tick: () -> Void) throws {
        let mode = (archive_entry_perm(entry) & 0o777) | 0o600
        let fd = open(path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, mode)
        guard fd >= 0 else { throw ZipError.posix(path, writing: true) }
        defer { close(fd) }
        var buffer: UnsafeRawPointer?
        var size = 0
        var offset: Int64 = 0
        while true {
            if cancel?.isCancelled == true { throw ZipError.cancelled }
            let r = archive_read_data_block(a, &buffer, &size, &offset)
            if r == ARCHIVE_EOF { break }
            guard r >= ARCHIVE_WARN else { throw failure(a, name: archiveName, entry: entry, item: name) }
            if let buffer, size > 0 {
                var done = 0
                while done < size {
                    let n = pwrite(fd, buffer + done, size - done, off_t(offset) + off_t(done))
                    guard n > 0 else { throw ZipError.posix(path, writing: true) }
                    done += n
                }
            }
            tick()
        }
        let mtime = archive_entry_mtime(entry)
        if mtime > 0 {
            var times = [timeval(tv_sec: mtime, tv_usec: 0), timeval(tv_sec: mtime, tv_usec: 0)]
            futimes(fd, &times)
        }
    }

    /// libarchive 오류를 앱이 아는 오류로
    private static func failure(_ a: OpaquePointer, name: String, entry: OpaquePointer?, item: String? = nil) -> ZipError {
        let message = archive_error_string(a).map { String(cString: $0) } ?? "알 수 없는 오류"
        let lower = message.lowercased()
        if lower.contains("encrypt") || lower.contains("passphrase") || (entry.map { archive_entry_is_encrypted($0) != 0 } ?? false) {
            return .archiveEncrypted(item ?? name)
        }
        if let item { return .corrupt("압축 데이터 오류: \(item)") }
        return .corrupt(message)
    }
}
