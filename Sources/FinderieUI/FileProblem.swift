import Foundation

/// 시스템 오류 번호(errno)를 사람이 이해할 수 있는 원인과 해결 방법으로 바꾼다. 모든 도구가 함께 쓴다.
struct FileProblem {
    private(set) var reason = ""
    private(set) var hint = ""

    /// writing이 nil이면 읽다가 났는지 쓰다가 났는지 모른다. elsewhere는 다른 자리에 저장하는 방법 (도구마다 다르다).
    init(code: Int32, path: String?, writing: Bool?, elsewhere: String) {
        let n = path.map(Self.fileName) ?? "파일"
        let obj = Fmt.quoted(n), subj = Fmt.subject(n)
        let folder = path.map { Fmt.quoted(Self.fileName(($0 as NSString).deletingLastPathComponent), particle: false) } ?? "그 폴더"
        func set(_ why: String, _ how: String) {
            reason = why
            hint = how
        }
        switch code {
        case ENOSPC, EDQUOT:
            var reason = "저장 공간이 부족해요."
            if let path, let free = Self.freeSpace(near: path) { reason += " 남은 공간은 \(Fmt.bytes(free))이에요." }
            set(reason, "필요 없는 파일을 지워 공간을 만들어 보세요. " + elsewhere)
        case EACCES, EPERM:
            if writing == false {
                set("\(obj) 읽을 권한이 없어요.",
                    "Finder에서 정보 가져오기(⌘I)로 권한을 확인하거나, 시스템 설정 → 개인정보 보호 및 보안 → 파일 및 폴더에서 Finderie를 허용해 주세요.")
            } else {
                set("\(folder) 폴더에 쓸 권한이 없어요.",
                    "시스템 설정 → 개인정보 보호 및 보안 → 파일 및 폴더에서 Finderie를 허용하거나, " + elsewhere)
            }
        case ENOENT, ENOTDIR:
            set("\(obj) 찾을 수 없어요. 작업하는 동안 옮겨지거나 지워졌을 수 있어요.",
                "파일이 그 자리에 그대로 있는지 확인하고 다시 시도해 보세요.")
        case EROFS:
            set("읽기 전용 디스크라서 쓸 수 없어요.", elsewhere)
        case EFBIG:
            set("\(subj) 이 디스크에 담을 수 있는 크기를 넘어요.",
                "FAT32(MS-DOS) 형식의 USB 같은 디스크에는 4GB가 넘는 파일을 둘 수 없어요. " + elsewhere)
        case ENAMETOOLONG:
            set("파일 이름이나 경로가 너무 길어요.", "폴더 깊이가 얕은 곳(예: 다운로드 폴더)에서 다시 해 보세요.")
        case EEXIST:
            set("\(subj) 이미 있어서 만들 수 없어요.", "같은 이름의 파일을 옮기거나 이름을 바꾼 뒤 다시 시도해 보세요.")
        case EMFILE, ENFILE:
            set("동시에 열린 파일이 너무 많아요.", "다른 앱을 몇 개 닫고 다시 시도해 보세요.")
        case EIO, ENXIO, ENODEV, ETIMEDOUT, ENETDOWN, ENETUNREACH, EHOSTDOWN, ENOTCONN, ESTALE:
            set("디스크를 \(writing == false ? "읽다가" : "읽고 쓰다가") 오류가 났어요.",
                "외장·네트워크 드라이브라면 연결이 끊기지 않았는지 확인하고 다시 시도해 보세요.")
        default:
            set("\(String(cString: strerror(code))) (오류 \(code))", "잠시 후 다시 시도해 보세요.")
        }
    }

    /// Foundation 오류에서 POSIX 오류 번호와 경로를 꺼낸다.
    static func posixCode(of error: Error) -> (Int32, String?)? {
        let ns = error as NSError
        let path = (ns.userInfo[NSFilePathErrorKey] as? String) ?? (ns.userInfo[NSURLErrorKey] as? URL)?.path
        if ns.domain == NSPOSIXErrorDomain { return (Int32(ns.code), path) }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError, underlying.domain == NSPOSIXErrorDomain {
            return (Int32(underlying.code), path)
        }
        guard ns.domain == NSCocoaErrorDomain else { return nil }
        switch ns.code {
        case NSFileWriteOutOfSpaceError: return (ENOSPC, path)
        case NSFileWriteNoPermissionError, NSFileReadNoPermissionError: return (EACCES, path)
        case NSFileNoSuchFileError, NSFileReadNoSuchFileError: return (ENOENT, path)
        case NSFileWriteVolumeReadOnlyError: return (EROFS, path)
        case NSFileWriteFileExistsError: return (EEXIST, path)
        case NSFileReadTooLargeError: return (EFBIG, path)
        default: return nil
        }
    }

    static func fileName(_ path: String) -> String {
        let n = (path as NSString).lastPathComponent
        return n.isEmpty ? path : n
    }

    private static func freeSpace(near path: String) -> UInt64? {
        var url = URL(fileURLWithPath: path)
        while !FileManager.default.fileExists(atPath: url.path) && url.pathComponents.count > 1 {
            url.deleteLastPathComponent()
        }
        guard let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let free = v.volumeAvailableCapacityForImportantUsage else { return nil }
        return UInt64(max(free, 0))
    }
}
