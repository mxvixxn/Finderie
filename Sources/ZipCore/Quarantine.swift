import Darwin
import Foundation

/// 인터넷에서 받은 파일이라는 macOS의 표시(com.apple.quarantine).
/// 압축 파일에 이 표시가 있으면 푼 파일에도 붙인다. 그래야 안에 든 앱을 처음 열 때 macOS가 확인한다.
enum Quarantine {
    private static let name = "com.apple.quarantine"

    /// archive의 표시를 root와 그 안의 모든 파일·폴더에 붙인다. 표시가 없으면 아무것도 하지 않는다.
    static func copy(from archive: String, to root: String) {
        var value = [UInt8](repeating: 0, count: 4096)
        let length = getxattr(archive, name, &value, value.count, 0, 0)
        guard length > 0 else { return }
        value.removeLast(value.count - length)

        mark(root, value)
        guard let walker = FileManager.default.enumerator(atPath: root) else { return }
        while let rel = walker.nextObject() as? String { mark(root + "/" + rel, value) }
    }

    private static func mark(_ path: String, _ value: [UInt8]) {
        var st = stat()
        guard lstat(path, &st) == 0, st.st_mode & S_IFMT != S_IFLNK else { return }
        if setxattr(path, name, value, value.count, 0, XATTR_NOFOLLOW) == 0 || errno != EACCES { return }
        // 읽기 전용으로 풀린 파일은 잠깐 쓰기를 열어야 붙일 수 있다
        let mode = st.st_mode & 0o7777
        guard chmod(path, mode | S_IWUSR) == 0 else { return }
        setxattr(path, name, value, value.count, 0, XATTR_NOFOLLOW)
        chmod(path, mode)
    }
}
