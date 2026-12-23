import AppKit
import SwiftUI
import ZipCore

// MARK: - 진행 중

struct ActiveSection: View {
    @ObservedObject var model: AppModel
    let jobs: [Job]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.groupSpacing) {
            HStack {
                Text("진행 중 · \(jobs.count)개").font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Button("모두 멈추기") { model.cancelAll() }
                    .buttonStyle(.link)
                    .font(.callout)
            }
            .padding(.horizontal, 2)
            ForEach(jobs) { job in
                JobProgressCard(job: job, model: model)
            }
        }
    }
}

struct JobProgressCard: View {
    @ObservedObject var job: Job
    @ObservedObject var model: AppModel

    private var isFolder: Bool {
        job.inputs.count > 1 || (try? job.inputs.first?.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }
    private var symbol: String { job.kind == .extract ? AppTab.zip.symbol : isFolder ? "folder" : "doc" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if job.phase == .queued {
                ToolHeader(title: job.displayName, subtitle: "기다리는 중…", symbol: symbol) {
                    Button("멈추기") { model.cancel(job) }.glassButton().controlSize(.small)
                }
            } else {
                ToolHeader(title: job.displayName, subtitle: "\(job.kind.workingTitle) \(Int(job.fraction * 100))%", symbol: symbol) {}
                WorkingRows(value: job.fraction, name: job.currentName.isEmpty ? "준비 중…" : job.currentName, detail: detailLine) {
                    model.cancel(job)
                }
            }
        }
        .padding(Theme.cardInset)
        .card()
    }

    private var detailLine: String {
        guard job.totalBytes > 0 else { return "크기를 세는 중…" }
        var parts = ["\(Fmt.bytes(UInt64(job.fraction * Double(job.totalBytes)))) / \(Fmt.bytes(job.totalBytes))"]
        if job.bytesPerSecond > 0 { parts.append("초당 \(Fmt.bytes(UInt64(job.bytesPerSecond)))") }
        if let left = job.secondsLeft { parts.append(Fmt.timeLeft(left)) }
        return parts.joined(separator: " · ")
    }

}

/// 얇은 진행 막대 (6pt)
struct ProgressBar: View {
    let value: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.09))
                Capsule().fill(Theme.accent).frame(width: max(6, geo.size.width * min(max(value, 0), 1)))
            }
        }
        .frame(height: 6)
        .animation(.linear(duration: 0.2), value: value)
    }
}

// MARK: - 완료 · 오류

struct FinishedSection: View {
    @ObservedObject var model: AppModel
    let jobs: [Job]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.groupSpacing) {
            if jobs.count > 1 {
                HStack {
                    Text("끝난 작업 · \(jobs.count)개").font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Button("모두 지우기") { model.clearFinished() }
                        .buttonStyle(.link)
                        .font(.callout)
                }
                .padding(.horizontal, 2)
            }
            ForEach(Array(jobs.enumerated()), id: \.element.id) { i, job in
                if i == 0 || job.failure?.needsPassword == true {
                    if job.phase == .failed { ErrorCard(job: job, model: model) } else { DoneCard(job: job, model: model) }
                } else {
                    CompactFinishedRow(job: job, model: model)
                }
            }
        }
    }
}

struct DoneCard: View {
    @ObservedObject var job: Job
    @ObservedObject var model: AppModel

    var body: some View {
        ResultCard(symbol: "checkmark.circle.fill", tint: Theme.success,
                   title: job.kind.doneTitle,
                   close: ("카드 닫기", { model.dismiss(job) })) {
            Text(job.summary)
        } content: {
            if let url = job.resultURL {
                ResultActions(url: url, isZip: job.kind == .compress, model: model)
            }
        }
    }
}

/// 결과 파일. 끌어서 메일이나 메신저에 바로 넣을 수 있다.
struct ResultChip: View {
    let url: URL
    let isZip: Bool
    /// 있으면 폴더 대신 이 아이콘 (소리 파일 등)
    var symbol: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if isZip {
                    ZipperGlyph(size: 26)
                } else if let symbol {
                    Image(systemName: symbol).font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.sky)
                } else {
                    Image(systemName: "folder.fill").font(.system(size: 18)).foregroundStyle(Theme.skyLight)
                }
            }
            .frame(width: 40, height: 40)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .shadow(color: .black.opacity(0.12), radius: 1.5, y: 1)
            Text(url.lastPathComponent).font(.headline).lineLimit(1).truncationMode(.middle)
            Image(systemName: "line.3.horizontal")
                .font(.headline)
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
        .contentShape(Rectangle())
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .help("끌어서 다른 앱에 놓기")
        .accessibilityElement(children: .combine)
        .accessibilityHint("끌어서 다른 앱에 놓을 수 있어요")
    }
}

struct ErrorCard: View {
    @ObservedObject var job: Job
    @ObservedObject var model: AppModel
    @State private var password = ""
    @FocusState private var passwordFocused: Bool

    var body: some View {
        let f = job.failure
        FailureCard(title: f?.title ?? "작업을 마치지 못했어요", reason: f?.reason ?? "", location: f?.location,
                    hint: f?.hint ?? ToolFailure.tryLater, note: f?.cleanupNote) {
            if f?.needsPassword == true {
                HStack(spacing: 8) {
                    Image(systemName: "lock.fill").foregroundStyle(Theme.accent).accessibilityHidden(true)
                    SecureField("암호", text: $password)
                        .textFieldStyle(.roundedBorder)
                        .focused($passwordFocused)
                        .onSubmit(unlock)
                }
                .frame(maxWidth: 320)
                .onAppear { passwordFocused = true }
            }
        } buttons: {
            if f?.needsPassword == true {
                FailureButtons(close: { model.dismiss(job) }, again: ("풀기", unlock), disabled: password.isEmpty,
                               escCloses: false)
            } else {
                FailureButtons(close: { model.dismiss(job) },
                               again: f?.retryable ?? true ? (ToolFailureCard.retry, { model.retry(job) }) : nil, escCloses: false)
            }
        }
    }

    private func unlock() {
        guard !password.isEmpty else { return }
        model.retry(job, password: password)
    }
}

struct CompactFinishedRow: View {
    @ObservedObject var job: Job
    @ObservedObject var model: AppModel

    var body: some View {
        let failed = job.phase == .failed
        HStack(spacing: 12) {
            Image(systemName: failed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.title3)
                .foregroundStyle(failed ? Theme.warning : Theme.success)
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(failed ? (job.failure?.title ?? "실패") : "\(Fmt.quoted(job.displayName)) \(job.kind.doneTitle)")
                    .font(.headline).lineLimit(1).truncationMode(.middle)
                Text(failed ? (job.failure?.reason ?? "") : job.summary)
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if let url = job.resultURL {
                IconButton(systemName: "magnifyingglass", label: "Finder에서 보기") { model.reveal(url) }
            } else if failed && job.failure?.retryable == true {
                IconButton(systemName: "arrow.clockwise", label: "다시 시도") { model.retry(job) }
            }
            IconButton(systemName: "xmark", label: "카드 닫기", filled: true) { model.dismiss(job) }
        }
        .padding(.leading, Theme.cardInset)
        .padding(.trailing, 10)
        .padding(.vertical, 11)
        .card()
    }
}
