import AppKit
import UserNotifications

/// 작업이 끝났을 때 macOS 알림 센터에 결과를 띄운다.
/// 처음 쓸 때 한 번 허용을 묻고, 사용자가 거절하면 조용히 아무것도 하지 않는다.
/// 알림을 누르면 앱 대리자(AppDelegate)가 Finderie 창을 앞으로 가져온다.
@MainActor
public enum Notifier {
    /// .app 묶음으로 실행될 때만 쓸 수 있다 (swift run이나 화면 확인 도구에서는 알림 센터가 없다)
    private static var available: Bool { Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app" }

    /// 앱이 앞에 있고 창도 열려 있는지 (작업 중에 창만 닫아 두었을 수 있다)
    @MainActor static var appIsWatched: Bool {
        guard let app = NSApp else { return true }
        return app.isActive && app.windows.contains { $0.isVisible && $0.canBecomeMain }
    }

    static func post(title: String, body: String, isProblem: Bool = false) {
        guard available else { return }
        let center = UNUserNotificationCenter.current()
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if isProblem { content.sound = .default }
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        Task {
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            try? await center.add(request)
        }
    }
}
