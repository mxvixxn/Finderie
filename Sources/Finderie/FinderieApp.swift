import AppKit
import SwiftUI
import UserNotifications
import FinderieUI

@main
struct FinderieApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("Finderie", id: "main") {
            MainView(model: appDelegate.model)
                // SwiftUI는 finderie:// 주소와, 함께 연 파일 중 첫 파일을 대리자가 아니라 여기로 보낸다
                .onOpenURL { appDelegate.handleLink($0) }
        }
        // 사용자가 늘리고 줄일 수 있다. 최소 크기는 MainView가 정한다.
        .defaultSize(width: WindowSizing.defaultWidth, height: WindowSizing.defaultHeight)
        .windowResizability(.contentMinSize)
        // 툴바 제목 자리에 고른 도구 이름을 보여 준다
        .windowToolbarStyle(.unified)

        Settings {
            SettingsView(settings: appDelegate.model.settings)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let model = AppModel()
    private lazy var services = ServiceProvider(model: model)
    /// 한 번에 연 파일은 둘로 나뉘어 온다 (handleLink로 첫 파일, application(_:open:)으로 나머지)
    private lazy var opened = OpenBatch { [model] in model.open($0) }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // 창이 만들어지기 전에: 고정 크기 시절에 기억한 창 크기를 한 번만 버린다
        WindowSizing.forgetFixedFrameOnce(.standard)
        // 서비스는 앱이 막 켜질 때 바로 불릴 수 있어서, 창보다 먼저 연결해 둔다
        NSApp.servicesProvider = services
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if Bundle.main.bundleURL.pathExtension == "app" { UNUserNotificationCenter.current().delegate = self }
        NSUpdateDynamicServices()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// 일하는 중에 창을 닫으면 앱은 남아서 하던 일을 마친다. Dock 아이콘을 누르면 창이 다시 열린다.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !model.isWorking }

    /// 일하는 중에 끄려고 하면 먼저 묻고, 끄기로 하면 만들다 만 파일을 치운 뒤에 끈다.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.isWorking else { return .terminateNow }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "아직 작업하는 중이에요"
        alert.informativeText = "지금 끄면 하던 작업을 멈춰요. 이미 끝난 파일은 그대로 남아요."
        alert.addButton(withTitle: "계속 작업하기")
        alert.addButton(withTitle: "멈추고 끄기")
        guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        model.stopAll()
        Task {
            await model.waitUntilIdle(timeout: .seconds(30))
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// Dock 아이콘이나 Finder의 '다음으로 열기'로 들어온 파일: 창에 놓은 것과 똑같이 처리한다.
    /// 창이 있으면 SwiftUI가 첫 파일은 handleLink로 보내고, 여기에는 나머지만 온다 (하나만 열었으면 빈 목록).
    func application(_ application: NSApplication, open urls: [URL]) {
        opened.add(urls.filter(\.isFileURL))
    }

    /// 창이 받은 주소. SwiftUI는 창이 있으면 함께 연 파일 중 첫 파일도 여기로 보낸다.
    /// Finder 확장에서 온 finderie:// 주소는 FinderLink로 비밀 값을 확인한 뒤 처리한다.
    func handleLink(_ url: URL) {
        if url.isFileURL {
            opened.add([url])
            return
        }
        let action: FinderLink.Action
        let items: [URL]
        switch FinderLink.parse(url) {
        case .ignored:
            return
        case .untrusted:
            warn("Finder 메뉴에서 온 요청을 확인하지 못했어요",
                 "Finderie를 새로 설치했거나 옮겼다면 시스템 설정 → 일반 → 로그인 항목 및 확장 프로그램에서 Finderie 확장을 껐다가 다시 켠 뒤 다시 시도해 주세요.")
            return
        case .allMissing(let names):
            warn("고른 파일을 찾을 수 없어요",
                 "\(Self.list(names))이(가) 옮겨지거나 지워졌어요. Finder에서 다시 골라 주세요.")
            return
        case .ok(let a, let urls, let missing):
            action = a
            items = urls
            if !missing.isEmpty {
                warn("일부 파일을 찾을 수 없어요",
                     "\(Self.list(missing))은(는) 옮겨지거나 지워져서 빼고 나머지만 처리해요.")
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        switch action {
        case .prepare: model.prepareNow(items)
        case .shrink: model.shrinkNow(items)
        case .convert: model.convertNow(items)
        case .audio: model.audioNow(items)
        case .compress: model.compressNow(items)
        case .extract: model.extractNow(items)
        }
    }

    private func warn(_ title: String, _ detail: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = detail
        alert.runModal()
    }

    private static func list(_ names: [String]) -> String {
        let shown = names.prefix(3).map { "‘\($0)’" }.joined(separator: ", ")
        return names.count > 3 ? "\(shown) 외 \(names.count - 3)개" : shown
    }

    // MARK: 알림

    /// 앱이 앞에 있어도 알림을 보여 준다. 결과가 보이는 중이면 애초에 알림을 보내지 않는다 (AppModel.announce).
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    /// 알림을 누르면 창을 앞으로 가져와 결과 카드를 보여 준다.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        Task { @MainActor in
            NSApp.activate(ignoringOtherApps: true)
            if let window = NSApp.windows.first(where: { $0.canBecomeMain }) {
                if window.isMiniaturized { window.deminiaturize(nil) }
                window.makeKeyAndOrderFront(nil)
            }
            completionHandler()
        }
    }
}
