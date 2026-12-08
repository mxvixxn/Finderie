import AppKit
import Combine
import SwiftUI
import ConvertCore
import ZipCore

// MARK: - 설정

/// 압축을 풀 기본 위치
public enum ExtractDestination: String, CaseIterable, Identifiable, Sendable {
    case besideZip, desktop, downloads

    public var id: String { rawValue }

    var title: String {
        switch self {
        case .besideZip: return "ZIP과 같은 폴더"
        case .desktop: return "바탕화면"
        case .downloads: return "다운로드"
        }
    }

    func directory(for zip: URL) -> URL? {
        let fm = FileManager.default
        switch self {
        case .besideZip: return nil
        case .desktop: return fm.urls(for: .desktopDirectory, in: .userDomainMask).first
        case .downloads: return fm.urls(for: .downloadsDirectory, in: .userDomainMask).first
        }
    }
}

/// 사이드바에서 고르는 도구. 원시값은 저장된 설정(@AppStorage("tab"))이라 바꾸지 않는다.
public enum AppTab: String, CaseIterable, Identifiable, Sendable {
    case prep, shrink, convert, audio, zip, history
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .prep: return "Windows와 공유 준비"
        case .shrink: return "용량 줄이기"
        case .convert: return "사진 포맷 변경"
        case .audio: return "오디오 편집"
        case .zip: return "압축 및 풀기"
        case .history: return "최근 작업"
        }
    }

    /// 사이드바 줄의 SF Symbol
    public var symbol: String {
        switch self {
        case .prep: return "wand.and.stars"
        case .shrink: return "arrow.down.right.and.arrow.up.left"
        case .convert: return "photo.on.rectangle"
        case .audio: return "waveform"
        case .zip: return "doc.zipper"
        case .history: return "clock"
        }
    }

    /// 사이드바의 묶음과 순서. 새 도구는 여기에 한 줄 더한다.
    static let sidebarSections: [SidebarSection] = [
        SidebarSection(title: nil, tabs: [.history]),
        SidebarSection(title: "전송", tabs: [.prep, .shrink]),
        SidebarSection(title: "파일 관리", tabs: [.convert, .audio, .zip]),
    ]
}

/// 사이드바 묶음 하나. 제목이 nil이면 머리글 없이 보여 준다.
struct SidebarSection: Identifiable {
    let title: String?
    let tabs: [AppTab]
    var id: String { tabs.map(\.rawValue).joined(separator: "+") }
}

/// 앱 설정. 값은 UserDefaults에 저장돼서 다음에 켜도 그대로다.
public final class AppSettings: ObservableObject {
    @AppStorage("tab") public var tab: AppTab = .prep
    @AppStorage("prepMakeZip") public var prepMakeZip = false
    @AppStorage("nameEncoding") public var nameEncoding: NameEncoding = .windowsUTF8
    @AppStorage("level") public var level: CompressionLevel = .normal
    @AppStorage("excludeMacFiles") public var excludeMacFiles = true
    @AppStorage("storeCompressedFiles") public var storeCompressedFiles = true
    @AppStorage("background") public var background = false
    @AppStorage("skipPreview") public var skipPreview = false
    @AppStorage("skipCompressOptions") public var skipCompressOptions = false
    @AppStorage("shrinkHEVC") public var shrinkHEVC = false
    @AppStorage("convertFormat") public var convertFormat: Convert.Format = .jpg
    @AppStorage("extractDestination") public var extractDestination: ExtractDestination = .besideZip

    public init() {}

    func zipOptions(decoding: NameDecoding = .auto) -> ZipOptions {
        ZipOptions(nameEncoding: nameEncoding, excludeMacFiles: excludeMacFiles, level: level,
                   storeCompressedFiles: storeCompressedFiles, background: background, nameDecoding: decoding)
    }
}

// MARK: - 작업

/// 압축 또는 풀기 작업 하나. 화면의 카드 하나와 짝을 이룬다.
@MainActor
public final class Job: ObservableObject, Identifiable {
    public enum Kind: Sendable { case compress, extract }
    public enum Phase: Sendable { case queued, running, done, failed }

    public struct Failure {
        let title: String
        let reason: String
        let hint: String
        let cleanupNote: String
        /// 다시 시도하면 될 수도 있는 오류인지 (위험한 경로 같은 건 다시 해도 똑같다)
        var retryable = true
        /// 막힌 파일이나 폴더 (카드에 작게 보여 준다)
        var location: String? = nil
        /// 암호를 받아서 다시 풀면 되는 오류 (카드에 암호 칸이 나온다)
        var needsPassword = false
    }

    public let id = UUID()
    let kind: Kind
    let inputs: [URL]
    let displayName: String
    /// 압축: 만들 ZIP 경로 / 풀기: 풀 폴더 (nil이면 ZIP 옆)
    let target: URL?
    let decoding: NameDecoding
    /// 암호 ZIP을 풀 때 쓸 암호 (기록에는 남기지 않는다)
    let password: String?
    let cancelToken = CancelToken()

