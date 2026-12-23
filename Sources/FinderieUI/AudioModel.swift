import AudioCore
import AVFoundation
import Foundation
import ZipCore

/// 소리 자르기 · 바꾸기 한 번의 흐름: 열기 → 구간 고르기 → 저장 → 완료
@MainActor
public final class AudioModel: ObservableObject {
    enum Phase {
        case loading
        case ready
        case saving
        case done(Saved)
        case failed(ToolFailure, canRetry: Bool)
    }

    /// 저장 결과 (Swift.Result와 헷갈리지 않게 Saved)
    struct Saved {
        let url: URL
        let before: UInt64
        let after: UInt64
        /// 저장한 구간의 길이 (초)
        let length: Double
        let cut: Bool
        let output: AudioFormat
    }

    enum Handle { case start, end }

    /// 구간의 최소 길이 (초). 이보다 짧은 파일은 자를 수 없고 형식 바꾸기만 된다.
    nonisolated static let minLength = 0.5
    /// 파형 칸 수
    nonisolated static let bucketCount = 1000

    let url: URL
    @Published var phase: Phase = .loading { didSet { onPhaseChange?() } }
    /// 일하는 중인지가 바뀔 수 있을 때 (AppModel이 사이드바 진행 표시를 다시 계산한다)
    var onPhaseChange: (@MainActor () -> Void)?
    /// 저장이 끝났을 때 (AppModel이 최근 작업에 남긴다)
    var onDone: (@MainActor () -> Void)?

    @Published private(set) var clip: AudioClip?
    @Published private(set) var peaks: [Float] = []
    @Published private(set) var start: Double = 0
    @Published private(set) var end: Double = 0
    /// 저장 형식. 열 때 원본 형식으로 정한다 (wav 원본은 늘 wav).
    @Published var output: AudioFormat = .mp3
    /// 마지막으로 만진 손잡이 (←/→로 옮길 손잡이)
    @Published var activeHandle: Handle = .end
    @Published var fraction: Double = 0
    /// 재생 중일 때만 지금 위치 (초)
    @Published private(set) var playhead: Double?

    private var cancel = CancelToken()
    /// 처음 재생할 때 만든다 (테스트에서는 소리 장치를 건드리지 않게)
    private var player: AudioPlayback?

    init(url: URL) {
        self.url = url
    }

    var title: String { url.lastPathComponent.precomposedStringWithCanonicalMapping }

    var isBusy: Bool {
        switch phase {
        case .loading, .saving: return true
        default: return false
        }
    }

    var canTrim: Bool { (clip?.duration ?? 0) >= Self.minLength }

    /// 저장할 때 실제로 쓰일 구간 (mp3로 저장하면 프레임 경계로 맞춘다)
    var selection: ClosedRange<Double> {
        guard let clip else { return 0...0 }
        return clip.snapped(start...end, to: output)
    }

    var isCut: Bool {
        guard let clip else { return false }
        return !clip.isWhole(start...end, as: output)
    }

    /// 파일 전체를 같은 형식으로 저장하면 똑같은 복사본만 생기므로 막는다
    var canSave: Bool {
        guard case .ready = phase, let clip else { return false }
        return isCut || output != clip.format
    }

    /// 저장될 파일 크기 그대로
    var estimatedSize: UInt64 { clip?.outputSize(start...end, as: output) ?? 0 }

    // MARK: 열기

    func load() {
        phase = .loading
        let url = url
        let token = cancel
        Task.detached(priority: .userInitiated) {
            let result = Result { () throws -> (AudioClip, [Float]) in
                let clip = try AudioClip.open(url)
                let peaks = try Waveform.peaks(url, buckets: AudioModel.bucketCount, frames: clip.sampleCount, cancel: token)
                return (clip, peaks)
            }
            await MainActor.run {
                switch result {
                case .success(let (clip, peaks)):
                    self.clip = clip
                    self.peaks = peaks
                    self.start = 0
                    self.end = clip.duration
                    self.output = clip.format
                    self.phase = .ready
                case .failure(ZipError.cancelled):
                    self.phase = .failed(ToolFailure(reason: "열기를 멈췄어요", hint: "열려면 파일을 다시 놓아 주세요."), canRetry: false)
                case .failure(let error):
                    self.phase = .failed(ToolFailure(error, hint: ToolFailure.checkFile), canRetry: false)
                }
            }
        }
    }

    // MARK: 구간

    func setStart(_ t: Double) {
        guard canTrim else { return }
        stopPlayback()
        start = min(max(t, 0), end - Self.minLength)
    }

    func setEnd(_ t: Double) {
        guard canTrim, let clip else { return }
        stopPlayback()
        end = max(min(t, clip.duration), start + Self.minLength)
    }

    /// 끌기 시작할 때의 손잡이 시각
    private var dragOrigin: Double?

