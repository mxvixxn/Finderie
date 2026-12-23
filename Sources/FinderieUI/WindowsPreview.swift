import SwiftUI
import ZipCore

/// 보내기 준비 보고서에서 여는 창: 받는 사람의 Windows 탐색기에 보일 모양.
/// "고친 뒤"는 지금 켠 고치기로 고쳤을 때, "고치지 않으면"은 그대로 보냈을 때의 모양이다.
struct WindowsPreviewSheet: View {
    let report: SendPrep.Report
    let fixes: Set<SendPrep.Fix>
    @State private var fixed = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let after = SendPrep.windowsView(report, fixes: fixes)
        let top = fixed ? after : SendPrep.windowsView(report, fixes: [])
        let afterByID = Self.flatten(after)
        // 폴더 하나를 골랐으면 탐색기에서 그 폴더를 연 모양으로 (안쪽부터 바로 보인다)
        let opened = top.count == 1 && top[0].children != nil ? top[0] : nil
        let shown = opened?.children ?? top

        VStack(spacing: 0) {
            HStack {
                Text("Windows에서 보일 모양").font(.headline)
                Spacer()
                Picker("보기", selection: $fixed) {
                    Text("고친 뒤").tag(true)
                    Text("고치지 않으면").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            .padding(16)

            addressBar(opened?.name)
                .padding(.horizontal, 16)
                .padding(.bottom, 10)

            Table(shown, children: \.children) {
                TableColumn("이름") { item in
                    HStack(spacing: 6) {
                        Image(systemName: item.isFolder ? "folder.fill" : "doc")
                            .foregroundStyle(item.isFolder ? Color.yellow : .secondary)
                            .accessibilityHidden(true)
                        Text(item.name)
                            .foregroundStyle(highlight(item, afterByID) ? (fixed ? Theme.accent : Theme.warning) : .primary)
                            .strikethrough(item.removed)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .opacity(item.removed ? 0.5 : 1)
                    .help(item.name)
                }
                .width(min: 160, ideal: 230)
                TableColumn(fixed ? "바뀌는 점" : "문제") { item in
                    Text(note(item, afterByID))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(note(item, afterByID))
                }
                .width(min: 110, ideal: 150)
                TableColumn("유형") { item in
                    Text(SendPrep.windowsType(item)).foregroundStyle(.secondary)
                }
                .width(min: 70, ideal: 90)
                TableColumn("크기") { item in
                    Text(item.size.map(SendPrep.windowsSize) ?? "")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 60, ideal: 70)
            }
            .monospacedDigit()

            HStack {
                Text(fixed ? "파란 이름은 바뀌는 이름, 흐린 줄은 빠지는 Mac 숨김 파일이에요"
                           : "주황 이름은 Windows에서 문제가 되는 이름이에요")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button { dismiss() } label: { ProminentLabel("닫기") }
                    .keyboardShortcut(.defaultAction)
                    .glassButton(prominent: true)
            }
            .padding(16)
        }
        // 가장 작은 창(660 × 420) 안에도 들어가는 크기
        .frame(width: 620, height: 400)
    }

    /// 탐색기 위쪽의 뒤로 · 앞으로 · 위로 단추와 주소 칸 흉내
    private func addressBar(_ folder: String?) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 14) {
                Image(systemName: "arrow.left")
                Image(systemName: "arrow.right")
                Image(systemName: "arrow.up")
            }
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
            HStack(spacing: 6) {
                Image(systemName: "desktopcomputer").accessibilityHidden(true)
                Text("내 PC  ›  다운로드" + (folder.map { "  ›  \($0)" } ?? ""))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
            }
            .font(.callout)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.hairline.opacity(3)))
        }
    }

    private func highlight(_ item: SendPrep.WindowsItem, _ after: [String: SendPrep.WindowsItem]) -> Bool {
        if fixed { return item.renamed }
        guard let fixedItem = after[item.id] else { return false }
        return item.renamed || fixedItem.renamed || fixedItem.removed
    }

    private func note(_ item: SendPrep.WindowsItem, _ after: [String: SendPrep.WindowsItem]) -> String {
        if fixed {
            if item.removed { return "빠져요" }
            return item.renamed ? "원래: \(item.original)" : ""
        }
        guard let fixedItem = after[item.id] else { return "" }
        if item.renamed { return "한글이 흩어져 보여요" }
        if fixedItem.removed { return "Mac 숨김 파일" }
        if fixedItem.renamed { return "쓸 수 없는 이름" }
        return ""
    }

    private static func flatten(_ items: [SendPrep.WindowsItem]) -> [String: SendPrep.WindowsItem] {
        var out: [String: SendPrep.WindowsItem] = [:]
        func walk(_ list: [SendPrep.WindowsItem]) {
            for item in list {
                out[item.id] = item
                if let children = item.children { walk(children) }
            }
        }
        walk(items)
        return out
    }
}
