import SwiftUI

/// 도구 화면 아래에 고정된 자리: 도구의 주 버튼 줄, 그 아래 상태 알약.
/// 목록이 길어도 주 버튼은 늘 같은 자리에 보이고 알약에 가리지 않는다.
public struct BottomBar: View {
    @ObservedObject var model: AppModel
    /// 주 버튼 줄이 있을 때 이 막대가 덮는 높이 (없으면 0). 스크롤한 내용은 이 앞에서 사라진다 (`fadeUnderBars`)
    @Binding var covered: CGFloat
    @State private var height: CGFloat = 0
    @State private var actionsHeight: CGFloat = 0

    public init(model: AppModel, covered: Binding<CGFloat> = .constant(0)) {
        self.model = model
        self._covered = covered
    }

    public var body: some View {
        VStack(spacing: 0) {
            // 버튼이 없는 화면에서도 높이(0)를 재도록 빈 묶음으로 감싼다
            VStack(spacing: 0) { ToolActions(model: model, settings: model.settings) }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { actionsHeight = $0 }
            StatusPill(model: model)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .onChange(of: actionsHeight > 0 ? height : 0, initial: true) { _, value in covered = value }
    }
}

/// 지금 화면의 주 버튼 줄. 고를 것이 있는 화면에서만 나온다.
private struct ToolActions: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings

    var body: some View {
        switch settings.tab {
        case .prep: if let prep = model.prep { row { PrepActions(prep: prep, model: model) } }
        case .shrink: if let shrink = model.shrink { row { ShrinkActions(shrink: shrink) } }
        case .convert: if let convert = model.convert { row { ConvertActions(convert: convert, settings: settings) } }
        case .audio: if let audio = model.audio { row { AudioActions(audio: audio) } }
        case .zip:
            if let preview = model.preview {
                row { PreviewActions(preview: preview, model: model) }
            } else if let draft = model.compressDraft {
                row { CompressActions(draft: draft, model: model) }
            }
        case .history: EmptyView()
        }
    }

    private func row(@ViewBuilder _ content: () -> some View) -> some View {
        // 여백은 내용이 있을 때만 붙어야 해서 Group으로 안쪽 뷰마다 준다
        Group(content: content)
            .controlSize(.large)
            .padding(.horizontal, ToolDetail.sideMargin)
            .padding(.bottom, 10)
    }
}

/// 주 버튼을 누를 수 없는 이유
struct ActionHint: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.subheadline).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .center)
    }
}
