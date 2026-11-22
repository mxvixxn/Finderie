import SwiftUI

/// Finder처럼 창 왼쪽에 도구를 모아 둔 사이드바.
/// 도구가 일하는 중에도 다른 도구로 옮길 수 있고, 일하는 도구 줄 끝에는 작은 진행 표시가 붙는다.
public struct SidebarView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings

    public init(model: AppModel) {
        self.model = model
        self.settings = model.settings
    }

    /// List는 선택이 없을 수도 있다고 보지만, 앱은 언제나 도구 하나를 고른 상태다
    private var selection: Binding<AppTab?> {
        Binding(get: { settings.tab }, set: { if let tab = $0 { settings.tab = tab } })
    }

    public var body: some View {
        List(selection: selection) {
            ForEach(AppTab.sidebarSections) { section in
                if let title = section.title {
                    Section(title) { rows(section.tabs) }
                } else {
                    Section { rows(section.tabs) }
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func rows(_ tabs: [AppTab]) -> some View {
        ForEach(tabs) { tab in
            SidebarRow(tab: tab, busy: model.busyTabs.contains(tab))
                .tag(tab)
        }
    }
}

/// 사이드바 한 줄: 아이콘, 이름, 일하는 중이면 진행 표시
struct SidebarRow: View {
    let tab: AppTab
    let busy: Bool

    var body: some View {
        HStack(spacing: 6) {
            Label(tab.title, systemImage: tab.symbol)
            Spacer(minLength: 4)
            if busy {
                ProgressView().controlSize(.small)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(busy ? "\(tab.title), 진행 중" : tab.title)
    }
}
