import AppKit
import SwiftUI
import ZipCore
import FinderieUI
import AudioCore

// 화면 상태를 PNG로 그린다. 실제 작업(압축, 풀기, 오류)은 진짜로 실행해서 그 결과를 그린다.
//   finderie-snap <출력 폴더> <작업 폴더>
// 작업 폴더에 필요한 것: "여행 사진 2026/" 폴더, "회의 자료_최종.zip"(Windows CP949),
//                        "계약서 스캔본.zip"(손상), "급여명세.zip"(암호)
// 보내기 준비 화면은 "제안서 자료/"(windows-test/make_prep_fixture.py)가 있을 때 그린다.
// 용량 줄이기 화면은 "홍보 자료/"(windows-test/make_shrink_fixture.sh)가 있을 때 그린다.
// 압축 화면은 "여행 사진 2026/"이 있을 때만 그린다.

let args = CommandLine.arguments
guard args.count == 3 else {
    print("usage: finderie-snap <out-dir> <work-dir>")
    exit(1)
}
let outDir = URL(fileURLWithPath: args[1])
let work = URL(fileURLWithPath: args[2])

/// 말소리처럼 크기가 오르내리는 30초짜리 wav (22.05kHz 모노): 440Hz 덩어리와 조용한 틈
func makeSpeechLikeWAV() -> Data {
    let rate = 22050
    let count = rate * 30
    var pcm = Data(capacity: count * 2)
    for i in 0..<count {
        let t = Double(i) / Double(rate)
        let phrase = t.truncatingRemainder(dividingBy: 3.2)
        let gate = phrase < 2.4 ? sin(.pi * phrase / 2.4) : 0
        let syllable = 0.55 + 0.45 * sin(2 * .pi * 3.1 * t)
        let swell = 0.6 + 0.4 * sin(2 * .pi * t / 11)
        let v = Int16(20000 * gate * syllable * swell * sin(2 * .pi * 440 * t))
        let u = UInt16(bitPattern: v)
        pcm.append(UInt8(u & 0xFF))
        pcm.append(UInt8(u >> 8))
    }
    return WAV.header(format: WAV.pcm16Format(channels: 1, sampleRate: rate), dataLength: pcm.count) + pcm
}

@MainActor
func spin(_ seconds: Double) {
    RunLoop.main.run(until: Date().addingTimeInterval(seconds))
}

@MainActor
func waitIdle(_ model: AppModel, timeout: Double = 60) {
    let end = Date().addingTimeInterval(timeout)
    spin(0.2)
    while SnapshotSupport.isBusy(model) && Date() < end { spin(0.05) }
    spin(0.3)
}

@MainActor
func render(_ name: String, size fixed: CGSize? = nil, _ makeView: () -> some View) {
    for (scheme, suffix) in [(ColorScheme.light, "light"), (.dark, "dark")] {
        let appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)!
        let root = makeView()
            .frame(width: fixed?.width, height: fixed?.height)
            .environment(\.colorScheme, scheme)
            .background(Color(nsColor: .windowBackgroundColor))
        let host = NSHostingView(rootView: root)
        host.appearance = appearance
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 10, height: 10),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = appearance
        window.contentView = host
        let size = fixed ?? host.fittingSize
        window.setContentSize(size)
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        spin(0.4)
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
        host.cacheDisplay(in: host.bounds, to: rep)
        let file = outDir.appendingPathComponent("\(name)-\(suffix).png")
        try? rep.representation(using: .png, properties: [:])?.write(to: file)
        print("saved \(file.lastPathComponent) \(Int(size.width))x\(Int(size.height))")
    }
}

