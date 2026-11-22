import AudioCore
import SwiftUI

// MARK: - 화면

struct AudioScreen: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Group {
            if let audio = model.audio {
                AudioFlow(audio: audio, model: model)
            } else {
                ToolDropWell(model: model, targetedSymbol: "waveform", targetedTitle: "놓으면 소리를 열어요",
                             title: "자르거나 바꿀 소리를 놓으세요") {
                    AudioGlyph(size: 64)
                }
            }
        }
        // 다른 도구로 옮기면 재생을 멈춘다 (고르던 파일과 구간은 그대로 남는다)
        .onDisappear { model.audio?.stopPlayback() }
    }
}

struct AudioFlow: View {
    @ObservedObject var audio: AudioModel
    @ObservedObject var model: AppModel

    var body: some View {
        switch audio.phase {
        case .loading:
            ToolHeader(title: audio.title, subtitle: "여는 중…", isFolder: false) {
                IconButton(systemName: "xmark", label: "멈추기", filled: true) {
                    audio.stop()
                    model.audio = nil
                }
            }
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 80).card()
        case .ready:
            if let clip = audio.clip {
                AudioEditor(audio: audio, model: model, clip: clip)
            }
        case .saving:
            ToolHeader(title: audio.title, subtitle: "저장하는 중… \(Int(audio.fraction * 100))%", isFolder: false) {}
            VStack(alignment: .leading, spacing: 10) {
                ProgressBar(value: audio.fraction)
                HStack {
                    Text("\(audio.output.title)로 저장해요").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("멈추기") { audio.stop() }.controlSize(.small)
                }
            }
            .padding(16)
            .card()
        case .done(let saved):
            AudioDoneCard(audio: audio, model: model, saved: saved)
        case .failed(let message, let canRetry):
            ToolFailureCard(title: canRetry ? "저장하지 못했어요" : "열지 못했어요", message: message) {
                Button("처음으로") { model.audio = nil }
                if canRetry {
                    Button("다시 해 보기") { audio.phase = .ready }
                }
            }
        }
    }
}

/// 구간 고르기: 파형 위 손잡이 두 개, 길이 · 저장될 크기, 듣기, 형식, 저장
struct AudioEditor: View {
    @ObservedObject var audio: AudioModel
    @ObservedObject var model: AppModel
    let clip: AudioClip

    var body: some View {
        let sel = audio.selection
        ToolHeader(title: audio.title,
                   subtitle: "\(clip.format.title) · \(Fmt.seconds(clip.duration)) · \(Fmt.bytes(clip.fileSize))",
                   isFolder: false) {
            IconButton(systemName: "xmark", label: "처음으로", filled: true) { model.audio = nil }
        }

        VStack(alignment: .leading, spacing: 8) {
            WaveformView(audio: audio, duration: clip.duration)
                .frame(height: 96)
            if audio.canTrim {
                HStack {
                    Text(Fmt.timestamp(sel.lowerBound))
                    Spacer()
                    Text(Fmt.timestamp(sel.upperBound))
                }
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
            } else {
                Text("0.5초보다 짧아서 자를 수 없어요").font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .card()

        VStack(alignment: .leading, spacing: 10) {
            Text("\(Fmt.clipLength(sel.upperBound - sel.lowerBound)) · \(Fmt.bytes(audio.estimatedSize))")
                .font(.title3.weight(.semibold).monospacedDigit())
                .accessibilityLabel("고른 구간 \(Fmt.clipLength(sel.upperBound - sel.lowerBound)), 저장될 크기 \(Fmt.bytes(audio.estimatedSize))")
            HStack(spacing: 10) {
                Button {
                    audio.togglePlay()
                } label: {
                    Label(audio.playhead == nil ? "듣기" : "멈추기",
                          systemImage: audio.playhead == nil ? "play.fill" : "stop.fill")
                }
                .keyboardShortcut(.space, modifiers: [])
                .glassButton()
                .help("고른 구간을 처음부터 들어요 (스페이스)")
                Spacer(minLength: 4)
                if clip.format == .mp3 {
                    Text("형식").font(.callout).foregroundStyle(.secondary)
                    Picker("형식", selection: $audio.output) {
                        ForEach(AudioFormat.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 120)
                }
            }
        }

        Button {
            audio.save()
        } label: {
            Text("저장").frame(maxWidth: .infinity)
        }
        .keyboardShortcut(.defaultAction)
        .glassButton(prominent: true)
        .tint(Theme.accent)
        .controlSize(.large)
        .disabled(!audio.canSave)
        .help("원본은 그대로 두고 옆에 새 파일로 만들어요")
    }
}

/// 파형과 손잡이. 손잡이를 끌어 구간을 고르고, 구간 안을 누르면 그 자리부터 들려준다.
/// ←/→는 마지막으로 만진 손잡이를 0.1초, ⇧를 누르면 1초씩 옮긴다.
struct WaveformView: View {
    @ObservedObject var audio: AudioModel
    let duration: Double
    @FocusState private var focused: Bool

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let height = geo.size.height
            let sel = audio.selection
            let x0 = x(sel.lowerBound, width)
            let x1 = x(sel.upperBound, width)
            ZStack(alignment: .topLeading) {
                // 고른 구간 바탕
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Theme.accent.opacity(0.10))
                    .frame(width: max(x1 - x0, 0), height: height)
                    .offset(x: x0)
                Canvas { ctx, size in
                    let peaks = audio.peaks
                    guard !peaks.isEmpty else { return }
                    let bars = max(Int(size.width / 3), 1) // 막대 2pt + 틈 1pt
                    for b in 0..<bars {
                        let lo = b * peaks.count / bars
                        let hi = min(max((b + 1) * peaks.count / bars, lo + 1), peaks.count)
                        let level = CGFloat(peaks[lo..<hi].max() ?? 0)
                        let barHeight = max(2, level * (size.height - 8))
                        let bx = CGFloat(b) * size.width / CGFloat(bars)
                        let rect = CGRect(x: bx, y: (size.height - barHeight) / 2, width: 2, height: barHeight)
                        let inside = bx + 1 >= x0 && bx + 1 <= x1
                        ctx.fill(Path(roundedRect: rect, cornerRadius: 1),
                                 with: .color(inside ? Theme.accent : Color.secondary.opacity(0.35)))
                    }
                }
                if let t = audio.playhead {
                    Rectangle().fill(Color.primary.opacity(0.8)).frame(width: 1.5, height: height).offset(x: x(t, width))
                }
                if audio.canTrim {
                    handle(.start, at: x0, width: width, height: height)
                    handle(.end, at: x1, width: width, height: height)
                }
            }
            .coordinateSpace(name: "wave")
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { point in
                let t = time(point.x, width)
                if sel.contains(t) { audio.play(from: t) }
            }
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            let step = press.modifiers.contains(.shift) ? 1.0 : 0.1
            audio.nudge(by: press.key == .leftArrow ? -step : step)
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("파형")
    }

    private func x(_ t: Double, _ width: CGFloat) -> CGFloat {
        duration > 0 ? CGFloat(t / duration) * width : 0
    }

    private func time(_ x: CGFloat, _ width: CGFloat) -> Double {
        guard width > 0 else { return 0 }
        return Double(min(max(x, 0), width) / width) * duration
    }

    private func handle(_ which: AudioModel.Handle, at x: CGFloat, width: CGFloat, height: CGFloat) -> some View {
        let active = audio.activeHandle == which
        return Capsule()
            .fill(Theme.accent)
            .frame(width: active ? 6 : 5, height: height)
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.85), lineWidth: 1))
            .frame(width: 22, height: height) // 잡기 쉽게 넓은 자리
            .contentShape(Rectangle())
            .offset(x: x - 11)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("wave"))
                    .onChanged { value in
                        focused = true
                        // 잡은 자리에서 끈 만큼만 옮긴다 (누르기만 하면 고르기만 한다)
                        let dt = width > 0 ? Double(value.translation.width / width) * duration : 0
                        audio.drag(which, by: dt)
                    }
                    .onEnded { _ in audio.endDrag() }
            )
            .help(which == .start ? "시작 손잡이" : "끝 손잡이")
            .accessibilityElement()
            .accessibilityLabel(which == .start ? "시작" : "끝")
            .accessibilityValue(Fmt.timestamp(which == .start ? audio.selection.lowerBound : audio.selection.upperBound))
            .accessibilityAdjustableAction { direction in
                audio.activeHandle = which
                switch direction {
                case .increment: audio.nudge(by: 0.1)
                case .decrement: audio.nudge(by: -0.1)
                @unknown default: break
                }
            }
    }
}

