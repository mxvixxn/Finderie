import Foundation
import ZipCore

/// 화면 확인 도구(finderie-snap)가 상태를 만들 때 쓰는 통로. 앱 자체는 쓰지 않는다.
@MainActor
public enum SnapshotSupport {
    /// tool: "compress" · "extract" · "prep" · "shrink" · "convert" · "audio"
    public static func addHistory(_ model: AppModel, name: String, tool: String, detail: String, path: String, minutesAgo: Double) {
        let tool = HistoryItem.Tool(rawValue: tool) ?? .compress
        model.history.append(HistoryItem(id: UUID(), name: name, isCompress: tool == .compress, detail: detail,
                                         path: path, date: Date().addingTimeInterval(-minutesAgo * 60), tool: tool))
    }

    public static func setDragging(_ model: AppModel, isExtract: Bool, summary: String) {
        model.isDropTargeted = true
        model.dragInfo = DragInfo(isExtract: isExtract, summary: summary)
    }

    /// 실제 작업은 너무 빨리 끝나서, '작업 중' 화면은 예시 값으로 채운다.
    public static func addRunningExample(_ model: AppModel, folder: URL, zip: URL) {
        let running = Job(kind: .compress, inputs: [folder], target: nil)
        running.phase = .running
        running.totalBytes = 1_900_000_000
        running.fraction = 0.62
        running.bytesPerSecond = 860_000_000
        running.secondsLeft = 0.8
        running.currentName = "여행 사진 2026/2026-03 제주/IMG_0412.HEIC"
        let queued = Job(kind: .extract, inputs: [zip], target: nil)
        model.jobs = [running, queued]
    }

    /// 압축 전 옵션 카드
    public static func showCompressDraft(_ model: AppModel, urls: [URL]) {
        model.settings.tab = .zip
        model.accept(urls)
    }

    public static func showPreview(_ model: AppModel, zip: URL) {
        model.showPreview(zip)
    }

    /// 작업 카드들의 상태를 글로 (확인용)
    public static func describe(_ model: AppModel) -> [String] {
        model.jobs.map { job in
            let base = "\(job.kind == .compress ? "압축" : "풀기") \(job.displayName): \(job.phase)"
            if let f = job.failure { return base + " — \(f.title) / \(f.reason)" }
            return base + " — \(job.summary) → \(job.resultURL?.lastPathComponent ?? "-")"
        }
    }

    /// 실패 카드에서 암호를 넣고 [풀기]
    public static func retryLastFailure(_ model: AppModel, password: String) {
        guard let job = model.jobs.last(where: { $0.phase == .failed }) else { return }
        model.retry(job, password: password)
    }

    /// 미리보기의 암호 칸 채우기
    public static func setPreviewPassword(_ model: AppModel, _ password: String) {
        model.preview?.password = password
    }

    /// 재현하기 어려운 오류(공간 부족, 권한 등)의 카드를 그려 보려고 실패한 작업을 만든다.
    public static func addFailure(_ model: AppModel, zip: URL, error: Error) {
        let job = Job(kind: .extract, inputs: [zip], target: nil)
        job.failure = AppModel.failure(for: error, job: job)
        job.phase = .failed
        model.jobs.append(job)
    }

    /// 아직 진행 중인 일이 있는지 (작업, 미리보기 불러오기, 보내기 준비)
    public static func isBusy(_ model: AppModel) -> Bool {
        model.jobs.contains(where: \.isActive) || model.preview?.loading == true || model.isToolBusy
            || (model.compressDraft != nil && model.compressDraft?.counts == nil)
    }

    public static func setTab(_ model: AppModel, prep: Bool) {
        model.settings.tab = prep ? .prep : .zip
    }

    public static func show(_ model: AppModel, tab: AppTab) {
        model.settings.tab = tab
    }

    public static func setConvertTab(_ model: AppModel) {
        model.settings.tab = .convert
    }

    /// 변환 보고서에서 [바꾸기]
    public static func runConvert(_ model: AppModel) {
        guard let convert = model.convert, case .ready(let items) = convert.phase else { return }
        convert.run(items)
    }

    /// 소리 자르기 · 바꾸기로 파일 열기 (Finder 우클릭과 같은 길)
    public static func openAudio(_ model: AppModel, _ url: URL) {
        model.audioNow([url])
    }

    public static func setAudioSelection(_ model: AppModel, start: Double, end: Double) {
        model.audio?.setStart(start)
        model.audio?.setEnd(end)
    }

    /// 고르기 화면에서 [저장]
    public static func saveAudio(_ model: AppModel) {
        model.audio?.save()
    }

    public static func setShrinkTab(_ model: AppModel) {
        model.settings.tab = .shrink
    }

    /// 보고서 상태에서 [복사본 만들기]
    public static func runShrinkCopy(_ model: AppModel) {
        guard let shrink = model.shrink, case .ready(let report) = shrink.phase else { return }
        shrink.run(report, mode: .copy)
    }

    public static func describeShrink(_ model: AppModel) -> String {
        guard let shrink = model.shrink else { return "shrink: none" }
        switch shrink.phase {
        case .scanning: return "shrink: scanning"
        case .ready(let r): return "shrink: ready items=\(r.items.count) total=\(r.totalBytes)"
        case .working: return "shrink: working"
        case .done(_, let o): return "shrink: done \(o.before) → \(o.after) shrunk=\(o.shrunk) kept=\(o.kept) failed=\(o.failed)"
        case .failed(let m, _): return "shrink: failed \(m.reason)"
        }
    }

    /// 보고서 상태에서 [복사본 만들기]
    public static func runPrepCopy(_ model: AppModel) {
        guard let prep = model.prep, case .ready(let report) = prep.phase else { return }
        prep.run(report, mode: .copy)
    }

    public static func describePrep(_ model: AppModel) -> String {
        guard let prep = model.prep else { return "prep: none" }
        switch prep.phase {
        case .scanning: return "prep: scanning"
        case .ready(let r): return "prep: ready files=\(r.fileCount) issues=\(r.issues.count) fixable=\(r.fixable.map(\.rawValue).sorted())"
        case .working: return "prep: working"
        case .done(_, let o, let zip): return "prep: done renamed=\(o.renamed) removed=\(o.removed) bom=\(o.bomAdded) converted=\(o.converted) zip=\(zip?.lastPathComponent ?? "-") folder=\(o.folder?.lastPathComponent ?? "-")"
        case .failed(let m, _): return "prep: failed \(m.reason)"
        }
    }
}
