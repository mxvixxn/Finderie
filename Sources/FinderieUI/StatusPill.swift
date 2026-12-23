import SwiftUI
import ZipCore
import ShrinkCore
import ConvertCore

/// 창 아래에 떠 있는 유리 알약. Finder 아래 막대처럼 고른 항목의 자리와 요약을 보여 준다.
/// 맨 앞 칸은 경로(누르면 Finder에서 보기), 나머지는 "이름 위, 값 아래" 칸을 세로 선으로 나눈다.
struct StatusPill: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings

    init(model: AppModel) {
        self.model = model
        self.settings = model.settings
    }

    var body: some View {
        switch settings.tab {
        case .prep: if let prep = model.prep { PrepStatus(prep: prep, model: model) }
        case .shrink: if let shrink = model.shrink { ShrinkStatus(shrink: shrink, model: model) }
        case .convert: if let convert = model.convert { ConvertStatus(convert: convert, model: model) }
        case .audio: if let audio = model.audio { AudioStatus(audio: audio, model: model) }
        case .zip: ZipStatus(model: model)
        case .history:
            if !model.history.isEmpty {
                StatusPillView(location: nil, model: model, items: [.init("기록", "\(model.history.count)개")])
            }
        }
    }
}

struct StatusItem: Equatable {
    let label: String
    let value: String
    var accent = false

    init(_ label: String, _ value: String, accent: Bool = false) {
        self.label = label
        self.value = value
        self.accent = accent
    }
}

/// 알약 모양. 칸이 많으면 글자가 조금 작아지고, 경로는 가운데가 줄어든다.
struct StatusPillView: View {
    let location: [URL]?
    let model: AppModel
    let items: [StatusItem]

    static let height: CGFloat = 52

    var body: some View {
        HStack(spacing: 0) {
            if let location, let first = location.first {
                Button {
                    model.reveal(first)
                } label: {
                    cell(label: StatusPillView.folderName(first), value: StatusPillView.name(location), symbol: "folder")
                }
                .buttonStyle(.plain)
                .help("Finder에서 보기")
                .accessibilityLabel("위치: \(StatusPillView.folderName(first)), \(StatusPillView.name(location)). Finder에서 보기")
                .layoutPriority(-1)
            }
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                if index > 0 || location != nil { divider }
                cell(label: item.label, value: item.value, accent: item.accent)
                    .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: Self.height)
        .glassPane(in: Capsule())
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private var divider: some View {
        Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1, height: 26)
    }

    private func cell(label: String, value: String, symbol: String? = nil, accent: Bool = false) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol).imageScale(.small).accessibilityHidden(true) }
                Text(label)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            Text(value)
                .font(.callout.weight(.semibold))
                .foregroundStyle(accent ? Theme.accent : .primary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .monospacedDigit()
        .padding(.horizontal, 12)
    }

    /// 항목이 든 폴더의 이름 (Finder처럼 "데스크탑"처럼 보이는 이름)
    static func folderName(_ url: URL) -> String {
        FileManager.default.displayName(atPath: url.deletingLastPathComponent().path)
    }

    static func name(_ urls: [URL]) -> String {
        urls.count == 1 ? FileManager.default.displayName(atPath: urls[0].path) : "항목 \(urls.count)개"
    }
}

// MARK: - 도구마다 보여 줄 것
//
// 모든 도구가 같은 규칙을 쓴다: 고르는 중에는 지금 → 결과(강조), 일하는 중에는 진행률만 강조,
// 끝나면 "끝났어요", 실패하면 다시 해 볼 수 있어도 "실패". 숫자는 화면의 카드와 같아야 한다.

private extension StatusItem {
    static let done = StatusItem("상태", "끝났어요")
    static let failed = StatusItem("상태", "실패")
    static func progress(_ fraction: Double) -> StatusItem { .init("진행", "\(Int(fraction * 100))%", accent: true) }
}

