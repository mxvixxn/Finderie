import AppKit
import SwiftUI

// MARK: - 최근 작업 화면

/// 사이드바의 "최근 작업": 모든 도구가 끝낸 결과를 최근 것부터 보여 준다.
/// 제목은 창 툴바에 나오므로 화면 안에서는 개수와 [기록 지우기]만 둔다.
struct HistoryScreen: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.history.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: AppTab.history.symbol)
                        .font(.system(size: 28, weight: .regular))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text("아직 기록이 없어요").font(.callout).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 160)
                .card()
            } else {
                HStack {
                    Text("최근 \(model.history.count)개").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("기록 지우기") { model.clearHistory() }
                        .buttonStyle(.link)
                        .font(.callout)
                }
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(model.history.enumerated()), id: \.element.id) { i, item in
                            if i > 0 { Divider().padding(.leading, 48) }
                            HistoryRow(item: item, model: model)
                        }
                    }
                }
                .frame(height: min(CGFloat(model.history.count) * 53, 424))
                .card()
            }
        }
    }
}

// MARK: - 기록 한 줄

struct HistoryRow: View {
    let item: HistoryItem
    @ObservedObject var model: AppModel

    private var exists: Bool { FileManager.default.fileExists(atPath: item.path) }

    /// 도구마다 사이드바와 같은 아이콘. 풀기만 결과가 폴더라 폴더 모양.
    private var symbol: String {
        switch item.kind {
        case .compress: return AppTab.zip.symbol
        case .extract: return "folder"
        case .prep: return AppTab.prep.symbol
        case .shrink: return AppTab.shrink.symbol
        case .convert: return AppTab.convert.symbol
        case .audio: return AppTab.audio.symbol
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .foregroundStyle(item.kind == .compress ? Theme.accent : .secondary)
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Text("\(item.detail) · \(Fmt.relative(item.date))").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            IconButton(systemName: "magnifyingglass", label: "Finder에서 보기") {
                model.reveal(URL(fileURLWithPath: item.path))
            }
            .disabled(!exists)
            .opacity(exists ? 1 : 0.35)
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .frame(height: 52)
    }
}
