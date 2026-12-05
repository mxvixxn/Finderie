import CoreGraphics
import Foundation

/// 메인 창 크기. 사용자가 늘리고 줄일 수 있고, 바꾼 크기는 macOS가 기억한다.
public enum WindowSizing {
    /// 이보다 작게는 못 줄인다 (모든 도구 화면이 안 잘리는 크기)
    public static let minWidth: CGFloat = 660
    public static let minHeight: CGFloat = 420
    /// 기억한 크기가 없을 때 처음 여는 크기
    public static let defaultWidth: CGFloat = 820
    public static let defaultHeight: CGFloat = 560

    /// macOS가 창 id "main"의 위치 · 크기를 저장하는 키
    static let frameKey = "NSWindow Frame main"
    static let resetDoneKey = "didForgetFixedWindowFrame"

    /// 창이 650 폭으로 고정이던 때 저장된 크기를 처음 한 번만 지운다.
    /// 그래야 업데이트한 앱도 새 기본 크기로 열리고, 그다음부터는 사용자가 바꾼 크기를 따른다. 지웠으면 true.
    @discardableResult
    public static func forgetFixedFrameOnce(_ defaults: UserDefaults) -> Bool {
        guard !defaults.bool(forKey: resetDoneKey) else { return false }
        defaults.removeObject(forKey: frameKey)
        defaults.set(true, forKey: resetDoneKey)
        return true
    }
}