extension PrepModel {
    var statusItems: [StatusItem] {
        switch phase {
        case .scanning: return [.init("상태", "검사 중…")]
        case .ready(let r):
            let fixes = Set(r.issues.filter { $0.kind.fix != nil }.map(\.path)).count
            return summary(r) + [.init("고칠 것", fixes == 0 ? "없음" : "\(fixes)개", accent: fixes > 0)]
        case .working(let r): return summary(r) + [.progress(fraction)]
        case .done(let r, _, _): return summary(r) + [.done]
        case .failed: return [.failed]
        }
    }

    private func summary(_ r: SendPrep.Report) -> [StatusItem] {
        [.init("파일", "\(r.fileCount)개"), .init("크기", Fmt.bytes(r.totalBytes))]
    }
}

extension ShrinkModel {
    var statusItems: [StatusItem] {
        switch phase {
        case .scanning: return [.init("상태", "크기를 재는 중…")]
        case .ready(let r):
            guard !r.items.isEmpty else { return summary(r) } // 줄일 파일이 없으면 예상할 것도 없다
            let after = r.estimatedTotal(kinds: enabled.intersection(r.kinds), level: level, hevc: settings.shrinkHEVC)
            return summary(r) + [.init("줄인 뒤", "약 \(Fmt.bytes(after))", accent: true)]
        case .working(let r): return summary(r) + [.progress(fraction)]
        case .done(let r, _): return [.init("파일", "\(r.fileCount)개"), .done]
        case .failed: return [.failed]
        }
    }

    private func summary(_ r: Shrink.Report) -> [StatusItem] {
        [.init("파일", "\(r.fileCount)개"), .init("지금", Fmt.bytes(r.totalBytes))]
    }
}

extension ConvertModel {
    var statusItems: [StatusItem] {
        switch phase {
        case .scanning: return [.init("상태", "사진을 찾는 중…")]
        case .ready(let list):
            guard !list.isEmpty else { return [.init("사진", "0장")] }
            return summary(list) + [.init("바꿀 형식", settings.convertFormat.title, accent: true)]
        case .working(let list): return summary(list) + [.progress(fraction)]
        case .done(let outcome): return [.init("사진", "\(outcome.made + outcome.same)장"), .done]
        case .failed: return [.failed]
        }
    }

    private func summary(_ list: [Convert.Item]) -> [StatusItem] {
        [.init("사진", "\(list.count)장"), .init("크기", Fmt.bytes(list.reduce(0) { $0 + $1.size }))]
    }
}

extension AudioModel {
    var statusItems: [StatusItem] {
        switch phase {
        case .loading: return [.init("상태", "여는 중…")]
        case .ready:
            guard let clip else { return [] }
            return [.init("전체", Fmt.clipLength(clip.duration)), .init("고른 구간", Fmt.clipLength(end - start)),
                    .init("저장 크기", Fmt.bytes(estimatedSize), accent: true)] // 어림이 아니라 저장될 크기 그대로
        case .saving: return [.progress(fraction)]
        case .done(let saved):
            return [.init("저장한 길이", Fmt.clipLength(saved.length)), .init("크기", Fmt.bytes(saved.after)), .done]
        case .failed: return [.failed]
        }
    }
}

extension PreviewModel {
    var statusItems: [StatusItem] {
        if loading { return [.init("상태", "읽는 중…")] }
        if failure != nil { return [.failed] }
        return [.init("파일", "\(fileCount)개"), .init("압축 크기", Fmt.bytes(archiveSize)),
                .init("풀면", Fmt.bytes(totalSize), accent: true)]
    }
}

extension AppModel {
    /// 압축 · 풀기 작업 카드가 있을 때의 요약 (없는 것은 뺀다)
    var jobStatusItems: [StatusItem] {
        let active = jobs.filter(\.isActive).count
        let failed = jobs.filter { $0.phase == .failed }.count
        let done = jobs.count - active - failed
        return (active > 0 ? [StatusItem("진행 중", "\(active)개", accent: true)] : [])
            + (done > 0 ? [StatusItem("완료", "\(done)개")] : [])
            + (failed > 0 ? [StatusItem("실패", "\(failed)개")] : [])
    }
}

private struct PrepStatus: View {
    @ObservedObject var prep: PrepModel
    let model: AppModel