    @Published var phase: Phase = .queued { didSet { onPhaseChange?() } }
    /// 일하는 중인지가 바뀔 수 있을 때 (AppModel이 사이드바 진행 표시를 다시 계산한다)
    var onPhaseChange: (@MainActor () -> Void)?
    @Published var fraction: Double = 0
    @Published var currentName = ""
    @Published var totalBytes: UInt64 = 0
    @Published var bytesPerSecond: Double = 0
    @Published var secondsLeft: Double?
    @Published var resultURL: URL?
    @Published var summary = ""
    @Published var failure: Failure?
    var startedAt: Date?

    init(kind: Kind, inputs: [URL], target: URL?, decoding: NameDecoding = .auto, password: String? = nil,
         displayName: String? = nil) {
        self.kind = kind
        self.inputs = inputs
        self.target = target
        self.decoding = decoding
        self.password = password
        self.displayName = displayName ?? Job.name(for: kind, inputs: inputs, target: target)
    }

    private static func name(for kind: Kind, inputs: [URL], target: URL?) -> String {
        switch kind {
        case .extract: return inputs.first?.lastPathComponent ?? "ZIP"
        case .compress:
            if inputs.count == 1 { return inputs[0].lastPathComponent }
            return target?.deletingPathExtension().lastPathComponent ?? "파일 \(inputs.count)개"
        }
    }

    var isActive: Bool { phase == .queued || phase == .running }

    /// 진행률이 올 때마다 속도와 남은 시간을 다시 계산한다.
    func update(fraction f: Double, name: String) {
        guard phase == .running else { return }
        fraction = max(fraction, min(f, 1))
        if !name.isEmpty && name != "준비 중" { currentName = name }
        guard let startedAt, totalBytes > 0 else { return }
        let elapsed = Date().timeIntervalSince(startedAt)
        guard elapsed > 0.25 else { return }
        let done = fraction * Double(totalBytes)
        bytesPerSecond = done / elapsed
        secondsLeft = bytesPerSecond > 0 ? (Double(totalBytes) - done) / bytesPerSecond : nil
    }
}

/// 최근 기록 한 줄. 앱을 다시 켜도 남도록 저장한다.
struct HistoryItem: Codable, Identifiable {
    /// 기록을 남긴 도구
    enum Tool: String, Codable {
        case compress, extract, prep, shrink, convert, audio
    }

    let id: UUID
    let name: String
    /// 도구 종류가 생기기 전의 기록 형식. 새 기록에서는 tool을 본다.
    let isCompress: Bool
    let detail: String
    let path: String
    let date: Date
    /// 예전 기록에는 없다 (nil이면 isCompress로 압축·풀기를 가른다)
    var tool: Tool? = nil

    var kind: Tool { tool ?? (isCompress ? .compress : .extract) }
}

extension HistoryItem {
    /// 모르는 도구 종류(다른 버전이 남긴 기록 등)는 nil로 읽는다. 한 줄 때문에 기록 전체를 잃지 않게.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        isCompress = try c.decode(Bool.self, forKey: .isCompress)
        detail = try c.decode(String.self, forKey: .detail)
        path = try c.decode(String.self, forKey: .path)
        date = try c.decode(Date.self, forKey: .date)
        tool = (try? c.decodeIfPresent(String.self, forKey: .tool))?.flatMap(Tool.init(rawValue:))
    }
}

/// 끌고 들어오는 중인 파일에 대한 미리 계산
struct DragInfo {
    let isExtract: Bool
    let summary: String
}

// MARK: - 앱 상태

@MainActor
public final class AppModel: ObservableObject {
    public let settings: AppSettings
    @Published public internal(set) var jobs: [Job] = [] {
        didSet {
            for job in jobs { job.onPhaseChange = { [weak self] in self?.refreshBusy() } }
            refreshBusy()
        }
    }
    @Published var history: [HistoryItem] = []
    @Published var preview: PreviewModel?
    /// 압축 전에 옵션을 확인하는 카드 (nil이면 없음)
    @Published var compressDraft: CompressDraft?
    /// 보내기 준비 화면의 진행 상태 (nil이면 파일을 기다린다)
    @Published var prep: PrepModel? {
        didSet {
            prep?.onPhaseChange = { [weak self] in self?.refreshBusy() }
            refreshBusy()
        }
    }
    /// 용량 줄이기 화면의 진행 상태
    @Published var shrink: ShrinkModel? {
        didSet {
            shrink?.onPhaseChange = { [weak self] in self?.refreshBusy() }
            refreshBusy()
        }
    }
    /// 사진 형식 바꾸기 화면의 진행 상태
    @Published var convert: ConvertModel? {
        didSet {
            convert?.onPhaseChange = { [weak self] in self?.refreshBusy() }
            refreshBusy()
        }
    }
    /// 소리 자르기 · 바꾸기 화면의 상태. 바뀌면 이전 파일의 재생을 멈춘다.
    @Published var audio: AudioModel? {
        didSet {
            if oldValue !== audio { oldValue?.stopPlayback() }
            audio?.onPhaseChange = { [weak self] in self?.refreshBusy() }
            refreshBusy()
        }
    }
    /// 사이드바에서 진행 표시를 달 도구들. 도구·작업의 상태가 바뀔 때마다 다시 계산하고,
    /// 달라졌을 때만 바꿔서 진행률이 오를 때마다 창 전체를 다시 그리지 않는다.
    @Published private(set) var busyTabs: Set<AppTab> = []
    @Published var dragInfo: DragInfo?
    @Published var isDropTargeted = false

