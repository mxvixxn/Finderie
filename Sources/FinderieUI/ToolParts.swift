import SwiftUI

// 보내기 준비 · 용량 줄이기 탭이 함께 쓰는 부품

/// 파일을 놓는 큰 칸. 끌고 들어오면 무엇을 할지 크게 보여 준다.
struct ToolDropWell<Glyph: View>: View {
    @ObservedObject var model: AppModel
    let targetedSymbol: String
    let targetedTitle: String
    let title: String
    @ViewBuilder let glyph: () -> Glyph

    private var targeted: Bool { model.isDropTargeted }

    var body: some View {
        VStack(spacing: 10) {
            if targeted {
                Image(systemName: targetedSymbol)
                    .font(.system(size: 40, weight: .regular))
                    .foregroundStyle(Theme.accent)
                    .frame(height: 64)
                    .accessibilityHidden(true)
                Text(targetedTitle).font(.title2.weight(.semibold)).foregroundStyle(Theme.accent)
                Text(model.dragInfo?.summary ?? " ").font(.body).foregroundStyle(.secondary)
            } else {
                glyph()
                Text(title).font(.title3.weight(.semibold))
                Button("파일 선택…") { model.chooseFiles() }
                    .buttonStyle(.link)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: 232, maxHeight: .infinity) // 남는 높이를 채운다
        .glassSurface(in: RoundedRectangle(cornerRadius: 16, style: .continuous),
                    tint: targeted ? Theme.accent.opacity(0.35) : nil, interactive: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("파일을 놓는 곳")
    }
}

/// 내용만큼 크다가, 창이 짧으면 남는 높이까지만 차지하고 스크롤된다.
/// (화면마다 이것 하나만 쓴다: 스크롤 안에 스크롤을 겹치지 않는다)
struct FitScrollView<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        ScrollView {
            content()
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .frame(maxHeight: contentHeight > 0 ? contentHeight : .infinity)
    }
}

/// 고른 항목 이름과 한 줄 요약
struct ToolHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    let isFolder: Bool
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: isFolder ? "folder" : "doc")
                .font(.title3)
                .foregroundStyle(Theme.accent)
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).lineLimit(1).truncationMode(.middle)
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            trailing()
        }
    }
}

struct ToolFailureCard<Actions: View>: View {
    let title: String
    let message: String
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        ResultCard(symbol: "exclamationmark.triangle.fill", tint: Theme.warning, title: title) {
            Text(message)
        } content: {
            HStack { actions() }.glassButton().controlSize(.large)
        }
    }
}

/// 완료 · 실패 · 빈 상태 블록: 아이콘이 위, 제목 · 설명 · 내용이 가운데, 닫기(X)는 오른쪽 위 구석.
/// 여러 줄 문단(실패 안내 상자 등)은 내용 쪽에서 왼쪽 정렬을 다시 건다.
struct ResultCard<Details: View, Content: View>: View {
    let symbol: String
    let tint: Color
    let title: String
    var close: (label: String, action: () -> Void)?
    var border: Color
    let details: Details
    let content: Content

    init(symbol: String, tint: Color, title: String,
         close: (label: String, action: () -> Void)? = nil, border: Color = Theme.hairline,
         @ViewBuilder details: () -> Details, @ViewBuilder content: () -> Content) {
        self.symbol = symbol
        self.tint = tint
        self.title = title
        self.close = close
        self.border = border
        self.details = details()
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.title)
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
                VStack(spacing: 3) {
                    Text(title).font(.headline)
                    details.font(.callout).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            content
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        // 닫기 버튼 자리만큼 양쪽을 띄워서 가운데가 한쪽으로 밀리지 않게
        .padding(.horizontal, close == nil ? 16 : 40)
        .padding(.vertical, 16)
        .overlay(alignment: .topTrailing) {
            if let close {
                IconButton(systemName: "xmark", label: close.label, filled: true, action: close.action)
                    .padding(12)
            }
        }
        .card(border: border)
    }
}

extension ResultCard where Content == EmptyView {
    init(symbol: String, tint: Color, title: String,
         close: (label: String, action: () -> Void)? = nil, border: Color = Theme.hairline,
         @ViewBuilder details: () -> Details) {
        self.init(symbol: symbol, tint: tint, title: title, close: close, border: border,
                  details: details, content: { EmptyView() })
    }
}

/// 결과 파일 칩과 "Finder에서 보기 · 공유…" 버튼. 완료 카드들이 함께 쓴다.
struct ResultActions: View {
    let url: URL
    let isZip: Bool
    var symbol: String? = nil
    let model: AppModel

    var body: some View {
        VStack(spacing: 14) {
            ResultChip(url: url, isZip: isZip, symbol: symbol)
            HStack(spacing: 8) {
                Button {
                    model.reveal(url)
                } label: {
                    Label("Finder에서 보기", systemImage: "magnifyingglass")
                }
                .glassButton(prominent: true)
                .tint(Theme.accent)
                .controlSize(.large)

                ShareLink(item: url) {
                    Label("공유…", systemImage: "square.and.arrow.up")
                }
                .glassButton()
                .controlSize(.large)
            }
        }
    }
}

/// 묶음 줄 오른쪽의 "8 ›": 눌러서 파일 목록을 펼친다
struct DisclosureCount: View {
    let count: Int
    @Binding var expanded: Bool

    var body: some View {
        Button {
            expanded.toggle()
        } label: {
            HStack(spacing: 4) {
                Text("\(count)")
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .rotationEffect(.degrees(expanded ? 90 : 0))
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(expanded ? "파일 목록 접기" : "파일 \(count)개 보기")
    }
}
