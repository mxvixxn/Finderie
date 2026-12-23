import SwiftUI

/// 창 왼쪽에 떠 있는 유리 사이드바. 도구를 묶음별로 모아 둔다.
/// 도구가 일하는 중에도 다른 도구로 옮길 수 있고, 일하는 도구는 아이콘 자리에 작은 진행 표시가 돈다.
/// 바탕은 오른쪽 놓는 칸과 같은 유리다 (macOS 26부터 Liquid Glass, 그 이전은 반투명 재질. `glassSurface` 참고)
public struct SidebarView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings

    /// 사이드바가 창 가장자리에서 떨어진 거리
    static let inset: CGFloat = 10
    /// 툴바에서 떨어진 거리
    static let topInset: CGFloat = 8

    public init(model: AppModel) {
        self.model = model
        self.settings = model.settings
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(AppTab.sidebarSections) { section in
                    if let title = section.title {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.top, 10)
                            .padding(.bottom, 2)
                            .accessibilityAddTraits(.isHeader)
                    } else {
                        Spacer().frame(height: 10)
                    }
                    ForEach(section.tabs) { tab in
                        SidebarRow(tab: tab, busy: model.busyTabs.contains(tab), selected: settings.tab == tab) {
                            settings.tab = tab
                        }
                    }
                }
            }
            .padding(6)
        }
        .scrollIndicators(.never)
        .glassSurface(in: RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous))
        .padding([.leading, .bottom], Self.inset)
        .padding(.top, Self.topInset)
    }
}

/// 사이드바 한 줄: 아이콘(일하는 중이면 진행 표시), 이름. 고른 줄은 강조 색 알약으로 표시한다.
struct SidebarRow: View {
    let tab: AppTab
    let busy: Bool
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Group { // 진행 표시를 줄 끝에 붙이면 긴 이름이 잘린다
                    if busy {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(selected ? Theme.accent : .secondary)
                    }
                }
                .frame(width: 18)
                .accessibilityHidden(true)
                Text(tab.title)
                    .font(.body.weight(selected ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background {
                if selected {
                    Capsule()
                        .fill(Theme.accent.opacity(0.16))
                        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5))
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(busy ? "\(tab.title), 진행 중" : tab.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
