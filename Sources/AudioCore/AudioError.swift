import Foundation

/// 소리 파일을 열거나 자르지 못한 까닭. 문구는 화면에 그대로 보인다.
public enum AudioError: LocalizedError, Equatable {
    /// mp3 · wav가 아님
    case notAudio
    /// mp3 프레임을 찾지 못함 (손상, Layer III가 아님, free-format 비트레이트)
    case unreadableMP3
    /// PCM · 실수가 아닌 wav (ADPCM, µ-law 등) 또는 RIFF가 아님
    case unsupportedWAV

    public var errorDescription: String? {
        switch self {
        case .notAudio: return "mp3나 wav 파일을 놓아 주세요"
        case .unreadableMP3: return "이 mp3는 읽을 수 없어요"
        case .unsupportedWAV: return "이 wav 형식은 자를 수 없어요"
        }
    }
}