/// 창은 NavigationSplitView라 테두리 없는 창에 그대로 그리면 툴바가 빠진다.
/// 스냅샷에서는 사이드바 + 제목 막대 흉내 + 도구 화면을 직접 이어 붙인다.
@MainActor
func snapWindow(_ model: AppModel) -> some View {
    HStack(alignment: .top, spacing: 0) {
        SidebarView(model: model)
            .frame(width: MainView.sidebarWidth)
            .frame(maxHeight: .infinity)
        VStack(spacing: 0) {
            HStack {
                Text(model.settings.tab.title).font(.headline)
                Spacer()
                Image(systemName: "gearshape").foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .frame(height: 52)
            Divider()
            ToolDetail(model: model).padding(.top, 12)
            BottomBar(model: model)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 창 크기 셋: 가장 작게 · 처음 여는 크기 · 아주 넓게
let minSize = CGSize(width: WindowSizing.minWidth, height: WindowSizing.minHeight)
let standardSize = CGSize(width: WindowSizing.defaultWidth, height: WindowSizing.defaultHeight)
let wideSize = CGSize(width: 1200, height: 700)

/// 창 장면 하나를 처음 크기로 그리고, also가 true면 가장 작게(-min) · 아주 넓게(-wide)도 그린다
@MainActor
func renderWindow(_ name: String, also: Bool = false, _ model: AppModel) {
    render(name, size: standardSize) { snapWindow(model) }
    guard also else { return }
    render("\(name)-min", size: minSize) { snapWindow(model) }
    render("\(name)-wide", size: wideSize) { snapWindow(model) }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

    let folder = work.appendingPathComponent("여행 사진 2026")
    let windowsZip = work.appendingPathComponent("회의 자료_최종.zip")
    let brokenZip = work.appendingPathComponent("계약서 스캔본.zip")
    let lockedZip = work.appendingPathComponent("급여명세.zip")

    // 이 도구의 설정은 앱(com.mxvixxn.finderie)과 다른 저장소에 저장돼서 실제 앱 설정을 건드리지 않는다
    let defaults = UserDefaults.standard
    defaults.removeObject(forKey: "skipPreview")

    let prepFolder = work.appendingPathComponent("제안서 자료")
    if FileManager.default.fileExists(atPath: prepFolder.path) {
        // P1. 보내기 준비: 기다림
        let p1 = AppModel(loadsHistory: false)
        SnapshotSupport.setTab(p1, prep: true)
        renderWindow("p1-prep-idle", p1)

        // P2. 끌고 들어옴
        SnapshotSupport.setDragging(p1, isExtract: false, summary: "폴더 1개 · 파일 15개 · 8.7 KB")
        renderWindow("p2-prep-dragging", p1)

        // P3. 보고서 (실제로 검사한다)
        let p3 = AppModel(loadsHistory: false)
        p3.prepareNow([prepFolder])
        waitIdle(p3)
        print(SnapshotSupport.describePrep(p3))
        renderWindow("p3-prep-report", also: true, p3)

        // P4. 완료 (실제로 복사본을 만든다)
        SnapshotSupport.runPrepCopy(p3)
        waitIdle(p3)
        print(SnapshotSupport.describePrep(p3))
        renderWindow("p4-prep-done", also: true, p3)
        SnapshotSupport.setTab(p3, prep: false)
    }
    let shrinkFolder = work.appendingPathComponent("홍보 자료")
    if FileManager.default.fileExists(atPath: shrinkFolder.path) {
        // S1. 용량 줄이기: 기다림
        let s1 = AppModel(loadsHistory: false)
        SnapshotSupport.setShrinkTab(s1)
        renderWindow("s1-shrink-idle", s1)

        // S2. 보고서 (실제로 크기를 잰다)
        let s2 = AppModel(loadsHistory: false)
        s2.shrinkNow([shrinkFolder])
        waitIdle(s2)
        print(SnapshotSupport.describeShrink(s2))
        renderWindow("s2-shrink-report", also: true, s2)

        // S3. 완료 (실제로 줄인다)
        SnapshotSupport.runShrinkCopy(s2)
        waitIdle(s2, timeout: 180)
        print(SnapshotSupport.describeShrink(s2))
        renderWindow("s3-shrink-done", also: true, s2)
        SnapshotSupport.setTab(s2, prep: false)
    }
    let convertFolder = work.appendingPathComponent("사진 모음")
    if FileManager.default.fileExists(atPath: convertFolder.path) {
        // C1. 변환: 기다림
        let c1 = AppModel(loadsHistory: false)
        SnapshotSupport.setConvertTab(c1)
        renderWindow("c1-convert-idle", c1)

        // C2. 형식 고르기 (실제로 찾는다)
        let c2 = AppModel(loadsHistory: false)
        c2.settings.convertFormat = .webp
        c2.convertNow([convertFolder])
        waitIdle(c2)
        renderWindow("c2-convert-report", also: true, c2)

        // C3. 완료 (실제로 바꾼다)
        SnapshotSupport.runConvert(c2)
        waitIdle(c2)
        renderWindow("c3-convert-done", also: true, c2)
        SnapshotSupport.setTab(c2, prep: false)
    }
    if FileManager.default.fileExists(atPath: lockedZip.path) {
        // L1. 다른 탭에 있을 때 Finder에서 암호 ZIP 풀기 → 압축 탭으로 바뀌고 암호 카드가 나온다
        let l1 = AppModel(loadsHistory: false)
        SnapshotSupport.setShrinkTab(l1)
        l1.extractNow([lockedZip])
        waitIdle(l1)
        renderWindow("l1-password-needed", l1)

        // L2. 틀린 암호
        SnapshotSupport.retryLastFailure(l1, password: "0000")
        waitIdle(l1)
        renderWindow("l2-wrong-password", also: true, l1)

        // L3. 맞는 암호
        SnapshotSupport.retryLastFailure(l1, password: "1234")
        waitIdle(l1)
        renderWindow("l3-unlocked", l1)
        for line in SnapshotSupport.describe(l1) { print("[locked] \(line)") }

        // L4. 미리보기에서 암호 입력
        let l4 = AppModel(loadsHistory: false)
        SnapshotSupport.setTab(l4, prep: false)
        SnapshotSupport.showPreview(l4, zip: lockedZip)
        waitIdle(l4)
        SnapshotSupport.setPreviewPassword(l4, "1234")
        renderWindow("l4-preview-password", l4)

        // L5. 세부 실패 사유 (재현하기 어려운 것들)
        let samples: [(String, Error)] = [
            ("efbig", ZipError.io(path: "/Volumes/USB/급여명세/2026-10 급여.mov", code: EFBIG, writing: true)),
            ("eacces", ZipError.io(path: "/Library/공용/급여명세", code: EACCES, writing: true)),
            ("nospace", ZipError.notEnoughSpace(needed: 12_400_000_000, available: 3_100_000_000, volume: "Macintosh HD")),
        ]
        for (label, error) in samples {
            let l5 = AppModel(loadsHistory: false)
            SnapshotSupport.setTab(l5, prep: false)
            SnapshotSupport.addFailure(l5, zip: lockedZip, error: error)
            renderWindow("l5-\(label)", l5)
        }
    }

    // A. 오디오 편집 (작업 폴더에 "회의 녹음.wav"가 없으면 만든다)
    let speech = work.appendingPathComponent("회의 녹음.wav")
    if !FileManager.default.fileExists(atPath: speech.path) { try? makeSpeechLikeWAV().write(to: speech) }
    // A1. 기다림
    let a1 = AppModel(loadsHistory: false)
    SnapshotSupport.show(a1, tab: .audio)
    renderWindow("a1-audio-idle", a1)

    // A2. 구간 고르기 (8초 ~ 21초)
    let a2 = AppModel(loadsHistory: false)
    SnapshotSupport.openAudio(a2, speech)
    waitIdle(a2)
    SnapshotSupport.setAudioSelection(a2, start: 8, end: 21)
    renderWindow("a2-audio-editor", also: true, a2)

    // A3. 완료 (실제로 저장한다)
    try? FileManager.default.removeItem(at: work.appendingPathComponent("회의 녹음 (자름).wav"))
    SnapshotSupport.saveAudio(a2)
    waitIdle(a2)
    renderWindow("a3-audio-done", also: true, a2)

    // H1. 최근 작업 (도구 세 가지, 그중 하나는 결과가 지워져서 돋보기가 흐리다)
    let h1 = AppModel(loadsHistory: false)
    SnapshotSupport.addHistory(h1, name: "홍보 자료 (줄임)", tool: "shrink", detail: "용량 줄이기 · 84.2 MB → 21.7 MB",
                               path: work.path, minutesAgo: 2)
    SnapshotSupport.addHistory(h1, name: "회의 녹음 (자름).wav", tool: "audio", detail: "오디오 편집 · 13.0초",
                               path: work.path, minutesAgo: 1)
    SnapshotSupport.addHistory(h1, name: "형식 바꾼 사진", tool: "convert", detail: "사진 포맷 변경 · JPG 12장",
                               path: "/없는 경로/형식 바꾼 사진", minutesAgo: 45)
    SnapshotSupport.addHistory(h1, name: "여행 사진 2025.zip", tool: "compress", detail: "압축 · 1.4 GB",
                               path: work.path, minutesAgo: 60 * 26)
    SnapshotSupport.show(h1, tab: .history)
    renderWindow("h1-history", also: true, h1)

    // H2. 최근 작업이 비었을 때
    let h2 = AppModel(loadsHistory: false)
    SnapshotSupport.show(h2, tab: .history)
    renderWindow("h2-history-empty", h2)

    guard FileManager.default.fileExists(atPath: folder.path) else { return }

    // 1. 기다림
    let idle = AppModel(loadsHistory: false)
    SnapshotSupport.show(idle, tab: .zip) // 앞 장면(최근 작업)의 탭 설정이 남지 않게
    SnapshotSupport.addHistory(idle, name: "여행 사진 2025.zip", tool: "compress", detail: "압축 · 1.4 GB",
                               path: windowsZip.path, minutesAgo: 3)
    SnapshotSupport.addHistory(idle, name: "회의 자료_최종", tool: "extract", detail: "풀기 · 12개 파일 · 한글 이름 복원(CP949)",
                               path: folder.path, minutesAgo: 60 * 26)
    renderWindow("1-idle", also: true, idle)

    // 2. 끌고 들어옴
    SnapshotSupport.setDragging(idle, isExtract: false, summary: "폴더 1개 · 파일 236개 · 1.9 GB")
    renderWindow("2-dragging", idle)

    // 2b. 압축 전 옵션 카드
    let draft = AppModel(loadsHistory: false)
    draft.settings.skipCompressOptions = false
    SnapshotSupport.show(draft, tab: .zip)
    SnapshotSupport.showCompressDraft(draft, urls: [folder])
    waitIdle(draft)
    renderWindow("2b-compress-options", also: true, draft)

    // 3. 미리보기 (실제 Windows CP949 ZIP을 읽는다)
    let preview = AppModel(loadsHistory: false)
    SnapshotSupport.show(preview, tab: .zip)
    SnapshotSupport.showPreview(preview, zip: windowsZip)
    waitIdle(preview)
    renderWindow("3-preview", also: true, preview)

    // 3b. 파일이 많은 ZIP 미리보기를 짧은 창에서: 아래 풀 위치 · 풀기 줄이 보여야 한다
    let manyZip = work.appendingPathComponent("분기 자료.zip")
    if FileManager.default.fileExists(atPath: manyZip.path) {
        let manyPreview = AppModel(loadsHistory: false)
        SnapshotSupport.show(manyPreview, tab: .zip)
        SnapshotSupport.showPreview(manyPreview, zip: manyZip)
        waitIdle(manyPreview)
        render("3b-preview-many-min", size: minSize) { snapWindow(manyPreview) }
    }

    // 4. 작업 중 (예시 값)
    let working = AppModel(loadsHistory: false)
    SnapshotSupport.show(working, tab: .zip)
    SnapshotSupport.addRunningExample(working, folder: folder, zip: windowsZip)
    renderWindow("4-working", working)

    // 5. 완료 (실제로 풀고 압축한다)
    let done = AppModel(loadsHistory: false)
    SnapshotSupport.show(done, tab: .zip)
    done.settings.skipPreview = true
    done.settings.skipCompressOptions = true
    done.accept([windowsZip])
    waitIdle(done)
    done.accept([folder])
    waitIdle(done)
    renderWindow("5-done", also: true, done)

    // 6. 오류 (실제로 암호 ZIP과 손상된 ZIP을 풀어 본다)
    let failed = AppModel(loadsHistory: false)
    SnapshotSupport.show(failed, tab: .zip)
    failed.accept([lockedZip])
    waitIdle(failed)
    failed.accept([brokenZip])
    waitIdle(failed)
    renderWindow("6-error", also: true, failed)

    // 5b. 짧은 창에 끝난 카드가 많이 쌓임 (완료 4 · 실패 2): 카드만 스크롤되고 놓는 칸은 보여야 한다
    let many = AppModel(loadsHistory: false)
    SnapshotSupport.show(many, tab: .zip)
    many.settings.skipPreview = true
    many.settings.skipCompressOptions = true
    for url in [windowsZip, folder, windowsZip, folder, lockedZip, brokenZip] {
        many.accept([url])
        waitIdle(many)
    }
    render("5b-many-jobs-min", size: minSize) { snapWindow(many) }

    // 5c. 아주 긴 이름의 결과 파일: 제목은 가운데에서 감기고, 결과 칩은 카드 폭에서 가운데 잘림
    let longFolder = work.appendingPathComponent("2026년 하반기 마케팅 캠페인 최종 보고서 및 첨부 자료 모음 (디자인팀 검토 완료본, 수정 3차 반영)")
    try? FileManager.default.createDirectory(at: longFolder, withIntermediateDirectories: true)
    try? Data("보고서".utf8).write(to: longFolder.appendingPathComponent("요약.txt"))
    let long = AppModel(loadsHistory: false)
    SnapshotSupport.show(long, tab: .zip)
    long.accept([longFolder])
    waitIdle(long)
    render("5c-long-name-min", size: minSize) { snapWindow(long) }
    render("5c-long-name-wide", size: wideSize) { snapWindow(long) }
    many.settings.skipPreview = false
    many.settings.skipCompressOptions = false
    done.settings.skipPreview = false
    done.settings.skipCompressOptions = false

    // 설정 창
    render("7-settings") { SettingsView(settings: AppSettings()) }

    for (label, model) in [("done", done), ("error", failed)] {
        for line in SnapshotSupport.describe(model) { print("[\(label)] \(line)") }
    }
}
