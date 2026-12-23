import AppKit
import SwiftUI
import UniformTypeIdentifiers
import ZipCore

/// Finderie 메인 창: 왼쪽에 떠 있는 유리 사이드바에서 도구를 고르고, 오른쪽에 그 도구 화면을 보여 준다.
public struct MainView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings

    /// 사이드바 폭(창 가장자리 여백 포함). 창은 사용자가 늘리고 줄이며(WindowSizing), 도구 화면이 남는 폭을 다 쓴다.
    public static let sidebarWidth: CGFloat = 200

    public init(model: AppModel) {
        self.model = model
        self.settings = model.settings
    }

    /// 스크롤 칸이 보이는 높이(툴바 아래). 처음 놓는 칸이 빈 높이를 채우게 도구 화면의 최소 높이로 쓴다.
    @State private var visibleHeight: CGFloat = 0
    /// 툴바 높이. 스크롤 칸은 툴바 밑까지 넓히고, 내용은 처음에 이만큼 내려서 시작한다.
    @State private var toolbarInset: CGFloat = 0
    /// 아래에 고정된 주 버튼 줄과 알약이 덮는 높이 (주 버튼이 없으면 0)
    @State private var barCover: CGFloat = 0

    public var body: some View {
        // 도구 화면 전체가 스크롤 하나다. 위로는 툴바 자리에서 서서히 사라지고, 아래로는 상태 알약 밑으로 지나간다.
        // 주 버튼이 있는 화면에서는 버튼 줄과 알약을 아래에 고정하고, 내용은 그 앞에서 사라진다.
        // 사이드바는 도구 화면 왼쪽에 비워 둔 자리에 겹쳐 놓는다.
        ScrollView {
            ToolDetail(model: model)
                .frame(minHeight: visibleHeight, alignment: .top)
        }
        .contentMargins(.top, toolbarInset, for: .scrollContent)
        .contentMargins(.top, toolbarInset, for: .scrollIndicators)
        .fadeUnderBars(toolbar: toolbarInset, bottomBar: barCover)
        .ignoresSafeArea(.container, edges: .top)
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { insets in
            toolbarInset = insets.top
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { visibleHeight = $0 }
        .scrollEdges()
        .statusBar { BottomBar(model: model, covered: $barCover) }
        .padding(.leading, Self.sidebarWidth)
        .overlay(alignment: .leading) {
            SidebarView(model: model)
                .frame(width: Self.sidebarWidth)
        }
        .navigationTitle(settings.tab.title)
        .seamlessToolbar()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                SettingsLink {
                    Image(systemName: "gearshape")
                }
                .help("설정")
                .accessibilityLabel("설정")
            }
        }
        .frame(minWidth: WindowSizing.minWidth, minHeight: WindowSizing.minHeight)
    }
}

/// 고른 도구의 화면. 상태(기다림 · 미리보기 · 작업 중 · 완료 · 오류)에 따라 구성이 바뀐다.
/// 창 전체가 아니라 이 화면이 파일을 받는다 (최근 작업 화면은 받지 않는다).
public struct ToolDetail: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings

    /// 도구 화면은 사이드바보다 위아래로 이만큼씩 짧다 (사이드바와 위아래 가운데가 맞는다)
    static let sidebarMargin: CGFloat = 10
    /// 도구 화면의 좌우 여백 (아래에 고정된 버튼 줄도 여기에 맞춘다)
    static let sideMargin: CGFloat = 20

    public init(model: AppModel) {
        self.model = model
        self.settings = model.settings
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Theme.cardSpacing) {
            if settings.tab == .history {
                HistoryScreen(model: model)
            } else if settings.tab == .prep {
                PrepScreen(model: model)
            } else if settings.tab == .shrink {
                ShrinkScreen(model: model)
            } else if settings.tab == .convert {
                ConvertScreen(model: model)
            } else if settings.tab == .audio {
                AudioScreen(model: model)
            } else if let preview = model.preview {
                PreviewView(preview: preview, model: model)
                if !model.jobs.isEmpty {
                    JobSections(model: model) // Finder에서 온 작업도 가려지지 않게
                }
            } else if let draft = model.compressDraft {
                CompressConfirmView(draft: draft, model: model)
                if !model.jobs.isEmpty {
                    JobSections(model: model)
                }
            } else if model.jobs.isEmpty {
                DropWell(model: model, size: .large)
            } else {
                let active = model.jobs.filter(\.isActive)
                let finished = model.jobs.filter { !$0.isActive }.reversed().map { $0 }
                if !active.isEmpty {
                    DropWell(model: model, size: .compact)
                    ActiveSection(model: model, jobs: active)
                    if !finished.isEmpty { FinishedSection(model: model, jobs: finished) }
                } else {
                    FinishedSection(model: model, jobs: finished)
                    DropWell(model: model, size: .medium)
                }
            }
        }
        .padding(.horizontal, Self.sideMargin)
        .padding(.top, SidebarView.topInset + Self.sidebarMargin)
        .padding(.bottom, SidebarView.inset + Self.sidebarMargin)
        // 창 폭만큼 넓어지고, 내용은 위에 붙는다 (높이는 MainView가 보이는 높이 이상으로 준다)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // 넓은 창의 빈 아래쪽에 놓아도 받는다
        .contentShape(Rectangle())
        .onDrop(of: [.fileURL], delegate: FileDropDelegate(model: model))
        .animation(.snappy(duration: 0.25), value: model.jobs.map(\.id))
        .animation(.snappy(duration: 0.2), value: settings.tab)
        .animation(.snappy(duration: 0.2), value: model.isDropTargeted)
    }
}