    private var running: Job?
    private var forwarders: [AnyCancellable] = []
    private let historyKey = "history.v1"
    private let historyDefaults: UserDefaults

    public init(settings: AppSettings = AppSettings(), loadsHistory: Bool = true,
                historyDefaults: UserDefaults = .standard) {
        self.settings = settings
        self.historyDefaults = historyDefaults
        if loadsHistory { loadHistory() }
        // 설정이 바뀌면 화면도 다시 그린다
        forwarders.append(settings.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() })
    }

    // MARK: 받아들이기

    /// 풀 수 있는 압축 파일인지 (ZIP은 ZipReader, 7z · RAR · tar.gz 등은 ArchiveReader)
    public nonisolated static func isExtractable(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "zip" || ArchiveReader.canExtract(url)
    }

    /// 놓거나 고르거나 Dock으로 들어온 파일. 압축 파일만 있으면 풀고, 아니면 압축한다.
    /// chooseLocation이 true면(⌥ 누른 채 놓기) 저장 위치를 먼저 묻는다.
    public func accept(_ urls: [URL], chooseLocation: Bool = false) {
        guard !urls.isEmpty else { return }
        switch settings.tab {
        case .prep: startPrep(urls); return
        case .shrink: startShrink(urls); return
        case .convert: startConvert(urls); return
        case .audio: startAudio(urls); return
        case .history: return // 최근 작업 화면은 파일을 받지 않는다
        case .zip: break
        }
        let zips = urls.filter(AppModel.isExtractable)
        if zips.count == urls.count {
            // 미리보기는 ZIP만 (7z · tar.gz 등은 바로 푼다)
            if zips.count == 1 && zips[0].pathExtension.lowercased() == "zip" && !settings.skipPreview && !chooseLocation {
                showPreview(zips[0])
                return
            }
            var dir: URL?
            if chooseLocation {
                guard let picked = Panels.pickFolder(prompt: "여기에 풀기") else { return }
                dir = picked
            }
            for zip in zips {
                enqueue(Job(kind: .extract, inputs: [zip],
                            target: dir ?? settings.extractDestination.directory(for: zip)))
            }
        } else {
            if !chooseLocation && !settings.skipCompressOptions {
                let draft = CompressDraft(urls: urls)
                compressDraft = draft
                draft.measure(excludeMacFiles: settings.excludeMacFiles)
                return
            }
            var output = ZipWriter.suggestedOutputURL(for: urls)
            if chooseLocation {
                guard let picked = Panels.pickSaveURL(suggested: output) else { return }
                output = picked
            }
            enqueue(Job(kind: .compress, inputs: urls, target: output))
        }
    }

    /// 파일 선택 창으로 고르기
    public func chooseFiles() {
        let message: String
        switch settings.tab {
        case .prep: message = "Windows와 공유할 파일이나 폴더를 고르세요"
        case .shrink: message = "용량을 줄일 파일이나 폴더를 고르세요"
        case .convert: message = "형식을 바꿀 사진이나 폴더를 고르세요"
        case .audio: message = "자르거나 바꿀 mp3나 wav 파일을 고르세요"
        case .zip: message = "ZIP을 고르면 풀고, 다른 파일이나 폴더를 고르면 압축해요"
        case .history: return
        }
        let urls = Panels.pickItems(message: message)
        accept(urls)
    }

    /// Dock 아이콘이나 Finder의 '다음으로 열기'로 들어온 파일.
    /// 최근 작업 화면은 파일을 받지 않으니, 그때는 압축 · 풀기로 옮겨서 처리한다 (조용히 버리지 않는다).
    public func open(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        if settings.tab == .history { settings.tab = .zip }
        accept(urls)
    }

    /// Finder 우클릭 → "Windows로 보낼 준비"
    public func prepareNow(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        settings.tab = .prep
        startPrep(urls)
    }

    /// Finder 우클릭 → "Finderie로 용량 줄이기"
    public func shrinkNow(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        settings.tab = .shrink
        startShrink(urls)
    }

    /// Finder 우클릭 → "사진 변환"
    public func convertNow(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        settings.tab = .convert
        startConvert(urls)
    }

    func startConvert(_ urls: [URL]) {
        if convert?.isBusy == true { return }
        let model = ConvertModel(urls: urls, settings: settings)
        model.onDone = { [weak self, weak model] in
            if let item = model?.historyItem { self?.addHistory(item) }
        }
        convert = model
        model.scan()
    }

    /// Finder 우클릭 → "소리 자르기 · 바꾸기"
    public func audioNow(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        settings.tab = .audio
        startAudio(urls)
    }

    /// 소리는 한 번에 하나씩 연다. 여러 개면 하나를 골라 열지 않고 안내한다 (놓은 순서를 사용자가 모른다).
    func startAudio(_ urls: [URL]) {
        guard let first = urls.first, audio?.isBusy != true else { return }
        let model = AudioModel(url: first)
        if urls.count > 1 {
            model.phase = .failed("소리 파일은 한 번에 하나씩 자를 수 있어요", canRetry: false)
            audio = model
            return
        }
        model.onDone = { [weak self, weak model] in
            if let item = model?.historyItem { self?.addHistory(item) }
        }
        audio = model
        model.load()
    }

    func startShrink(_ urls: [URL]) {
        if shrink?.isBusy == true { return }
        let model = ShrinkModel(urls: urls, settings: settings)
        model.onDone = { [weak self, weak model] in
            if let item = model?.historyItem { self?.addHistory(item) }
        }
        shrink = model
        model.scan()
    }

    /// 보내기 준비 · 줄이기 · 사진 변환 · 소리 중 하나라도 일하는 중인지
    var isToolBusy: Bool {
        prep?.isBusy == true || shrink?.isBusy == true || convert?.isBusy == true || audio?.isBusy == true
    }

    /// 사이드바 줄 옆에 진행 표시를 달지. 일하는 중에도 다른 도구로 옮길 수 있고, 각 도구의 상태는 그대로 남는다.
    func isBusy(_ tab: AppTab) -> Bool {
        switch tab {
        case .prep: return prep?.isBusy == true
        case .shrink: return shrink?.isBusy == true
        case .convert: return convert?.isBusy == true
        case .audio: return audio?.isBusy == true
        case .zip: return jobs.contains(where: \.isActive)
        case .history: return false
        }
    }

    private func refreshBusy() {
        let now = Set(AppTab.allCases.filter { isBusy($0) })
        if now != busyTabs { busyTabs = now }
    }

    func startPrep(_ urls: [URL]) {
        if prep?.isBusy == true { return }
        let model = PrepModel(urls: urls, settings: settings)
        model.onDone = { [weak self, weak model] in
            if let item = model?.historyItem { self?.addHistory(item) }
        }
        prep = model
        model.scan()
    }

    /// Finder 우클릭 → "Finderie로 압축": ZIP이 섞여 있어도 고른 것을 그대로 압축한다.
    public func compressNow(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        showZipTab()
        enqueue(Job(kind: .compress, inputs: urls, target: ZipWriter.suggestedOutputURL(for: urls)))
    }

    /// Finder 우클릭 → "Finderie로 풀기": 미리보기 없이 바로 푼다 (기본 풀 위치 설정을 따른다).
    /// 암호가 걸려 있으면 실패 카드에서 암호를 받아 다시 푼다.
    public func extractNow(_ urls: [URL]) {
        showZipTab()
        for zip in urls where AppModel.isExtractable(zip) {
            enqueue(Job(kind: .extract, inputs: [zip], target: settings.extractDestination.directory(for: zip)))
        }
    }

    /// Finder에서 온 압축·풀기의 진행 카드와 결과 카드가 보이도록 언제나 압축 · 풀기 화면으로 옮긴다.
    /// 다른 도구가 일하는 중이어도 그 도구의 진행은 그대로 이어지고, 사이드바에서 다시 고르면 보인다.
    private func showZipTab() {
        settings.tab = .zip
    }

    func showPreview(_ zip: URL) {
        let model = PreviewModel(zip: zip, destination: settings.extractDestination)
        preview = model
        model.load()
    }

    /// 미리보기에서 [풀기]
    func extractFromPreview(_ p: PreviewModel) {
        var dir: URL?
        switch p.destinationChoice {
        case .preset(let d): dir = d.directory(for: p.zip)
        case .custom(let url): dir = url
        }
        enqueue(Job(kind: .extract, inputs: [p.zip], target: dir, decoding: p.decoding,
                    password: p.encrypted && !p.password.isEmpty ? p.password : nil))
        preview = nil
    }

    /// 옵션 카드에서 [압축]
    func compressFromDraft(_ draft: CompressDraft) {
        enqueue(Job(kind: .compress, inputs: draft.urls, target: draft.output))
        compressDraft = nil
    }

    // MARK: 대기열

    func enqueue(_ job: Job) {
        jobs.append(job)
        runNext()
    }

    private func runNext() {
        guard running == nil, let next = jobs.first(where: { $0.phase == .queued }) else { return }
        running = next
        start(next)
    }

    private func start(_ job: Job) {
        job.phase = .running
        job.startedAt = Date()
        var options = settings.zipOptions(decoding: job.decoding)
        options.password = job.password
        let kind = job.kind
        let inputs = job.inputs
        let target = job.target
        let token = job.cancelToken
        let priority: TaskPriority = settings.background ? .utility : .userInitiated

        Task.detached(priority: priority) { [weak self] in
            let total: UInt64
            switch kind {
            case .compress: total = FileStats.measure(inputs, excludeMacFiles: options.excludeMacFiles).bytes
            case .extract where ArchiveReader.canExtract(inputs[0]):
                total = (try? inputs[0].resourceValues(forKeys: [.fileSizeKey]).fileSize).map { UInt64($0) } ?? 0
            case .extract: total = ((try? ZipReader.entries(of: inputs[0])) ?? []).reduce(0) { $0 + $1.size }
            }
            await MainActor.run {
                job.totalBytes = total
                job.startedAt = Date()
            }
            let progress: ProgressHandler = { f, name in
                Task { @MainActor in job.update(fraction: f, name: name) }
            }
            let began = Date()
            do {
                switch kind {
                case .compress:
                    let out = target ?? ZipWriter.suggestedOutputURL(for: inputs)
                    try ZipWriter.compress(inputs, to: out, options: options, progress: progress, cancel: token)
                    let size = (try? out.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { UInt64($0) } ?? 0
                    let took = Date().timeIntervalSince(began)
                    await MainActor.run {
                        job.resultURL = out
                        job.summary = "\(Fmt.bytes(total)) → \(Fmt.bytes(size)) · \(Fmt.seconds(took)) · \(options.nameEncoding.resultTitle)"
                        job.phase = .done
                        job.fraction = 1
                    }
                    await self?.finished(job, detail: "압축 · \(Fmt.bytes(size))")
                case .extract:
                    let r = try AppModel.extract(inputs[0], to: target, options: options, progress: progress, cancel: token)
                    let took = Date().timeIntervalSince(began)
                    let names = AppModel.encodingNote(r.encoding)
                    await MainActor.run {
                        job.resultURL = r.destination
                        job.summary = "\(r.fileCount)개 파일 · \(Fmt.seconds(took))" + (names.isEmpty ? "" : " · \(names)")
                        job.phase = .done
                        job.fraction = 1
                    }
                    await self?.finished(job, detail: "풀기 · \(r.fileCount)개 파일" + (names.isEmpty ? "" : " · \(names)"))
                }
            } catch {
                await self?.failed(job, error: error)
            }
        }
    }

    private func failed(_ job: Job, error: Error) {
        if case ZipError.cancelled = error {
            jobs.removeAll { $0.id == job.id }
        } else {
            job.failure = AppModel.failure(for: error, job: job)
            job.phase = .failed
        }
        finished(job, detail: nil)
    }

    private func finished(_ job: Job, detail: String?) {
        if running?.id == job.id { running = nil }
        if let detail, let url = job.resultURL {
            addHistory(HistoryItem(id: job.id, name: url.lastPathComponent, isCompress: job.kind == .compress,
                                   detail: detail, path: url.path, date: Date(),
                                   tool: job.kind == .compress ? .compress : .extract))
        }
        announce(job)
        runNext()
    }

    /// 창을 보고 있지 않을 때(다른 앱이 앞에 있거나 다른 탭) 끝난 작업을 macOS 알림으로 알린다.
    private func announce(_ job: Job) {
        guard jobs.contains(where: { $0.id == job.id }) else { return } // 취소한 작업
        let watching = Notifier.appIsActive && settings.tab == .zip && preview == nil && compressDraft == nil
        guard !watching else { return }
        switch job.phase {
        case .done:
            Notifier.post(title: job.kind == .compress ? "압축 완료" : "풀기 완료",
                          body: "\(job.resultURL?.lastPathComponent ?? job.displayName) · \(job.summary)")
        case .failed:
            let f = job.failure
            Notifier.post(title: f?.title ?? "작업을 마치지 못했어요",
                          body: f?.needsPassword == true ? "Finderie에서 암호를 입력하면 바로 풀어요." : (f?.reason ?? ""),
                          isProblem: true)
        default:
            break
        }
    }

    // MARK: 카드 조작

    func cancel(_ job: Job) {
        if job.phase == .queued {
            jobs.removeAll { $0.id == job.id }
        } else {
            job.cancelToken.cancel()
        }
    }

    func cancelAll() {
        for job in jobs where job.isActive { cancel(job) }
    }

    func dismiss(_ job: Job) {
        jobs.removeAll { $0.id == job.id }
    }

    func clearFinished() {
        jobs.removeAll { !$0.isActive }
    }

    func retry(_ job: Job, password: String? = nil) {
        dismiss(job)
        enqueue(Job(kind: job.kind, inputs: job.inputs, target: job.target, decoding: job.decoding,
                    password: password ?? job.password))
    }

    func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: 끌고 들어오기

    func dragEntered(_ urls: [URL]) {
        let excludeJunk = settings.excludeMacFiles
        Task.detached(priority: .userInitiated) { [weak self] in
            let info = FileStats.describe(urls, excludeMacFiles: excludeJunk)
            await self?.showDragInfo(info)
        }
    }

    private func showDragInfo(_ info: DragInfo) {
        if isDropTargeted { dragInfo = info }
    }

    // MARK: 최근 기록

    private func loadHistory() {
        guard let data = historyDefaults.data(forKey: historyKey),
              let items = try? JSONDecoder().decode([HistoryItem].self, from: data) else { return }
        history = items
    }

    func addHistory(_ item: HistoryItem) {
        history.insert(item, at: 0)
        if history.count > 30 { history.removeLast(history.count - 30) }
        if let data = try? JSONEncoder().encode(history) {
            historyDefaults.set(data, forKey: historyKey)
        }
    }

    func clearHistory() {
        history = []
        historyDefaults.removeObject(forKey: historyKey)
    }

    // MARK: 문구

    nonisolated static func encodingNote(_ e: ZipReader.DetectedEncoding) -> String {
        switch e {
        case .cp949: return "한글 이름 복원(CP949)"
        case .forcedCP949: return "이름: CP949로 읽음"
        case .forcedUTF8: return "이름: UTF-8로 읽음"
        case .unknown: return "이름 인코딩 알 수 없음"
        default: return ""
        }
    }

    /// 압축 파일 하나를 푼다. ZIP은 ZipReader, 나머지는 libarchive(ArchiveReader).
    /// 7z · RAR에 암호가 있거나 libarchive가 못 푸는 경우는 앱 안의 7-Zip이 맡는다.
    nonisolated static func extract(_ url: URL, to target: URL?, options: ZipOptions,
                                    progress: @escaping ProgressHandler, cancel: CancelToken) throws -> ZipReader.Result {
        guard ArchiveReader.canExtract(url) else {
            return try ZipReader.extract(url, to: target, options: options, progress: progress, cancel: cancel)
        }
        let password = options.password ?? ""
        if !password.isEmpty, SevenZip.isAvailable {
            return try SevenZip.extract(url, to: target, password: password, excludeMacFiles: options.excludeMacFiles,
                                        progress: progress, cancel: cancel)
        }
        do {
            return try ArchiveReader.extract(url, to: target, excludeMacFiles: options.excludeMacFiles,
                                             progress: progress, cancel: cancel)
        } catch ZipError.archiveEncrypted where SevenZip.isAvailable {
            // 암호 칸을 보여 주고, 암호를 받으면 7-Zip으로 다시 푼다
            throw ZipError.passwordRequired(url.lastPathComponent)
        } catch ZipError.corrupt where SevenZip.isAvailable {
            // libarchive가 모르는 압축 방식이나 나눠진 압축: 7-Zip으로 한 번 더
            return try SevenZip.extract(url, to: target, password: nil, excludeMacFiles: options.excludeMacFiles,
                                        progress: progress, cancel: cancel)
        }
    }

    /// 오류를 사람이 이해할 수 있는 원인과 해결 방법으로 바꾼다.
    static func failure(for error: Error, job: Job) -> Job.Failure {
        let name = job.displayName
        let extracting = job.kind == .extract
        let title = extracting ? "\(Fmt.quoted(name)) 풀 수 없어요" : "\(Fmt.quoted(name)) 압축할 수 없어요"
        let cleanup = extracting ? "반쯤 풀린 파일은 남기지 않고 정리했어요." : "만들던 압축 파일은 남기지 않고 지웠어요."
        let redownload = "다운로드가 중간에 끊겼을 수 있어요. 파일을 다시 받은 뒤 풀어 보세요."

        guard let zipError = error as? ZipError else {
            if let (code, path) = posixCode(of: error) {
                return fileProblem(code: code, path: path, writing: nil, job: job, title: title, cleanup: cleanup)
            }
            return Job.Failure(title: title, reason: error.localizedDescription,
                               hint: "잠시 후 다시 시도해 보세요.", cleanupNote: cleanup)
        }
        switch zipError {
        case .checksumMismatch(let entry):
            return Job.Failure(title: title, reason: "데이터가 손상됐어요. \(Fmt.quoted(fileName(entry), particle: false))의 내용이 원래와 달라요(CRC 불일치).",
                               hint: redownload, cleanupNote: cleanup, location: entry)
        case .corrupt(let why) where why.hasPrefix("압축 데이터 오류: "):
            let entry = String(why.dropFirst("압축 데이터 오류: ".count))
            return Job.Failure(title: title, reason: "데이터가 손상됐어요. \(Fmt.quoted(fileName(entry), particle: false))의 압축 데이터가 깨져 있어요.",
                               hint: redownload, cleanupNote: cleanup, location: entry)
        case .corrupt(let why):
            return Job.Failure(title: title, reason: "압축 파일이 손상됐거나 지원하지 않는 형식이에요. (\(why))",
                               hint: redownload, cleanupNote: cleanup)
        case .passwordRequired:
            return Job.Failure(title: "\(Fmt.quoted(name, particle: false))에 암호가 걸려 있어요",
                               reason: "풀려면 암호가 필요해요.",
                               hint: "압축 파일을 보낸 사람에게 받은 암호를 입력하세요.",
                               cleanupNote: "아직 아무것도 풀지 않았어요.", needsPassword: true)
        case .wrongPassword:
            return Job.Failure(title: "암호가 맞지 않아요",
                               reason: "입력한 암호로 \(Fmt.quoted(name)) 풀 수 없어요.",
                               hint: "대소문자, 한/영 입력 상태, 앞뒤 공백을 확인하고 다시 입력해 보세요.",
                               cleanupNote: cleanup, needsPassword: true)
        case .archiveEncrypted(let entry):
            return Job.Failure(title: "\(Fmt.quoted(name, particle: false))에 암호가 걸려 있어요",
                               reason: "7z · RAR 파일의 암호는 아직 풀지 못해요.",
                               hint: "Keka나 7-Zip 같은 다른 압축 프로그램으로 풀어 보세요.", cleanupNote: cleanup,
                               retryable: false, location: entry)
        case .encrypted(let entry):
            return Job.Failure(title: title, reason: "Finderie가 아직 모르는 암호 방식(PKWARE 강력 암호화 등)이에요.",
                               hint: "7-Zip이나 반디집으로 풀어 보세요.", cleanupNote: cleanup, retryable: false, location: entry)
        case .unsupportedMethod(let entry, let method):
            return Job.Failure(title: title, reason: "Finderie가 아직 모르는 압축 방식(\(methodName(method)))이에요.",
                               hint: "7-Zip이나 반디집 같은 다른 압축 프로그램으로 풀어 보세요.", cleanupNote: cleanup,
                               retryable: false, location: entry)
        case .unsafePath(let path):
            return Job.Failure(title: title, reason: "압축 파일 밖으로 빠져나가는 위험한 경로가 있어요.",
                               hint: "안전을 위해 풀지 않았어요. 믿을 수 있는 곳에서 받은 파일인지 확인해 보세요.",
                               cleanupNote: cleanup, retryable: false, location: path)
        case .notEnoughSpace(let needed, let available, let volume):
            let disk = volume.isEmpty ? "디스크" : "‘\(volume)’"
            return Job.Failure(title: title,
                               reason: "\(disk)에 공간이 부족해요. 풀려면 \(Fmt.bytes(needed))가 필요한데 \(Fmt.bytes(available))만 남았어요.",
                               hint: "필요 없는 파일을 지우거나, 설정에서 다른 디스크를 풀 위치로 골라 보세요.",
                               cleanupNote: "아직 아무것도 풀지 않았어요.")
        case .io(let path, let code, let writing):
            return fileProblem(code: code, path: path, writing: writing, job: job, title: title, cleanup: cleanup)
        case .cannotRead(let path):
            return Job.Failure(title: title,
                               reason: "\(Fmt.quoted(fileName(path))) 끝까지 읽지 못했어요.",
                               hint: "작업하는 동안 파일이 바뀌거나 옮겨졌을 수 있어요. 파일이 그대로 있는지 확인하고 다시 시도해 보세요.",
                               cleanupNote: cleanup, location: path)
        case .nothingToCompress:
            return Job.Failure(title: title, reason: "압축할 파일이 없어요.",
                               hint: "Mac 숨김 파일만 들어 있는 폴더일 수 있어요.", cleanupNote: cleanup, retryable: false)
        case .tooLarge(let entry):
            return Job.Failure(title: title, reason: zipError.localizedDescription,
                               hint: "잠시 후 다시 시도해 보세요.", cleanupNote: cleanup, location: entry)
        case .cancelled:
            return Job.Failure(title: title, reason: zipError.localizedDescription,
                               hint: "다시 시도해 보세요.", cleanupNote: cleanup)
        }
    }

    /// 시스템 오류 번호(errno)별 설명. writing이 nil이면 읽기인지 쓰기인지 모른다.
    private static func fileProblem(code: Int32, path: String?, writing: Bool?, job: Job,
                                    title: String, cleanup: String) -> Job.Failure {
        let n = path.map(fileName) ?? "파일"
        let obj = Fmt.quoted(n), subj = Fmt.subject(n)
        let folder = path.map { Fmt.quoted(fileName(($0 as NSString).deletingLastPathComponent), particle: false) } ?? "그 폴더"
        let pickElsewhere = job.kind == .extract
            ? "설정에서 다른 풀 위치를 고르거나, ⌥ 키를 누른 채 ZIP을 창에 놓아 풀 위치를 골라 보세요."
            : "⌥ 키를 누른 채 파일을 창에 놓아 다른 저장 위치를 골라 보세요."
        func make(_ reason: String, _ hint: String, retryable: Bool = true) -> Job.Failure {
            Job.Failure(title: title, reason: reason, hint: hint, cleanupNote: cleanup, retryable: retryable, location: path)
        }
        switch code {
        case ENOSPC, EDQUOT:
            var reason = "저장 공간이 부족해요."
            if let path, let free = freeSpace(near: path) { reason += " 남은 공간은 \(Fmt.bytes(free))이에요." }
            return make(reason, "필요 없는 파일을 지워 공간을 만들거나, 다른 디스크에 저장해 보세요. " + pickElsewhere)
        case EACCES, EPERM:
            if writing == false {
                return make("\(obj) 읽을 권한이 없어요.",
                            "Finder에서 정보 가져오기(⌘I)로 권한을 확인하거나, 시스템 설정 → 개인정보 보호 및 보안 → 파일 및 폴더에서 Finderie를 허용해 주세요.")
            }
            return make("\(folder) 폴더에 쓸 권한이 없어요.",
                        "시스템 설정 → 개인정보 보호 및 보안 → 파일 및 폴더에서 Finderie를 허용하거나, " + pickElsewhere)
        case ENOENT, ENOTDIR:
            return make("\(obj) 찾을 수 없어요. 작업하는 동안 옮겨지거나 지워졌을 수 있어요.",
                        "파일이 그 자리에 그대로 있는지 확인하고 다시 시도해 보세요.")
        case EROFS:
            return make("읽기 전용 디스크라서 쓸 수 없어요.", pickElsewhere)
        case EFBIG:
            return make("\(subj) 이 디스크에 담을 수 있는 크기를 넘어요.",
                        "FAT32(MS-DOS) 형식의 USB 같은 디스크에는 4GB가 넘는 파일을 둘 수 없어요. " + pickElsewhere)
        case ENAMETOOLONG:
            return make("파일 이름이나 경로가 너무 길어요.", "폴더 깊이가 얕은 곳(예: 다운로드 폴더)에서 다시 해 보세요.")
        case EEXIST:
            return make("\(subj) 이미 있어서 만들 수 없어요.", "같은 이름의 파일을 옮기거나 이름을 바꾼 뒤 다시 시도해 보세요.")
        case EMFILE, ENFILE:
            return make("동시에 열린 파일이 너무 많아요.", "다른 앱을 몇 개 닫고 다시 시도해 보세요.")
        case EIO, ENXIO, ENODEV, ETIMEDOUT, ENETDOWN, ENETUNREACH, EHOSTDOWN, ENOTCONN, ESTALE:
            return make("디스크를 \(writing == false ? "읽다가" : "읽고 쓰다가") 오류가 났어요.",
                        "외장·네트워크 드라이브라면 연결이 끊기지 않았는지 확인하고 다시 시도해 보세요.")
        default:
            return make("\(String(cString: strerror(code))) (오류 \(code))", "잠시 후 다시 시도해 보세요.")
        }
    }

    /// Foundation 오류에서 POSIX 오류 번호와 경로를 꺼낸다.
    private static func posixCode(of error: Error) -> (Int32, String?)? {
        let ns = error as NSError
        let path = (ns.userInfo[NSFilePathErrorKey] as? String) ?? (ns.userInfo[NSURLErrorKey] as? URL)?.path
        if ns.domain == NSPOSIXErrorDomain { return (Int32(ns.code), path) }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError, underlying.domain == NSPOSIXErrorDomain {
            return (Int32(underlying.code), path)
        }
        guard ns.domain == NSCocoaErrorDomain else { return nil }
        switch ns.code {
        case NSFileWriteOutOfSpaceError: return (ENOSPC, path)
        case NSFileWriteNoPermissionError, NSFileReadNoPermissionError: return (EACCES, path)
        case NSFileNoSuchFileError, NSFileReadNoSuchFileError: return (ENOENT, path)
        case NSFileWriteVolumeReadOnlyError: return (EROFS, path)
        case NSFileWriteFileExistsError: return (EEXIST, path)
        case NSFileReadTooLargeError: return (EFBIG, path)
        default: return nil
        }
    }

    private static func fileName(_ path: String) -> String {
        let n = (path as NSString).lastPathComponent
        return n.isEmpty ? path : n
    }

    private static func freeSpace(near path: String) -> UInt64? {
        var url = URL(fileURLWithPath: path)
        while !FileManager.default.fileExists(atPath: url.path) && url.pathComponents.count > 1 {
            url.deleteLastPathComponent()
        }
        guard let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let free = v.volumeAvailableCapacityForImportantUsage else { return nil }
        return UInt64(max(free, 0))
    }

    private static func methodName(_ m: UInt16) -> String {
        switch m {
        case 9: return "Deflate64"
        case 12: return "BZIP2"
        case 14: return "LZMA"
        case 93: return "Zstandard"
        case 95: return "XZ"
        case 98: return "PPMd"
        default: return "번호 \(m)"
        }
    }
}