    /// 손잡이 끌기. 처음 불릴 때 그 손잡이를 고르고 잡은 자리를 기억한다.
    /// 누르기만 하면(dt 0) 고르기만 하고 옮기지 않는다 — 누른 위치로 튀지 않게, 잡은 자리에서 dt초만큼 옮긴다.
    func drag(_ handle: Handle, by dt: Double) {
        if dragOrigin == nil {
            activeHandle = handle
            dragOrigin = handle == .start ? start : end
        }
        guard dt != 0, let origin = dragOrigin else { return }
        if handle == .start { setStart(origin + dt) } else { setEnd(origin + dt) }
    }

    func endDrag() { dragOrigin = nil }

    /// 마지막으로 만진 손잡이를 옮긴다 (←/→ 0.1초, ⇧ 1초)
    func nudge(by seconds: Double) {
        switch activeHandle {
        case .start: setStart(start + seconds)
        case .end: setEnd(end + seconds)
        }
    }

    // MARK: 저장

    func save() {
        guard canSave, let clip else { return }
        stopPlayback()
        let range = start...end
        let output = output
        let cut = isCut
        let sel = selection
        let length = sel.upperBound - sel.lowerBound
        cancel = CancelToken()
        let token = cancel
        fraction = 0
        phase = .saving
        Task.detached(priority: .userInitiated) {
            do {
                let url = try clip.save(range, as: output, progress: { f in
                    Task { @MainActor in self.fraction = f }
                }, cancel: token)
                let after = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { UInt64($0) } ?? 0
                await MainActor.run {
                    self.phase = .done(Saved(url: url, before: clip.fileSize, after: after, length: length,
                                             cut: cut, output: output))
                    self.onDone?()
                }
            } catch ZipError.cancelled {
                await MainActor.run { self.phase = .ready }
            } catch {
                await MainActor.run { self.phase = .failed(ToolFailure(error), canRetry: true) }
            }
        }
    }

    /// 여는 중이나 저장 중인 일 멈추기
    func stop() { cancel.cancel() }

    /// 완료 → 같은 파일, 같은 구간으로 다시 고르기
    func reopen() {
        guard case .done = phase else { return }
        phase = .ready
    }

    /// 끝났을 때만 값이 있는 최근 작업 한 줄
    var historyItem: HistoryItem? {
        guard case .done(let saved) = phase else { return nil }
        let detail: String
        if !saved.cut {
            detail = "오디오 편집 · \(saved.output.title)"
        } else if saved.output == clip?.format {
            detail = "오디오 편집 · \(Fmt.clipLength(saved.length))"
        } else {
            detail = "오디오 편집 · \(saved.output.title) \(Fmt.clipLength(saved.length))"
        }
        return HistoryItem(id: UUID(), name: saved.url.lastPathComponent, isCompress: false, detail: detail,
                           path: saved.url.path, date: Date(), tool: .audio)
    }

    // MARK: 듣기

    func togglePlay() {
        if playhead == nil { play(from: selection.lowerBound) } else { stopPlayback() }
    }

    /// 구간 안의 t부터 끝 손잡이까지 재생한다
    func play(from t: Double) {
        guard case .ready = phase else { return }
        let sel = selection
        let from = min(max(t, sel.lowerBound), sel.upperBound)
        if player == nil {
            let made = AudioPlayback()
            made.onPosition = { [weak self] position in self?.playhead = position }
            player = made
        }
        player?.play(url: url, from: from, to: sel.upperBound)
    }

    func stopPlayback() {
        player?.stop()
    }
}

/// 구간 재생. AVAudioPlayerNode의 구간 예약(scheduleSegment)으로 끝 손잡이에서 정확히 멈춘다.
@MainActor
final class AudioPlayback {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var file: AVAudioFile?
    private var timer: Timer?
    private var startTime: Double = 0
    /// 멈춘 뒤 늦게 오는 완료 알림을 무시하려고 재생마다 올린다
    private var generation = 0
    /// 재생 위치 (초). 멈추면 nil.
    var onPosition: ((Double?) -> Void)?

    init() {
        engine.attach(node)
    }

    func play(url: URL, from: Double, to: Double) {
        stop()
        guard let file = try? AVAudioFile(forReading: url) else { return }
        let sr = file.processingFormat.sampleRate
        let first = AVAudioFramePosition((from * sr).rounded())
        let last = min(AVAudioFramePosition((to * sr).rounded()), file.length)
        guard last > first else { return }
        self.file = file
        engine.connect(node, to: engine.mainMixerNode, format: file.processingFormat)
        do { try engine.start() } catch { return }
        generation += 1
        let mine = generation
        node.scheduleSegment(file, startingFrame: first, frameCount: AVAudioFrameCount(last - first), at: nil,
                             completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == mine else { return }
                self.stop()
            }
        }
        node.play()
        startTime = from
        onPosition?(from)
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        guard let nodeTime = node.lastRenderTime, let time = node.playerTime(forNodeTime: nodeTime) else { return }
        onPosition?(startTime + Double(time.sampleTime) / time.sampleRate)
    }

    func stop() {
        generation += 1
        timer?.invalidate()
        timer = nil
        if node.isPlaying { node.stop() }
        if engine.isRunning { engine.stop() }
        file = nil
        onPosition?(nil)
    }
}
