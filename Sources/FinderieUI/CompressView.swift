import SwiftUI
import ZipCore

// MARK: - 상태

/// 압축 전에 옵션을 확인하는 카드의 상태. [압축]을 누르면 작업이 된다.
@MainActor
final class CompressDraft: ObservableObject {
    let urls: [URL]
    @Published private(set) var output: URL
    /// 저장 창에서 이미 있는 파일을 바꾸겠다고 했는지
    private(set) var replacesOutput = false
    @Published var counts: FileStats.Counts?

    init(urls: [URL]) {
        self.urls = urls
        self.output = ZipWriter.suggestedOutputURL(for: urls)
    }

    /// 저장 창에서 고른 자리. 그때 있던 파일은 저장 창이 바꿀지 물어봤으니 바꿔도 되고, 나중에 생긴 파일은 지킨다.
    func pick(_ url: URL) {
        output = url
        replacesOutput = FileManager.default.fileExists(atPath: url.path)
    }

    func measure(excludeMacFiles: Bool) {
        counts = nil
        let urls = urls
        Task.detached(priority: .userInitiated) {
            let c = FileStats.measure(urls, excludeMacFiles: excludeMacFiles)
            await MainActor.run { self.counts = c }
        }
    }

    var summary: String {
        guard let c = counts else { return "크기를 세는 중…" }
        var parts: [String] = []
        if c.folders > 0 { parts.append("폴더 \(c.folders)개") }
        parts.append("파일 \(c.files)개")
        parts.append(Fmt.bytes(c.bytes))
        return parts.joined(separator: " · ")
    }
}

// MARK: - 화면

struct CompressConfirmView: View {
    @ObservedObject var draft: CompressDraft
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings

    init(draft: CompressDraft, model: AppModel) {
        self.draft = draft
        self.model = model
        self.settings = model.settings
    }

    var body: some View {
        ToolHeader(title: draft.output.lastPathComponent, subtitle: draft.summary, symbol: AppTab.zip.symbol) {
            CloseButton { model.compressDraft = nil }
        }

        VStack(spacing: 0) {
            OptionRow(title: "한글 이름") {
                Picker("한글 이름", selection: $settings.nameEncoding) {
                    ForEach(NameEncoding.allCases) { Text($0.shortTitle).tag($0) }
                }
                .help(settings.nameEncoding.detail)
            }
            Divider().padding(.leading, Theme.cardInset)
            OptionRow(title: "속도") {
                Picker("속도", selection: $settings.level) {
                    ForEach(CompressionLevel.allCases) { Text($0.title).tag($0) }
                }
                .help("빠르게는 크기가 조금 크고, 최대 압축은 조금 느려요")
            }
            Divider().padding(.leading, Theme.cardInset)
            OptionRow(title: "Mac 숨김 파일 빼기") {
                Toggle("Mac 숨김 파일 빼기", isOn: $settings.excludeMacFiles)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .help(".DS_Store, ._파일, __MACOSX처럼 Windows에서 쓸모없는 파일을 빼요")
            }
            Divider().padding(.leading, Theme.cardInset)
            OptionRow(title: "저장 위치") {
                Button("\(FileProblem.fileName(draft.output.deletingLastPathComponent().path))…") {
                    if let picked = Panels.pickSaveURL(suggested: draft.output) { draft.pick(picked) }
                }
                .help(draft.output.path)
            }
        }
        .pickerStyle(.menu)
        .card()
        .onChange(of: settings.excludeMacFiles) { _, on in draft.measure(excludeMacFiles: on) }
    }
}

/// 아래에 고정된 주 버튼: 압축
struct CompressActions: View {
    @ObservedObject var draft: CompressDraft
    let model: AppModel

    var body: some View {
        Button {
            model.compressFromDraft(draft)
        } label: {
            Text("압축").frame(maxWidth: .infinity)
        }
        .keyboardShortcut(.defaultAction)
        .glassButton(prominent: true)
        .help("\(draft.output.lastPathComponent) 파일을 만들어요. 원본은 그대로예요")
    }
}