// MARK: - 파일 크기 세기

enum FileStats {
    struct Counts {
        var files = 0
        var folders = 0
        var bytes: UInt64 = 0
    }

    /// 압축할 파일의 개수와 크기 (폴더 안까지). 아주 큰 폴더도 멈추지 않게 20만 개까지만 센다.
    static func measure(_ urls: [URL], excludeMacFiles: Bool) -> Counts {
        var c = Counts()
        let fm = FileManager.default
        var seen = 0
        for url in urls {
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if !isDir {
                c.files += 1
                c.bytes += UInt64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                continue
            }
            c.folders += 1
            guard let walker = fm.enumerator(at: url, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey]) else { continue }
            for case let item as URL in walker {
                seen += 1
                if seen > 200_000 { return c }
                if excludeMacFiles, ["DS_Store", ".DS_Store"].contains(item.lastPathComponent) || item.lastPathComponent.hasPrefix("._") { continue }
                let v = try? item.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
                if v?.isDirectory == true { continue }
                c.files += 1
                c.bytes += UInt64(v?.fileSize ?? 0)
            }
        }
        return c
    }

    static func describe(_ urls: [URL], excludeMacFiles: Bool) -> DragInfo {
        let zips = urls.filter(AppModel.isExtractable)
        if !urls.isEmpty && zips.count == urls.count {
            let bytes = zips.reduce(UInt64(0)) { $0 + UInt64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
            let allZip = zips.allSatisfy { $0.pathExtension.lowercased() == "zip" }
            return DragInfo(isExtract: true, summary: "\(allZip ? "ZIP" : "압축 파일") \(zips.count)개 · \(Fmt.bytes(bytes))")
        }
        let c = measure(urls, excludeMacFiles: excludeMacFiles)
        var parts: [String] = []
        if c.folders > 0 { parts.append("폴더 \(c.folders)개") }
        parts.append("파일 \(c.files)개")
        parts.append(Fmt.bytes(c.bytes))
        return DragInfo(isExtract: false, summary: parts.joined(separator: " · "))
    }
}

// MARK: - 파일 선택 창

enum Panels {
    @MainActor static func pickItems(message: String) -> [URL] {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.prompt = "선택"
        panel.message = message
        return panel.runModal() == .OK ? panel.urls : []
    }

    @MainActor static func pickFolder(prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.url : nil
    }

    @MainActor static func pickSaveURL(suggested: URL) -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggested.lastPathComponent
        panel.directoryURL = suggested.deletingLastPathComponent()
        panel.allowedContentTypes = [.zip]
        panel.prompt = "압축"
        return panel.runModal() == .OK ? panel.url : nil
    }
}