    var body: some View { StatusPillView(location: prep.urls, model: model, items: prep.statusItems) }
}

private struct ShrinkStatus: View {
    @ObservedObject var shrink: ShrinkModel
    @ObservedObject var settings: AppSettings
    let model: AppModel

    init(shrink: ShrinkModel, model: AppModel) {
        self.shrink = shrink
        self.model = model
        self.settings = model.settings
    }

    var body: some View { StatusPillView(location: shrink.urls, model: model, items: shrink.statusItems) }
}

private struct ConvertStatus: View {
    @ObservedObject var convert: ConvertModel
    @ObservedObject var settings: AppSettings
    let model: AppModel

    init(convert: ConvertModel, model: AppModel) {
        self.convert = convert
        self.model = model
        self.settings = model.settings
    }

    var body: some View { StatusPillView(location: convert.urls, model: model, items: convert.statusItems) }
}

private struct AudioStatus: View {
    @ObservedObject var audio: AudioModel
    let model: AppModel

    var body: some View { StatusPillView(location: [audio.url], model: model, items: audio.statusItems) }
}

private struct ZipStatus: View {
    @ObservedObject var model: AppModel

    var body: some View {
        if let preview = model.preview {
            PreviewStatus(preview: preview, model: model)
        } else if let draft = model.compressDraft {
            StatusPillView(location: draft.urls, model: model, items: [.init("할 일", "압축")])
        } else if !model.jobs.isEmpty {
            StatusPillView(location: nil, model: model, items: model.jobStatusItems)
        }
    }
}

private struct PreviewStatus: View {
    @ObservedObject var preview: PreviewModel
    let model: AppModel

    var body: some View {
        StatusPillView(location: [preview.zip], model: model, items: preview.statusItems)
    }
}

extension View {
    /// 스크롤 칸 아래에 붙는 막대. macOS 26부터는 시스템 막대 자리(내용이 그 밑으로 지나가며 흐려진다),
    /// 그 이전에는 같은 자리에 겹쳐 놓는다.
    @ViewBuilder
    func statusBar(@ViewBuilder _ content: () -> some View) -> some View {
        if #available(macOS 26, *) {
            safeAreaBar(edge: .bottom) { content() }
        } else {
            safeAreaInset(edge: .bottom) { content() }
        }
    }
}

extension View {
    /// 툴바의 바탕과 구분선을 없애 창 전체가 한 판으로 보이게 한다 (macOS 26).
    /// 바탕이 없으면 스크롤한 내용이 제목 · 설정 버튼과 겹치므로 `fadeUnderBars`와 함께 쓴다.
    @ViewBuilder
    func seamlessToolbar() -> some View {
        if #available(macOS 26, *) {
            toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        } else {
            self
        }
    }

    /// 스크롤한 내용이 툴바 자리(macOS 26)와 아래에 고정된 버튼 줄에 가까워지면 서서히 사라지게 한다.
    /// 툴바 밑까지 넓힌 스크롤 칸에 쓴다. bottomBar가 0이면 내용이 알약 밑으로 그대로 지나간다.
    func fadeUnderBars(toolbar: CGFloat, bottomBar: CGFloat) -> some View {
        mask {
            VStack(spacing: 0) {
                if #available(macOS 26, *) { // 그 이전에는 툴바 바탕이 내용을 가린다
                    LinearGradient(stops: [.init(color: .clear, location: 0.6), .init(color: .black, location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: toolbar + 8)
                }
                Color.black
                if bottomBar > 0 {
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 16)
                    Color.clear.frame(height: bottomBar + 6) // 버튼에 바짝 붙어 끊기지 않게
                }
            }
            .ignoresSafeArea(.container, edges: .bottom) // 알약 밑으로 지나가는 내용은 가리지 않는다
        }
    }

    /// 툴바와 아래 알약 자리에서 밑으로 지나가는 내용을 흐리게 해 글자가 겹쳐 보이지 않게 한다 (macOS 26).
    @ViewBuilder
    func scrollEdges() -> some View {
        if #available(macOS 26, *) {
            scrollEdgeEffectStyle(.soft, for: .all)
        } else {
            self
        }
    }
}
