import SwiftUI

// 모든 도구 화면이 함께 쓰는 부품. 새 화면도 여기 있는 것으로 만든다.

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
        .glassSurface(in: RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous),
                    tint: targeted ? Theme.accent.opacity(0.35) : nil, interactive: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("파일을 놓는 곳")
    }
}

/// 고른 항목 이름과 한 줄 요약. 오른쪽에는 닫기(X)가 온다.
struct ToolHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    let symbol: String
    let trailing: Trailing

    init(title: String, subtitle: String, symbol: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.trailing = trailing()
    }

    init(title: String, subtitle: String, isFolder: Bool, @ViewBuilder trailing: () -> Trailing) {
        self.init(title: title, subtitle: subtitle, symbol: isFolder ? "folder" : "doc", trailing: trailing)
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(Theme.accent)
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).lineLimit(1).truncationMode(.middle)
                Text(subtitle).font(.callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            }
            Spacer(minLength: 4)
            trailing
        }
    }
}

/// 머리줄의 닫기(X). Esc로도 처음 화면으로 돌아간다.
struct CloseButton: View {
    let action: () -> Void

    var body: some View {
        IconButton(systemName: "xmark", label: "처음으로", filled: true, action: action)
            .keyboardShortcut(.cancelAction)
    }
}

/// 검사하거나 목록을 읽는 동안의 카드
struct LoadingCard: View {
    var body: some View {
        ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 80).card()
    }
}

/// 진행 막대, 지금 다루는 파일, [멈추기]. 퍼센트는 머리줄에 쓴다.
struct WorkingRows: View {
    let value: Double
    let name: String
    /// 크기 · 속도 · 남은 시간 (압축 · 풀기)
    var detail: String? = nil
    let stop: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ProgressBar(value: value)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name.isEmpty ? " " : name).truncationMode(.middle)
                    if let detail { Text(detail).monospacedDigit() }
                }
                .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button("멈추기", action: stop).glassButton().controlSize(.small)
            }
        }
    }
}

/// 고르는 화면의 옵션 카드 한 줄: 왼쪽에 이름(과 설명), 오른쪽에 고르는 것
struct OptionRow<Control: View>: View {
    let title: String
    var note: String? = nil
    var warns = false
    @ViewBuilder let control: () -> Control

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body)
                if let note {
                    Text(note).font(.subheadline).foregroundStyle(warns ? AnyShapeStyle(Theme.warning) : AnyShapeStyle(.secondary))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            control()
                .labelsHidden()
                .fixedSize()
        }
        .padding(.horizontal, Theme.cardInset)
        .padding(.vertical, 6)
        .frame(minHeight: 44)
    }
}

/// 보여 줄 것이 없을 때. 잘못된 것도 끝난 것도 아니라서 초록 체크나 경고 대신 도구 아이콘을 흐리게 쓴다.
struct EmptyCard: View {
    let symbol: String
    let title: String
    let text: String

    var body: some View {
        ResultCard(symbol: symbol, tint: .secondary, title: title) { Text(text) }
    }
}

/// 실패 카드: 무엇이 왜 안 됐는지, 어떻게 하면 되는지, [닫기]와 다시 해 볼 단추.
struct FailureCard<Extra: View, Buttons: View>: View {
    let title: String
    let reason: String
    var location: String?
    let hint: String
    /// 남은 파일이 어떻게 됐는지 (압축 · 풀기)
    var note: String?
    let extra: Extra
    let buttons: Buttons

    init(title: String, reason: String, location: String? = nil, hint: String, note: String? = nil,
         @ViewBuilder extra: () -> Extra, @ViewBuilder buttons: () -> Buttons) {
        self.title = title
        self.reason = reason
        self.location = location
        self.hint = hint
        self.note = note
        self.extra = extra()
        self.buttons = buttons()
    }

    var body: some View {
        ResultCard(symbol: "exclamationmark.triangle.fill", tint: Theme.warning, title: title,
                   border: Theme.warning.opacity(0.35)) {
            Text(reason).foregroundStyle(.primary)
            if let location {
                Text(location)
                    .font(.caption.monospaced())
                    .lineLimit(1).truncationMode(.middle)
                    .help(location)
                    .textSelection(.enabled)
            }
        } content: {
            extra
            VStack(alignment: .leading, spacing: 6) {
                Text("이렇게 해 보세요").font(.callout.weight(.semibold))
                Text(hint).font(.callout).fixedSize(horizontal: false, vertical: true)
                if let note { Text(note).font(.callout).foregroundStyle(.secondary) }
            }
            .multilineTextAlignment(.leading) // 여러 줄 안내는 왼쪽 정렬이 읽기 쉽다
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            HStack(spacing: 8) { buttons }.controlSize(.large)
        }
    }
}

/// 압축 · 풀기 말고 다른 도구의 실패 카드.
/// 고른 내용이 남아 있으면 [다시 고르기]로 돌아가고, 처음 단계에서 막혔으면 [다시 시도]한다.
struct ToolFailureCard: View {
    let title: String
    let failure: ToolFailure
    let close: () -> Void
    var again: (label: String, action: () -> Void)?

    static let choose = "다시 고르기"
    static let retry = "다시 시도"

    var body: some View {
        FailureCard(title: failure.title ?? title, reason: failure.reason, location: failure.location, hint: failure.hint) {
            EmptyView()
        } buttons: {
            FailureButtons(close: close, again: again)
        }
    }
}

/// 실패 카드의 단추: 다시 해 볼 수 있으면 그쪽이 주 단추, 없으면 [닫기]가 주 단추
struct FailureButtons: View {
    let close: () -> Void
    var again: (label: String, action: () -> Void)?
    var disabled = false
    /// Esc로 닫기. 작업 카드는 여러 장이 쌓이므로 쓰지 않는다
    var escCloses = true

    var body: some View {
        if let again {
            Button("닫기", action: close).keyboardShortcut(escCloses ? .cancelAction : nil).glassButton()
            Button(action: again.action) { ProminentLabel(again.label) }
                .glassButton(prominent: true)
                .disabled(disabled)
        } else {
            Button(action: close) { ProminentLabel("닫기") }.keyboardShortcut(escCloses ? .cancelAction : nil).glassButton(prominent: true)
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
    var border: Color?
    let details: Details
    let content: Content

    init(symbol: String, tint: Color, title: String,
         close: (label: String, action: () -> Void)? = nil, border: Color? = nil,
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
        .padding(.horizontal, close == nil ? Theme.cardInset : 40)
        .padding(.vertical, Theme.cardInset)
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
         close: (label: String, action: () -> Void)? = nil, border: Color? = nil,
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
