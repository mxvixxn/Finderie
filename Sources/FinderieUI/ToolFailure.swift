import AudioCore
import Foundation
import ZipCore

/// 도구가 일을 마치지 못한 까닭과 해결 방법. 모든 도구의 실패 카드(`FailureCard`)가 이 내용을 보여 준다.
/// (압축 · 풀기는 작업마다 따로 다루므로 `Job.Failure`를 쓰지만 시스템 오류 설명은 같은 것을 쓴다)
struct ToolFailure: Equatable {
    /// "‘자료’를 줄이지 못했어요" 대신 쓸 제목 (파일 하나의 문제가 아닐 때)
    var title: String?
    var reason: String
    var hint: String
    /// 막힌 파일이나 폴더 (카드에 작게 보여 준다)
    var location: String?

    static let tryLater = "잠시 후 다시 시도해 보세요."
    /// 파일을 여는 단계에서 원인을 모를 때
    static let checkFile = "파일이 그 자리에 그대로 있는지 확인하고 다시 시도해 보세요."

    init(title: String? = nil, reason: String, hint: String = tryLater, location: String? = nil) {
        self.title = title
        self.reason = reason
        self.hint = hint
        self.location = location
    }

    /// 오류를 원인과 해결 방법으로 바꾼다. 원인을 모르면 오류 문구를 그대로 보여 주고 hint를 쓴다.
    @MainActor
    init(_ error: Error, hint: String = tryLater) {
        self.init(reason: error.localizedDescription, hint: hint)
        switch error {
        case let e as AudioError:
            switch e {
            case .notAudio: self.hint = "다른 형식이면 mp3나 wav로 바꾼 뒤 열어 보세요."
            case .unreadableMP3: self.hint = "파일이 손상됐을 수 있어요. 다시 받거나 다른 앱에서 mp3로 다시 저장해 보세요."
            case .unsupportedWAV: self.hint = "다른 앱에서 PCM 방식 wav나 mp3로 다시 저장한 뒤 열어 보세요."
            }
        case let e as SendPrep.Failure:
            if let code = e.code { use(code: code, path: e.path, writing: nil) }
        case ZipError.io(let path, let code, let writing):
            use(code: code, path: path, writing: writing)
        case ZipError.notEnoughSpace:
            use(code: ENOSPC, path: nil, writing: true)
        default:
            if let (code, path) = FileProblem.posixCode(of: error) { use(code: code, path: path, writing: nil) }
        }
    }

    private mutating func use(code: Int32, path: String?, writing: Bool?) {
        var writing = writing
        // 권한 오류는 있는 파일을 못 읽는 것인지, 그 폴더에 못 쓰는 것인지 확인해서 맞는 쪽을 알려 준다
        if writing == nil, code == EACCES || code == EPERM, let path, access(path, F_OK) == 0, access(path, R_OK) != 0 { writing = false }
        let problem = FileProblem(code: code, path: path, writing: writing,
                                  elsewhere: "파일을 다른 폴더나 디스크로 옮긴 뒤 다시 시도해 보세요.")
        reason = problem.reason
        hint = problem.hint
        location = path
    }
}

extension ToolFailure: ExpressibleByStringLiteral {
    init(stringLiteral value: String) { self.init(reason: value) }
}