struct AudioDoneCard: View {
    @ObservedObject var audio: AudioModel
    @ObservedObject var model: AppModel
    let saved: AudioModel.Saved

    private var title: String {
        if !saved.cut { return "\(saved.output.title)로 바꿨어요" }
        return saved.output == audio.clip?.format ? "잘랐어요" : "잘라서 \(saved.output.title)로 바꿨어요"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2).foregroundStyle(Theme.success)
                    .frame(width: 28, height: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline)
                    Text("\(Fmt.clipLength(saved.length)) · \(Fmt.bytes(saved.before)) → \(Fmt.bytes(saved.after))")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                IconButton(systemName: "xmark", label: "처음으로", filled: true) { model.audio = nil }
            }

            ResultChip(url: saved.url, isZip: false, symbol: "waveform")
            HStack(spacing: 8) {
                Button {
                    model.reveal(saved.url)
                } label: {
                    Label("Finder에서 보기", systemImage: "magnifyingglass").frame(maxWidth: .infinity)
                }
                .glassButton(prominent: true)
                .tint(Theme.accent)
                .controlSize(.large)

                ShareLink(item: saved.url) {
                    Label("공유…", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                }
                .glassButton()
                .controlSize(.large)
            }
            Button {
                audio.reopen()
            } label: {
                Label("다시 고르기", systemImage: "arrow.uturn.backward")
            }
            .buttonStyle(.link)
            .help("같은 구간에서 다시 골라요")
        }
        .padding(16)
        .card()
    }
}

/// 소리 그림: 파란 판 위의 파형
struct AudioGlyph: View {
    var size: CGFloat = 64

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.2, style: .continuous)
                .fill(Theme.skyLight.opacity(0.55))
                .frame(width: size * 0.6, height: size * 0.6)
                .offset(x: -size * 0.12, y: -size * 0.1)
            RoundedRectangle(cornerRadius: size * 0.2, style: .continuous)
                .fill(LinearGradient(colors: [Theme.sky.opacity(0.7), Theme.sky], startPoint: .bottomLeading, endPoint: .topTrailing))
                .frame(width: size * 0.6, height: size * 0.6)
                .offset(x: size * 0.12, y: size * 0.1)
            Image(systemName: "waveform")
                .font(.system(size: size * 0.28, weight: .bold))
                .foregroundStyle(.white)
                .offset(x: size * 0.12, y: size * 0.1)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
