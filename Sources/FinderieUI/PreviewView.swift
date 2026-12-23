import AppKit
import SwiftUI
import ZipCore

// MARK: - 미리보기 상태

/// ZIP 안의 한 줄 (폴더 구조를 펼친 순서)
struct PreviewRow: Identifiable {
    enum Kind { case folder, image, file }
    let id: Int
    let name: String
    let depth: Int
    let kind: Kind
    let size: UInt64
    let childCount: Int
}

@MainActor
final class PreviewModel: ObservableObject {
    enum DestinationChoice: Equatable {
        case preset(ExtractDestination)
        case custom(URL)
    }

    let zip: URL
    @Published var decoding: NameDecoding = .auto
    @Published var rows: [PreviewRow] = []
    @Published var hiddenCount = 0
    @Published var detected: ZipReader.DetectedEncoding = .ascii
    @Published var fileCount = 0
    @Published var totalSize: UInt64 = 0
    @Published var loading = true
    /// 목록을 읽지 못한 까닭
    @Published var failure: Job.Failure?
    @Published var destinationChoice: DestinationChoice
    /// 암호가 걸린 항목이 있으면 풀기 전에 암호를 받는다
    @Published var encrypted = false
    @Published var password = ""
    let archiveSize: UInt64

    init(zip: URL, destination: ExtractDestination) {
        self.zip = zip
        destinationChoice = .preset(destination)
        archiveSize = UInt64((try? zip.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    func load() {
        loading = true
        failure = nil
        let zip = zip
        let decoding = decoding
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let entries = try ZipReader.entries(of: zip, decoding: decoding)
                let tree = PreviewTree.build(entries)
                await self?.show(tree)
            } catch {
                await self?.show(error: error)
            }
        }
    }

    private func show(_ tree: PreviewTree.Result) {
        rows = tree.rows
        hiddenCount = tree.hidden
        detected = tree.encoding
        fileCount = tree.files
        totalSize = tree.bytes
        encrypted = tree.encrypted
        failure = nil
        loading = false
    }

    private func show(error: Error) {
        failure = AppModel.failure(for: error, job: Job(kind: .extract, inputs: [zip], target: nil))
        loading = false
    }

    func setDecoding(_ d: NameDecoding) {
        guard d != decoding else { return }
        decoding = d
        load()
    }

    var destinationTitle: String {
        switch destinationChoice {
        case .preset(let d): return d.title
        case .custom(let url): return url.lastPathComponent
        }
    }
}

/// ZIP 항목 목록을 폴더 구조로 정리한다.
enum PreviewTree {
    struct Result {
        var rows: [PreviewRow] = []
        var hidden = 0
        var encoding: ZipReader.DetectedEncoding = .ascii
        var files = 0
        var bytes: UInt64 = 0
        var encrypted = false
    }

    private final class Node {
        let name: String
        var isFolder: Bool
        var size: UInt64 = 0
        var children: [String: Node] = [:]
        init(name: String, isFolder: Bool) { self.name = name; self.isFolder = isFolder }
        var fileCount: Int { isFolder ? children.values.reduce(0) { $0 + $1.fileCount } : 1 }
    }

    static let maxRows = 400
    /// 이보다 깊이 든 파일은 개수만 센다. 이름 하나로 수만 단계를 만든 ZIP도 있어서, 끝까지 따라가면 앱이 꺼진다.
    static let maxDepth = 100
    private static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "gif", "heic", "heif", "webp", "tif", "tiff", "bmp"]

    static func build(_ entries: [ZipReader.Entry]) -> Result {
        let root = Node(name: "", isFolder: true)
        var counts: [ZipReader.DetectedEncoding: Int] = [:]
        var result = Result()
        for e in entries {
            let parts = e.name.replacingOccurrences(of: "\\", with: "/").split(separator: "/").map(String.init)
            if parts.isEmpty || parts.contains(where: { $0 == "__MACOSX" || $0 == ".DS_Store" || $0.hasPrefix("._") }) { continue }
            counts[e.encoding, default: 0] += 1
            if e.isEncrypted && !e.isDirectory { result.encrypted = true }
            if parts.count > maxDepth {
                if !e.isDirectory { result.files += 1; result.bytes += e.size; result.hidden += 1 }
                continue
            }
            var node = root
            for (i, part) in parts.enumerated() {
                let last = i == parts.count - 1
                let folder = !last || e.isDirectory
                if let next = node.children[part] {
                    node = next
                } else {
                    let next = Node(name: part, isFolder: folder)
                    node.children[part] = next
                    node = next
                }
            }
            if !e.isDirectory {
                node.size = e.size
                result.files += 1
                result.bytes += e.size
            }
        }
        result.encoding = counts.filter { $0.key != .ascii }.max { $0.value < $1.value }?.key ?? .ascii

        var id = 0
        func walk(_ node: Node, depth: Int) {
            let sorted = node.children.values.sorted {
                if $0.isFolder != $1.isFolder { return $0.isFolder }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
            for child in sorted {
                if result.rows.count >= maxRows { result.hidden += child.isFolder ? child.fileCount : 1; continue }
                let ext = (child.name as NSString).pathExtension.lowercased()
                let kind: PreviewRow.Kind = child.isFolder ? .folder : (imageExtensions.contains(ext) ? .image : .file)
                result.rows.append(PreviewRow(id: id, name: child.name, depth: depth, kind: kind,
                                              size: child.size, childCount: child.isFolder ? child.fileCount : 0))
                id += 1
                if child.isFolder { walk(child, depth: depth + 1) }
            }
        }
        walk(root, depth: 0)
        return result
    }
}

// MARK: - 미리보기 화면

struct PreviewView: View {
    @ObservedObject var preview: PreviewModel
    @ObservedObject var model: AppModel