/// 미리보기나 압축 옵션 카드 아래에 붙는 작업 카드들
struct JobSections: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let active = model.jobs.filter(\.isActive)
        let finished = model.jobs.filter { !$0.isActive }.reversed().map { $0 }
        if !active.isEmpty { ActiveSection(model: model, jobs: active) }
        if !finished.isEmpty { FinishedSection(model: model, jobs: finished) }
    }
}

// MARK: - 놓는 칸

struct DropWell: View {
    enum Size { case large, medium, compact }

    @ObservedObject var model: AppModel
    let size: Size

    private var targeted: Bool { model.isDropTargeted }
    private var actionTitle: String {
        guard let info = model.dragInfo else { return "놓으면 처리해요" }
        return info.isExtract ? "놓으면 풀어요" : "놓으면 압축해요"
    }

    var body: some View {
        Group {
            switch size {
            case .large: large
            case .medium: medium
            case .compact: compact
            }
        }
        .frame(maxWidth: .infinity)
        // 처음 놓는 칸은 남는 높이를 채운다. 작업 카드와 같이 나오는 작은 칸은 그대로.
        .frame(minHeight: size == .large ? 232 : 64, maxHeight: size == .large ? .infinity : 64)
        .glassSurface(in: RoundedRectangle(cornerRadius: size == .large ? Theme.panelRadius : Theme.cardRadius, style: .continuous),
                    tint: targeted ? Theme.accent.opacity(0.35) : nil, interactive: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("파일을 놓는 곳")
    }

    private var large: some View {
        VStack(spacing: 10) {
            if targeted {
                Image(systemName: model.dragInfo?.isExtract == true ? "arrow.up.doc" : "arrow.down.doc")
                    .font(.system(size: 40, weight: .regular))
                    .foregroundStyle(Theme.accent)
                    .frame(height: 64)
                    .accessibilityHidden(true)
                Text(actionTitle).font(.title2.weight(.semibold)).foregroundStyle(Theme.accent)
                Text(model.dragInfo?.summary ?? " ").font(.body).foregroundStyle(.secondary)
            } else {
                ZipperGlyph(size: 64)
                Text("파일이나 폴더를 놓으세요").font(.title3.weight(.semibold))
                    .help("ZIP은 풀고, 나머지는 압축해요")
                Button("파일 선택…") { model.chooseFiles() }
                    .buttonStyle(.link)
            }
        }
    }

    private var medium: some View {
        VStack(spacing: 6) {
            if targeted {
                Text(actionTitle).font(.title3.weight(.semibold)).foregroundStyle(Theme.accent)
                Text(model.dragInfo?.summary ?? " ").font(.callout).foregroundStyle(.secondary)
            } else {
                HStack(spacing: 6) {
                    Text("파일이나 폴더를 놓으세요").font(.headline)
                    Button("파일 선택…") { model.chooseFiles() }
                        .buttonStyle(.link)
                }
            }
        }
    }

    private var compact: some View {
        HStack(spacing: 8) {
            Image(systemName: targeted ? "arrow.down.circle.fill" : "plus")
                .font(.headline)
                .foregroundStyle(targeted ? Theme.accent : .secondary)
                .accessibilityHidden(true)
            Text(targeted ? "\(actionTitle) · 이어서 처리해요" : "더 놓으면 이어서 처리해요")
                .font(.body.weight(targeted ? .semibold : .regular))
                .foregroundStyle(targeted ? Theme.accent : .secondary)
        }
    }

}

/// 도구 화면(사이드바 오른쪽)이 파일을 받는다. 들어오는 순간 무엇인지 미리 계산해서 놓는 칸에 보여 준다.
struct FileDropDelegate: DropDelegate {
    let model: AppModel

    func validateDrop(info: DropInfo) -> Bool {
        let free: Bool
        switch model.settings.tab {
        case .prep: free = model.prep?.isBusy != true
        case .shrink: free = model.shrink?.isBusy != true
        case .convert: free = model.convert?.isBusy != true
        case .audio: free = model.audio?.isBusy != true
        case .zip: free = model.preview == nil && model.compressDraft == nil
        case .history: free = false
        }
        return free && info.hasItemsConforming(to: [.fileURL])
    }

    func dropEntered(info: DropInfo) {
        guard validateDrop(info: info) else { return }
        model.isDropTargeted = true
        model.dragInfo = nil
        let providers = info.itemProviders(for: [.fileURL])
        Task { @MainActor in
            let urls = await Self.urls(from: providers)
            if model.isDropTargeted { model.dragEntered(urls) }
        }
    }

    func dropExited(info: DropInfo) {
        model.isDropTargeted = false
        model.dragInfo = nil
    }

    func performDrop(info: DropInfo) -> Bool {
        guard validateDrop(info: info) else { return false }
        let chooseLocation = NSEvent.modifierFlags.contains(.option)
        model.isDropTargeted = false
        model.dragInfo = nil
        let providers = info.itemProviders(for: [.fileURL])
        Task { @MainActor in
            let urls = await Self.urls(from: providers)
            model.accept(urls, chooseLocation: chooseLocation)
        }
        return true
    }

    /// 끌어온 항목들에서 파일 주소를 꺼낸다 (순서 유지).
    static func urls(from providers: [NSItemProvider]) async -> [URL] {
        await withTaskGroup(of: (Int, URL?).self) { group in
            for (i, provider) in providers.enumerated() {
                group.addTask {
                    await withCheckedContinuation { cont in
                        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                            if let data = item as? Data {
                                cont.resume(returning: (i, URL(dataRepresentation: data, relativeTo: nil)))
                            } else {
                                cont.resume(returning: (i, item as? URL))
                            }
                        }
                    }
                }
            }
            var found: [(Int, URL)] = []
            for await (i, url) in group { if let url { found.append((i, url)) } }
            return found.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }
}
