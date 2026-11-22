import Foundation

/// Finder 확장(FinderieExtension.appex)이 보낸 finderie://prepare|shrink|convert|compress|extract?token=…&path=… 주소를 해석한다.
/// 확장이 자기 샌드박스 컨테이너에 저장해 둔 비밀 값과 맞을 때만 받아들인다.
/// 그래서 웹사이트 같은 다른 곳이 이 주소를 열어도 아무 일도 일어나지 않는다.
enum FinderLink {
    enum Action { case prepare, shrink, convert, audio, compress, extract }

    static let scheme = "finderie"
    private static let extensionID = "com.mxvixxn.finderie.finder"

    enum Outcome {
        /// 처리할 파일들. missing은 고를 때 있었지만 지금은 없는 경로들
        case ok(Action, [URL], missing: [String])
        /// 비밀 값이 맞지 않음 (확장이 보낸 게 아니거나 확장 설정이 꼬임)
        case untrusted
        /// 고른 파일이 하나도 없음
        case allMissing([String])
        /// Finderie 주소가 아님 (모르는 동작 등) — 조용히 무시
        case ignored
    }

    static func parse(_ url: URL) -> Outcome {
        guard url.scheme == scheme,
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return .ignored }
        let action: Action
        switch comps.host {
        case "prepare": action = .prepare
        case "shrink": action = .shrink
        case "convert": action = .convert
        case "audio": action = .audio
        case "compress": action = .compress
        case "extract": action = .extract
        default: return .ignored
        }
        let items = comps.queryItems ?? []
        guard let token = items.first(where: { $0.name == "token" })?.value, isValid(token) else { return .untrusted }
        let paths = items.filter { $0.name == "path" }.compactMap(\.value)
        let urls = paths.map { URL(fileURLWithPath: $0) }
        let present = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        let missing = urls.filter { !FileManager.default.fileExists(atPath: $0.path) }.map(\.lastPathComponent)
        if present.isEmpty { return .allMissing(missing) }
        return .ok(action, present, missing: missing)
    }

    private static func isValid(_ token: String) -> Bool {
        let file = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers/\(extensionID)/Data/Library/Application Support/Finderie/finder-token")
        guard let expected = try? String(contentsOf: file, encoding: .utf8), expected.count >= 32 else { return false }
        // 길이가 같을 때 끝까지 비교 (앞부분만 보고 빨리 끝나지 않게)
        let a = Array(token.utf8), b = Array(expected.utf8)
        guard a.count == b.count else { return false }
        return zip(a, b).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }
}