    var body: some View {
        if let f = preview.failure {
            FailureCard(title: "\(Fmt.quoted(name)) 열지 못했어요", reason: f.reason, location: f.location, hint: f.hint) {
                EmptyView()
            } buttons: {
                FailureButtons(close: { model.preview = nil }, again: (ToolFailureCard.retry, { preview.load() }))
            }
        } else {
            ToolHeader(title: name, subtitle: subtitle, symbol: AppTab.zip.symbol) {
                CloseButton { model.preview = nil }
            }
            if preview.loading {
                LoadingCard()
            } else {
                options
                fileList
            }
        }
    }

    private var name: String { preview.zip.lastPathComponent.precomposedStringWithCanonicalMapping }

    private var subtitle: String {
        if preview.loading { return "목록을 읽는 중…" }
        return "파일 \(preview.fileCount)개 · \(Fmt.bytes(preview.archiveSize)) · 풀면 \(Fmt.bytes(preview.totalSize))"
    }

    private var bannerText: (title: String, detail: String, warn: Bool) {
        switch preview.detected {
        case .cp949: return ("Windows(CP949)에서 만든 압축 파일이에요", "한글 이름을 자동으로 복원했어요. 깨져 보이면 인코딩을 바꿔 보세요.", false)
        case .utf8Flag, .unicodeExtra: return ("UTF-8로 저장된 파일이에요", "Windows와 Mac 어디서든 이름이 그대로 보여요.", false)
        case .utf8NoFlag: return ("Mac에서 만든 압축 파일이에요", "한글 이름을 그대로 읽었어요.", false)
        case .ascii: return ("영문 이름만 들어 있어요", "인코딩 걱정 없이 풀 수 있어요.", false)
        case .forcedUTF8, .forcedCP949: return ("인코딩을 직접 지정했어요", "이름이 제대로 보이는지 아래 목록에서 확인해 보세요.", false)
        case .unknown: return ("이름 인코딩을 알 수 없어요", "이름이 깨져 보이면 인코딩을 바꿔 보세요.", true)
        }
    }

    /// 이름을 읽을 방식, 암호(걸려 있을 때), 풀 위치
    private var options: some View {
        let t = bannerText
        return VStack(spacing: 0) {
            OptionRow(title: "한글 이름", note: t.title, warns: t.warn) {
                Picker("한글 이름", selection: Binding(get: { preview.decoding }, set: { preview.setDecoding($0) })) {
                    ForEach(NameDecoding.allCases) { Text($0.title).tag($0) }
                }
                .help(t.detail)
            }
            if preview.encrypted {
                Divider().padding(.leading, Theme.cardInset)
                OptionRow(title: "암호", note: "암호가 걸린 ZIP이에요") {
                    SecureField("암호", text: $preview.password, prompt: Text("암호 입력"))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 180)
                        .onSubmit { if !preview.password.isEmpty { model.extractFromPreview(preview) } }
                }
            }
            Divider().padding(.leading, Theme.cardInset)
            OptionRow(title: "풀 위치") {
                Menu(preview.destinationTitle) {
                    ForEach(ExtractDestination.allCases) { d in
                        Button(d.title) { preview.destinationChoice = .preset(d) }
                    }
                    Divider()
                    Button("다른 위치…") {
                        if let url = Panels.pickFolder(prompt: "여기에 풀기") { preview.destinationChoice = .custom(url) }
                    }
                }
            }
        }
        .pickerStyle(.menu)
        .card()
    }

    private var fileList: some View {
        // 화면 전체가 스크롤 하나라 목록은 따로 스크롤하지 않는다 (줄이 최대 400개라 LazyVStack)
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(preview.rows) { row in
                PreviewRowView(row: row)
            }
            if preview.hiddenCount > 0 {
                Text("외 \(preview.hiddenCount)개")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.leading, Theme.cardInset)
                    .frame(height: 28)
            }
        }
        .padding(.vertical, 4)
        .card()
    }

}

/// 아래에 고정된 주 버튼: 풀기
struct PreviewActions: View {
    @ObservedObject var preview: PreviewModel
    let model: AppModel

    var body: some View {
        if !preview.loading && preview.failure == nil {
            let locked = preview.encrypted && preview.password.isEmpty
            if locked { ActionHint("암호를 입력해 주세요") }
            Button {
                model.extractFromPreview(preview)
            } label: {
                Text("풀기").frame(maxWidth: .infinity)
            }
            .keyboardShortcut(.defaultAction)
            .glassButton(prominent: true)
            .disabled(locked)
        }
    }
}

struct PreviewRowView: View {
    let row: PreviewRow

    var body: some View {
        HStack(spacing: 8) {
            icon
            Text(row.name)
                .font(.body.weight(row.kind == .folder ? .semibold : .regular))
                .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            Text(row.kind == .folder ? "\(row.childCount)개" : Fmt.bytes(row.size))
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.leading, Theme.cardInset + CGFloat(row.depth) * 18)
        .padding(.trailing, Theme.cardInset)
        .frame(height: 30)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var icon: some View {
        switch row.kind {
        case .folder:
            Image(systemName: "folder.fill").foregroundStyle(Theme.skyLight)
        case .image:
            Image(systemName: "photo").foregroundStyle(.secondary)
        case .file:
            Image(systemName: "doc").foregroundStyle(.secondary)
        }
    }
}
