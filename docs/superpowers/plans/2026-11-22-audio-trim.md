# 소리 자르기 · 바꾸기 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 사이드바 '바꾸기' 묶음에 "소리 자르기 · 바꾸기"를 더한다. mp3 · wav 하나를 받아 파형 위 손잡이로 남길 구간을 고르고, 형식 그대로(mp3는 다시 인코딩 없이) 또는 mp3 → wav로 새 파일을 만든다.

**Architecture:** 새 `AudioCore` 대상이 파일 형식 일을 맡는다. mp3 프레임 읽기 · 자르기(`MP3`), wav 읽기 · 자르기(`WAV`), 둘을 묶는 `AudioClip`(열기 · 크기 계산 · 저장 · 이름), 파형(`Waveform`)이 여기 있다. `FinderieUI`의 `AudioModel`이 화면 상태(여는 중 → 고르기 → 저장 중 → 완료 / 오류)와 재생을 맡고, `AudioScreen`이 그린다. `AppModel`은 다른 도구처럼 `audio: AudioModel?`를 들고 사이드바 · 놓기 · Finder 메뉴를 잇는다.

**Tech Stack:** Swift 6 toolchain, SwiftPM (tools 5.9), SwiftUI, AVFoundation (`AVAudioFile` 읽기, `AVAudioEngine` 재생), XCTest, 화면 확인 도구 `finderie-snap`

**Spec:** `docs/superpowers/specs/2026-11-22-audio-trim-design.md`

## Global Constraints

- 최소 macOS 14 (`.macOS(.v14)`). **새 외부 의존성 없음** — LAME · ffmpeg 넣지 않는다.
- mp3 → mp3는 **절대 다시 인코딩하지 않는다** (프레임 바이트를 그대로 옮긴다).
- **원본 파일은 바꾸지 않는다.** 새 파일은 원본과 같은 폴더에 만든다.
- 받는 형식은 확장자 `mp3` · `wav` · `wave`(대소문자 무시)뿐. 출력은 mp3 → mp3, mp3 → wav, wav → wav.
- 기존 `AppTab` 원시값(`prep` · `shrink` · `convert` · `zip` · `history`)은 바꾸지 않는다. 새 원시값은 `audio`.
- 도구 화면 폭 460, 사이드바 폭 190 그대로.
- 사용자에게 보이는 문구는 한국어, 주석도 한국어, 식별자는 영어.
- 커밋 메시지는 `영역: 설명` (한국어), 끝에 `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- 작업 브랜치는 `feature/audio-trim` (main에서 만든다). push하지 않는다.

## Review Focus

1. **실제 인코더가 만든 VBR mp3** (Xing + LAME 확장 정보): 자른 파일을 QuickTime · 음악 앱에서 열면 길이가 맞게 보여야 한다 → Task 2 `testVBRSourceGetsXingTag`, Task 8 Step 3 실제 파일 확인
2. **큰 ID3v2 태그(표지 그림) · 푸터 플래그**: 태그를 건너뛰고 프레임을 찾으며, 자른 파일에 태그가 그대로 남아야 한다 → Task 1 `testSkipsTagsAndHeaderFrame`, Task 2 `testCutKeepsTagsAndFrames`
3. **프레임 사이 쓰레기 바이트 · 끝이 잘린 마지막 프레임** (내려받다 만 파일): 다시 맞춰 읽고, 잘린 프레임은 버려야 한다 → Task 1 `testResyncsOverJunk`, `testDropsTruncatedLastFrame`
4. **구간 끝자락**: 처음 · 끝까지 고르기, 손잡이 최소 0.5초, 0.5초보다 짧은 파일, "59.96초" 같은 반올림 표시 → Task 5 `testHandlesClampAndKeepMinimum`, `testShortFileCannotTrim`, `testClipLengthFormatting`
5. **24비트 · WAVE_FORMAT_EXTENSIBLE · 홀수 길이 덩어리가 앞뒤에 있는 wav**: 샘플이 비트 단위로 그대로 옮겨져야 한다 → Task 3 `testParsesExtensible24WithOddChunks`, `testWriteIsBitExact`

---

### Task 1: AudioCore 대상과 mp3 프레임 읽기

**Files:**
- Modify: `Package.swift` — `.target(name: "AudioCore", dependencies: ["ZipCore"])` (주석: "소리 자르기 · 바꾸기 (mp3 프레임 자르기, wav 자르기, mp3 → wav)"), `.testTarget(name: "AudioCoreTests", dependencies: ["AudioCore"])`
- Create: `Sources/AudioCore/AudioError.swift`, `Sources/AudioCore/MP3.swift`
- Create: `Tests/AudioCoreTests/Fixtures.swift`, `Tests/AudioCoreTests/MP3ParseTests.swift`

**Interfaces:**
- Produces:
  ```swift
  public enum AudioError: LocalizedError, Equatable {
      case notAudio        // "mp3나 wav 파일을 놓아 주세요"
      case unreadableMP3   // "이 mp3는 읽을 수 없어요"
      case unsupportedWAV  // "이 wav 형식은 자를 수 없어요"
  }
  public enum MP3 {
      public enum HeaderKind: Sendable, Equatable { case xing, info, vbri }
      public static func parse(_ data: Data) throws -> MP3Info
  }
  public struct MP3Info: Sendable, Equatable {
      public let sampleRate: Int
      public let channels: Int
      public let samplesPerFrame: Int          // MPEG-1 1152, MPEG-2 · 2.5 576
      public let frames: [Range<Int>]          // 오디오 프레임의 바이트 범위 (머리 프레임 제외)
      public let bitrateIndexes: [UInt8]       // frames와 같은 순서
      public let firstHeader: UInt32           // 첫 오디오 프레임의 4바이트 머리 (Xing 프레임을 만들 때 본뜬다)
      public let id3v2: Range<Int>?            // 맨 앞 ID3v2 (푸터 포함)
      public let id3v1: Range<Int>?            // 맨 끝 128바이트 "TAG"
      public let headerFrame: MP3.HeaderKind?  // 원본에 있던 Xing/Info/VBRI 머리 프레임
      public var frameDuration: Double { Double(samplesPerFrame) / Double(sampleRate) }
      public var duration: Double { Double(frames.count) * frameDuration }
  }
  ```
- Test fixtures (`Fixtures.swift`, 이 대상 안에서만):
  `Fixture.frame(bitrateIndex: UInt8 = 9, padding: Bool = false) -> Data` (MPEG-1 L3 44.1kHz 스테레오, CRC 없음, 머리 뒤는 0 = 무음; 9번 128kbps는 417바이트),
  `Fixture.mpeg2Mono64k() -> Data` (머리 `FF F3 80 C0`, 208바이트),
  `Fixture.headerFrame(_ tag: String, frames: Int, bytes: Int) -> Data` (frame(9)의 4+32 위치에 tag, "VBRI"가 아니면 그 뒤에 flags 3 · frames · bytes를 빅엔디언 UInt32로),
  `Fixture.id3v2(bodySize: Int, footer: Bool = false) -> Data`, `Fixture.id3v1: Data` ("TAG" + 125바이트),
  `Fixture.mp3(frames: Int, bitrates: [UInt8]? = nil, head: Data = Data(), tail: Data = Data()) -> Data`,
  `Fixture.write(_ data: Data, _ name: String, in dir: URL) -> URL`

- [ ] **Step 1: 실패하는 테스트 쓰기** — `MP3ParseTests.swift`

  ```swift
  func testParsesPlainCBR() throws {
      let info = try MP3.parse(Fixture.mp3(frames: 100))
      XCTAssertEqual(info.frames.count, 100)
      XCTAssertEqual([info.sampleRate, info.channels, info.samplesPerFrame], [44100, 2, 1152])
      XCTAssertEqual(info.duration, 100 * 1152 / 44100.0, accuracy: 1e-9)
      XCTAssertNil(info.id3v2); XCTAssertNil(info.id3v1); XCTAssertNil(info.headerFrame)
  }
  func testSkipsTagsAndHeaderFrame() throws {
      let head = Fixture.id3v2(bodySize: 5000, footer: true) + Fixture.headerFrame("Info", frames: 100, bytes: 101 * 417)
      let data = Fixture.mp3(frames: 100, head: head, tail: Fixture.id3v1)
      let info = try MP3.parse(data)
      XCTAssertEqual(info.frames.count, 100)
      XCTAssertEqual(info.id3v2, 0..<5020)
      XCTAssertEqual(info.id3v1, (data.count - 128)..<data.count)
      XCTAssertEqual(info.headerFrame, .info)
      XCTAssertEqual(info.frames.first?.lowerBound, 5020 + 417)
  }
  func testVBRIHeaderFrameIsDropped() throws {
      let info = try MP3.parse(Fixture.mp3(frames: 10, head: Fixture.headerFrame("VBRI", frames: 10, bytes: 0)))
      XCTAssertEqual(info.headerFrame, .vbri); XCTAssertEqual(info.frames.count, 10)
  }
  func testResyncsOverJunk() throws {
      let junk = Data((0..<37).map { UInt8($0 % 200) })   // 0xFF 없음
      let info = try MP3.parse(Fixture.mp3(frames: 10) + junk + Fixture.mp3(frames: 10))
      XCTAssertEqual(info.frames.count, 20)
  }
  func testDropsTruncatedLastFrame() throws {
      let info = try MP3.parse(Fixture.mp3(frames: 10) + Fixture.frame().prefix(200))
      XCTAssertEqual(info.frames.count, 10)
  }
  func testMPEG2Mono() throws {
      let info = try MP3.parse(Data((0..<20).flatMap { _ in Fixture.mpeg2Mono64k() }))
      XCTAssertEqual([info.sampleRate, info.channels, info.samplesPerFrame, info.frames.count], [22050, 1, 576, 20])
      XCTAssertEqual(info.frames[1].lowerBound, 208)
  }
  func testVBRBitratesAreRecorded() throws {
      let info = try MP3.parse(Fixture.mp3(frames: 4, bitrates: [9, 11, 9, 11]))
      XCTAssertEqual(info.bitrateIndexes, [9, 11, 9, 11])
  }
  func testRejectsNonMP3() {
      XCTAssertThrowsError(try MP3.parse(Data(repeating: 0x41, count: 4000))) { XCTAssertEqual($0 as? AudioError, .unreadableMP3) }
  }
  func testRejectsLayerIIAndFreeFormat() {
      let layer2 = Data((0..<10).flatMap { _ in [0xFF, 0xFD, 0x90, 0x00] + [UInt8](repeating: 0, count: 413) })
      let free = Data((0..<10).flatMap { _ in [0xFF, 0xFB, 0x00, 0x00] + [UInt8](repeating: 0, count: 413) })
      for data in [layer2, free] {
          XCTAssertThrowsError(try MP3.parse(data)) { XCTAssertEqual($0 as? AudioError, .unreadableMP3) }
      }
  }
  ```

- [ ] **Step 2: 실패 확인** — Run: `swift test --filter AudioCoreTests`. Expected: 컴파일 실패 (`MP3` 없음).

- [ ] **Step 3: `MP3.parse` 구현** (`Sources/AudioCore/MP3.swift`, 오류 문구는 `AudioError.swift`의 `errorDescription`)

  규칙 (프레임 표는 MPEG 오디오 표준 그대로):
  - 앞: `"ID3"`면 길이 = 10 + syncsafe 크기(6~9번 바이트) + (플래그 0x10이면 10).
  - 뒤: 마지막 128바이트가 `"TAG"`면 id3v1. 그 앞(또는 파일 끝 앞) 32바이트가 `"APETAGEX"`면 APE 꼬리로 보고 오디오 끝을 그 태그 시작(크기 필드 = 12번 바이트 LE UInt32, 머리 플래그 bit31이면 +32)으로 당긴다.
  - 머리: `b0 == 0xFF && b1 & 0xE0 == 0xE0`, 판(b1>>3 &3: 3=MPEG-1, 2=MPEG-2, 0=MPEG-2.5, 1=무효), Layer III(b1>>1 &3 == 1)만, 비트레이트 번호 1…14만(0=free, 15=무효), 샘플레이트 번호 0…2만. 길이 = MPEG-1 `144*br/sr + pad`, 그 밖 `72*br/sr + pad`.
  - 첫 머리를 찾을 때와 다시 맞출 때는 **그 다음 머리도 올바르고 판 · 샘플레이트 · 채널 수가 같을 때만** 받는다 (우연한 0xFF 막기). 한 번 잡은 뒤에는 판 · 샘플레이트가 다른 머리는 무효로 본다.
  - 프레임이 오디오 끝을 넘으면 버리고 멈춘다. 무효인 자리에서는 1바이트씩 넘어가며 다음 올바른 머리를 찾는다.
  - 첫 오디오 프레임의 `4 + 사이드 정보 길이`(MPEG-1 스테레오 32 · 모노 17, 그 밖 스테레오 17 · 모노 9)에 `"Xing"`/`"Info"`, 또는 4+32에 `"VBRI"`가 있으면 그 프레임은 `frames`에서 빼고 `headerFrame`에 적는다.
  - 프레임이 하나도 없으면 `AudioError.unreadableMP3`.

- [ ] **Step 4: 통과 확인** — Run: `swift test --filter AudioCoreTests`. Expected: 9 tests passed.

- [ ] **Step 5: Commit**
  ```bash
  git add Package.swift Sources/AudioCore Tests/AudioCoreTests
  git commit -m "소리: mp3 프레임 읽기 (AudioCore)"
  ```

### Task 2: mp3 자르기 (다시 인코딩 없이)

**Files:**
- Modify: `Sources/AudioCore/MP3.swift`
- Create: `Tests/AudioCoreTests/MP3CutTests.swift`

**Interfaces:**
- Consumes: `MP3Info`, `MP3.parse` (Task 1)
- Produces:
  ```swift
  extension MP3 {
      /// 가장 가까운 프레임 경계로 맞춘 프레임 번호 구간. 0…frames.count 안, 최소 1프레임.
      public static func frames(_ info: MP3Info, start: Double, end: Double) -> Range<Int>
      /// ID3v2 + (원본에 머리 프레임이 있었으면) 새 Xing/Info 프레임 + 고른 프레임 + ID3v1
      public static func cut(_ data: Data, _ info: MP3Info, frames: Range<Int>) -> Data
      /// cut(...).count와 항상 같다 (데이터 없이 계산)
      public static func cutSize(_ info: MP3Info, frames: Range<Int>) -> Int
  }
  ```

- [ ] **Step 1: 실패하는 테스트 쓰기** — `MP3CutTests.swift`

  ```swift
  func testFrameRangeRoundsToNearestBoundary() throws {
      let info = try MP3.parse(Fixture.mp3(frames: 100))
      XCTAssertEqual(MP3.frames(info, start: 0.04, end: 1.0), 2..<38)
  }
  func testFrameRangeClampsAndKeepsOneFrame() throws {
      let info = try MP3.parse(Fixture.mp3(frames: 100))
      XCTAssertEqual(MP3.frames(info, start: -1, end: 999), 0..<100)
      XCTAssertEqual(MP3.frames(info, start: 0.5, end: 0.5), 19..<20)
  }
  func testCutKeepsTagsAndFrames() throws {
      let tag2 = Fixture.id3v2(bodySize: 100)
      let data = Fixture.mp3(frames: 100, head: tag2, tail: Fixture.id3v1)
      let info = try MP3.parse(data)
      let out = MP3.cut(data, info, frames: 10..<20)
      XCTAssertEqual(out, tag2 + data[info.frames[10].lowerBound..<info.frames[19].upperBound] + Fixture.id3v1)
      XCTAssertEqual(MP3.cutSize(info, frames: 10..<20), out.count)
      let back = try MP3.parse(out)
      XCTAssertEqual(back.frames.count, 10); XCTAssertNil(back.headerFrame)
  }
  func testCutRewritesInfoHeader() throws {
      let data = Fixture.mp3(frames: 100, head: Fixture.headerFrame("Info", frames: 100, bytes: 101 * 417))
      let info = try MP3.parse(data)
      let out = MP3.cut(data, info, frames: 10..<30)
      let back = try MP3.parse(out)
      XCTAssertEqual(back.headerFrame, .info); XCTAssertEqual(back.frames.count, 20)
      XCTAssertEqual(String(decoding: out[36..<40], as: UTF8.self), "Info")
      XCTAssertEqual(out.uint32BE(at: 44), 20)                                   // 프레임 수
      XCTAssertEqual(Int(out.uint32BE(at: 48)), back.frames[0].lowerBound + 20 * 417) // 머리 프레임 포함 바이트 수
      XCTAssertEqual(MP3.cutSize(info, frames: 10..<30), out.count)
  }
  func testVBRSourceGetsXingTag() throws {
      let data = Fixture.mp3(frames: 40, bitrates: (0..<40).map { $0 % 2 == 0 ? 9 : 11 },
                             head: Fixture.headerFrame("Xing", frames: 40, bytes: 0))
      let info = try MP3.parse(data)
      let out = MP3.cut(data, info, frames: 5..<25)
      XCTAssertEqual(String(decoding: out[36..<40], as: UTF8.self), "Xing")
      XCTAssertEqual(MP3.cutSize(info, frames: 5..<25), out.count)
  }
  func testVBRIBecomesXing() throws {
      let data = Fixture.mp3(frames: 20, bitrates: (0..<20).map { $0 % 2 == 0 ? 9 : 11 },
                             head: Fixture.headerFrame("VBRI", frames: 20, bytes: 0))
      let out = MP3.cut(data, try MP3.parse(data), frames: 0..<20)
      XCTAssertEqual(try MP3.parse(out).headerFrame, .xing)
      XCTAssertNil(out.range(of: Data("VBRI".utf8)))
  }
  func testCutDecodesWithAVAudioFile() throws {
      let data = Fixture.mp3(frames: 100, head: Fixture.headerFrame("Info", frames: 100, bytes: 101 * 417))
      let out = MP3.cut(data, try MP3.parse(data), frames: 10..<30)
      let url = Fixture.write(out, "cut.mp3", in: FileManager.default.temporaryDirectory)
      XCTAssertEqual(try AVAudioFile(forReading: url).length, 20 * 1152)
  }
  ```
  (`Data.uint32BE(at:)`는 `Fixtures.swift`의 테스트 도우미.)

- [ ] **Step 2: 실패 확인** — Run: `swift test --filter AudioCoreTests.MP3CutTests`. Expected: 컴파일 실패 (`MP3.frames` 없음).

- [ ] **Step 3: 구현**
  - `frames`: `lo = Int((start / fd).rounded())`, `hi = Int((end / fd).rounded())`, 둘 다 `0...count`로 자르고, `hi <= lo`면 `hi = min(lo + 1, count)`, 그래도 같으면 `lo = hi - 1`.
  - 새 머리 프레임 (원본 `headerFrame != nil`일 때만): `firstHeader`를 본떠 padding 비트 0, protection 비트 1(CRC 없음). 그 길이가 `4 + 사이드 정보 + 16`보다 짧으면 비트레이트 번호를 그 이상이 되는 가장 작은 번호로 올린다. 나머지는 0, `4 + 사이드 정보` 위치에 태그 — 남길 프레임들의 `bitrateIndexes`가 모두 같으면 `"Info"`, 아니면 `"Xing"` — 그 뒤 flags `0x00000003`, 프레임 수, 바이트 수(이 머리 프레임 + 남긴 프레임 바이트의 합)를 빅엔디언 UInt32로. LAME 확장 정보 · TOC는 넣지 않는다.
  - `cut`은 `id3v2` 바이트 + 머리 프레임 + `frames[range]` 바이트들 + `id3v1` 바이트. APE 태그는 옮기지 않는다.

- [ ] **Step 4: 통과 확인** — Run: `swift test --filter AudioCoreTests`. Expected: 16 tests passed.

- [ ] **Step 5: Commit** — `git add -A Sources/AudioCore Tests/AudioCoreTests && git commit -m "소리: mp3를 다시 인코딩하지 않고 자르기"`

### Task 3: wav 읽기 · 자르기

**Files:**
- Create: `Sources/AudioCore/WAV.swift`, `Tests/AudioCoreTests/WAVTests.swift`
- Modify: `Tests/AudioCoreTests/Fixtures.swift` — `Fixture.wav(channels: Int = 2, sampleRate: Int = 44100, bits: Int = 16, frames: Int, formatTag: UInt16 = 1, extensible: Bool = false, oddChunkBefore: Bool = false, listAfter: Bool = false) -> Data` (샘플 바이트 k번째 = `UInt8(truncatingIfNeeded: k)`), `Fixture.wavPCM16(sampleRate: Int, samples: [Int16]) -> Data` (모노)

**Interfaces:**
- Produces:
  ```swift
  public struct WAVInfo: Sendable, Equatable {
      public let format: Data        // 'fmt ' 덩어리 본문 그대로
      public let channels: Int
      public let sampleRate: Int
      public let blockAlign: Int     // 샘플 프레임 하나의 바이트 수
      public let dataRange: Range<Int>
      public var frameCount: Int { dataRange.count / blockAlign }
      public var duration: Double { Double(frameCount) / Double(sampleRate) }
  }
  public enum WAV {
      /// PCM(1) · 실수(3) · EXTENSIBLE(0xFFFE, 하위 형식이 PCM이나 실수)만. 그 밖은 unsupportedWAV.
      public static func parse(_ data: Data) throws -> WAVInfo
      /// RIFF · WAVE · fmt · data 머리 (data 바로 앞까지)
      public static func header(format: Data, dataLength: Int) -> Data
      /// header + data + (data 길이가 홀수면 1바이트 채움)의 전체 크기
      public static func fileSize(formatLength: Int, dataLength: Int) -> Int
      /// 16비트 PCM fmt 본문 (16바이트)
      public static func pcm16Format(channels: Int, sampleRate: Int) -> Data
      /// 고른 샘플 프레임을 비트 그대로 새 파일에 쓴다 (1 MB씩 나눠 쓰기, cancel 확인)
      public static func write(_ data: Data, _ info: WAVInfo, frames: Range<Int>, to url: URL,
                               progress: (Double) -> Void, cancel: CancelToken) throws
  }
  ```

- [ ] **Step 1: 실패하는 테스트 쓰기** — `WAVTests.swift`

  ```swift
  func testParsesPCM16() throws {
      let info = try WAV.parse(Fixture.wav(frames: 1000))
      XCTAssertEqual([info.channels, info.sampleRate, info.blockAlign, info.frameCount], [2, 44100, 4, 1000])
      XCTAssertEqual(info.dataRange.lowerBound, 44)
  }
  func testParsesExtensible24WithOddChunks() throws {
      let info = try WAV.parse(Fixture.wav(bits: 24, frames: 1001, extensible: true, oddChunkBefore: true, listAfter: true))
      XCTAssertEqual([info.blockAlign, info.frameCount], [6, 1001])
  }
  func testRejectsADPCMAndNonRIFF() {
      for data in [Fixture.wav(frames: 10, formatTag: 0x0011), Data("hello".utf8)] {
          XCTAssertThrowsError(try WAV.parse(data)) { XCTAssertEqual($0 as? AudioError, .unsupportedWAV) }
      }
  }
  func testWriteIsBitExact() throws {
      let data = Fixture.wav(frames: 1000)
      let info = try WAV.parse(data)
      let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).wav")
      try WAV.write(data, info, frames: 100..<400, to: url, progress: { _ in }, cancel: CancelToken())
      let out = try Data(contentsOf: url)
      let back = try WAV.parse(out)
      XCTAssertEqual(back.format, info.format); XCTAssertEqual(back.frameCount, 300)
      XCTAssertEqual(out[back.dataRange], data[(44 + 400)..<(44 + 1600)])
      XCTAssertEqual(out.count, WAV.fileSize(formatLength: 16, dataLength: 1200))
      XCTAssertEqual(try AVAudioFile(forReading: url).length, 300)
  }
  func testFileSizePadsOddData() {
      XCTAssertEqual(WAV.fileSize(formatLength: 16, dataLength: 3), 48)
  }
  func testDataLengthBeyondFileIsClamped() throws {
      var data = Fixture.wav(frames: 100)
      data.replaceSubrange(40..<44, with: [0xFF, 0xFF, 0xFF, 0xFF])   // 스트리밍 기록기가 남기는 값
      XCTAssertEqual(try WAV.parse(data).frameCount, 100)
  }
  ```

- [ ] **Step 2: 실패 확인** — Run: `swift test --filter AudioCoreTests.WAVTests`. Expected: 컴파일 실패 (`WAV` 없음).

- [ ] **Step 3: 구현** — 덩어리는 홀수 길이면 1바이트 채움을 건너뛴다. EXTENSIBLE 하위 형식 GUID의 앞 2바이트(1 또는 3)로 가른다. `data` 길이가 파일 끝을 넘으면 파일 끝으로 줄이고, `blockAlign`의 배수로 내린다. RF64 · `fmt` 없음 · `data` 없음은 `unsupportedWAV`. `write`는 실패하거나 멈추면 만들던 파일을 지우고 `ZipError.cancelled`(멈춤) 또는 원래 오류를 던진다.

- [ ] **Step 4: 통과 확인** — Run: `swift test --filter AudioCoreTests`. Expected: 22 tests passed.

- [ ] **Step 5: Commit** — `git add -A Sources/AudioCore Tests/AudioCoreTests && git commit -m "소리: wav 읽기와 샘플 그대로 자르기"`

### Task 4: AudioClip (열기 · 크기 · 저장 · 이름) 과 파형

**Files:**
- Create: `Sources/AudioCore/AudioClip.swift`, `Sources/AudioCore/Waveform.swift`, `Tests/AudioCoreTests/AudioClipTests.swift`

**Interfaces:**
- Consumes: `MP3` (Task 1–2), `WAV` (Task 3), `CancelToken` · `ZipError.cancelled` (ZipCore)
- Produces:
  ```swift
  public enum AudioFormat: String, Sendable, CaseIterable, Identifiable {
      case mp3, wav
      public var id: String { rawValue }
      public var title: String   // "MP3" · "WAV"
  }
  public struct AudioClip: Sendable {
      public let url: URL
      public let format: AudioFormat      // 원본 형식
      public let duration: Double         // mp3는 프레임 표 기준, wav는 샘플 수 기준
      public let fileSize: UInt64
      public let sampleRate: Int
      public let channels: Int
      public static func open(_ url: URL) throws -> AudioClip          // 확장자로 가른다, 데이터는 .alwaysMapped
      /// 저장할 때 실제로 쓰일 구간 (mp3 → mp3는 프레임 경계, 그 밖은 1/sampleRate 경계, 0…duration 안)
      public func snapped(_ range: ClosedRange<Double>, to output: AudioFormat) -> ClosedRange<Double>
      public func outputSize(_ range: ClosedRange<Double>, as output: AudioFormat) -> UInt64  // 저장될 바이트 수 그대로
      public func isWhole(_ range: ClosedRange<Double>, as output: AudioFormat) -> Bool
      /// 새 파일을 만들고 그 주소를 돌려준다. wav 원본을 .mp3로 저장하는 일은 없다 (precondition).
      public func save(_ range: ClosedRange<Double>, as output: AudioFormat,
                       progress: @escaping @Sendable (Double) -> Void, cancel: CancelToken) throws -> URL
      /// 잘랐으면 "<이름> (자름).<확장자>", 형식만 바꿨으면 "<이름>.wav". 있으면 " 2", " 3" …
      public static func outputURL(for source: URL, cut: Bool, as output: AudioFormat) -> URL
  }
  public enum Waveform {
      /// buckets칸마다 모든 채널의 최대 절댓값 (0…1). AVAudioFile로 64k 프레임씩 읽는다.
      public static func peaks(_ url: URL, buckets: Int, cancel: CancelToken) throws -> [Float]
  }
  ```

- [ ] **Step 1: 실패하는 테스트 쓰기** — `AudioClipTests.swift` (임시 폴더에 픽스처를 써서 연다; `fd = 1152/44100.0`)

  ```swift
  func testOpenMP3AndWAV() throws {
      let mp3 = try AudioClip.open(Fixture.write(Fixture.mp3(frames: 100), "a.MP3", in: dir))
      XCTAssertEqual(mp3.format, .mp3); XCTAssertEqual(mp3.duration, 100 * fd, accuracy: 1e-9)
      XCTAssertEqual(mp3.fileSize, 41700)
      let wav = try AudioClip.open(Fixture.write(Fixture.wav(frames: 44100), "b.wav", in: dir))
      XCTAssertEqual(wav.format, .wav); XCTAssertEqual(wav.duration, 1.0, accuracy: 1e-9)
  }
  func testOpenRejects() {
      let m4a = Fixture.write(Data(count: 10), "c.m4a", in: dir)
      let broken = Fixture.write(Data(repeating: 0x41, count: 4000), "d.mp3", in: dir)
      XCTAssertThrowsError(try AudioClip.open(m4a)) { XCTAssertEqual($0 as? AudioError, .notAudio) }
      XCTAssertThrowsError(try AudioClip.open(broken)) { XCTAssertEqual($0 as? AudioError, .unreadableMP3) }
  }
  func testSnapping() throws {
      let clip = try AudioClip.open(Fixture.write(Fixture.mp3(frames: 100), "a.mp3", in: dir))
      XCTAssertEqual(clip.snapped(0.04...1.0, to: .mp3), (2 * fd)...(38 * fd))
      XCTAssertEqual(clip.snapped(0.04...1.0, to: .wav), (1764 / 44100.0)...1.0)
  }
  func testOutputSizes() throws {
      let mp3 = try AudioClip.open(Fixture.write(Fixture.mp3(frames: 100), "a.mp3", in: dir))
      let info = try MP3.parse(Data(contentsOf: mp3.url))
      XCTAssertEqual(mp3.outputSize(0.04...1.0, as: .mp3), UInt64(MP3.cutSize(info, frames: 2..<38)))
      XCTAssertEqual(mp3.outputSize(0...1.0, as: .wav), 44 + 44100 * 2 * 2)
      let wav = try AudioClip.open(Fixture.write(Fixture.wav(frames: 44100), "b.wav", in: dir))
      XCTAssertEqual(wav.outputSize(0.5...1.0, as: .wav), UInt64(44 + 22050 * 4))
  }
  func testIsWhole() throws {
      let clip = try AudioClip.open(Fixture.write(Fixture.mp3(frames: 100), "a.mp3", in: dir))
      XCTAssertTrue(clip.isWhole(0...clip.duration, as: .mp3))
      XCTAssertTrue(clip.isWhole(0.01...(clip.duration - 0.01), as: .mp3))   // 프레임 경계로 맞추면 전체
      XCTAssertFalse(clip.isWhole(0...(clip.duration - 0.1), as: .mp3))
  }
  func testOutputURLNaming() throws {
      let src = dir.appendingPathComponent("회의 녹음.mp3")
      XCTAssertEqual(AudioClip.outputURL(for: src, cut: true, as: .mp3).lastPathComponent, "회의 녹음 (자름).mp3")
      XCTAssertEqual(AudioClip.outputURL(for: src, cut: false, as: .wav).lastPathComponent, "회의 녹음.wav")
      try Data().write(to: dir.appendingPathComponent("회의 녹음 (자름).mp3"))
      XCTAssertEqual(AudioClip.outputURL(for: src, cut: true, as: .mp3).lastPathComponent, "회의 녹음 (자름) 2.mp3")
  }
  func testSaveMP3CutLeavesOriginal() throws {
      let data = Fixture.mp3(frames: 100, head: Fixture.id3v2(bodySize: 50), tail: Fixture.id3v1)
      let src = Fixture.write(data, "곡.mp3", in: dir)
      let clip = try AudioClip.open(src)
      let out = try clip.save(0.04...1.0, as: .mp3, progress: { _ in }, cancel: CancelToken())
      XCTAssertEqual(out.lastPathComponent, "곡 (자름).mp3")
      XCTAssertEqual(try Data(contentsOf: out), MP3.cut(data, try MP3.parse(data), frames: 2..<38))
      XCTAssertEqual(try Data(contentsOf: src), data)
  }
  func testSaveMP3ToWAV() throws {
      let clip = try AudioClip.open(Fixture.write(Fixture.mp3(frames: 100), "a.mp3", in: dir))
      let out = try clip.save(0...1.0, as: .wav, progress: { _ in }, cancel: CancelToken())
      let bytes = try Data(contentsOf: out)
      let info = try WAV.parse(bytes)
      XCTAssertEqual([info.channels, info.sampleRate, info.frameCount], [2, 44100, 44100])
      XCTAssertEqual(UInt64(bytes.count), clip.outputSize(0...1.0, as: .wav))
      XCTAssertTrue(bytes[info.dataRange].allSatisfy { $0 == 0 })
  }
  func testSaveWAVCut() throws {
      let data = Fixture.wav(frames: 44100)
      let clip = try AudioClip.open(Fixture.write(data, "b.wav", in: dir))
      let out = try clip.save(0.5...1.0, as: .wav, progress: { _ in }, cancel: CancelToken())
      let back = try WAV.parse(Data(contentsOf: out))
      XCTAssertEqual(back.frameCount, 22050)
      XCTAssertEqual(out.lastPathComponent, "b (자름).wav")
  }
  func testCancelledSaveLeavesNoFile() throws {
      let clip = try AudioClip.open(Fixture.write(Fixture.mp3(frames: 100), "a.mp3", in: dir))
      let token = CancelToken(); token.cancel()
      XCTAssertThrowsError(try clip.save(0...1.0, as: .wav, progress: { _ in }, cancel: token))
      XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("a (자름).wav").path))
  }
  func testPeaks() throws {
      let samples = [Int16](repeating: 0, count: 5000) + [Int16](repeating: 16384, count: 5000)
      let url = Fixture.write(Fixture.wavPCM16(sampleRate: 8000, samples: samples), "p.wav", in: dir)
      let peaks = try Waveform.peaks(url, buckets: 10, cancel: CancelToken())
      XCTAssertEqual(peaks.count, 10)
      XCTAssertEqual(peaks[0..<5].max()!, 0, accuracy: 0.001)
      XCTAssertEqual(peaks[5..<10].min()!, 0.5, accuracy: 0.01)
  }
  ```

- [ ] **Step 2: 실패 확인** — Run: `swift test --filter AudioCoreTests.AudioClipTests`. Expected: 컴파일 실패 (`AudioClip` 없음).

- [ ] **Step 3: 구현**
  - `open`: 확장자 `mp3` → `MP3.parse`, `wav`/`wave` → `WAV.parse`, 그 밖 `notAudio`. mp3는 `AVAudioFile(forReading:)`도 열어 `length`(PCM 프레임 수)를 기억한다 (mp3 → wav의 끝을 여기에 맞춘다). 열지 못하면 `unreadableMP3`.
  - 크기: mp3 → mp3 = `MP3.cutSize(info, MP3.frames(...))`. → wav = `WAV.fileSize(formatLength: format, dataLength: n * blockAlign)`, n = `min(round(end*sr), pcmLength) - round(start*sr)` (wav 원본은 `frameCount` 기준, 원본 fmt 길이와 blockAlign; mp3 원본은 16비트 PCM).
  - mp3 → wav 저장: `AVAudioFile`의 `framePosition`을 시작 샘플로 두고 64k 프레임씩 읽어 Float를 `Int16`(`max(-1, min(1, x)) * 32767` 반올림)으로 바꿔 채널을 섞어(interleave) 쓴다. 머리는 `WAV.header(format: WAV.pcm16Format(...), dataLength:)` — Core Audio의 wav 기록기를 쓰지 않는다 (FLLR 덩어리가 붙어 크기가 계산과 달라진다).
  - 이름: `outputURL`은 원본 폴더에서 `POSIX.inode`로 빈 이름을 찾는다 (`SendPrep.freePath`와 같은 " 2", " 3" 규칙; 그 함수는 private이라 같은 규칙을 이 파일에 둔다).
  - 실패 · 멈춤 시 만들던 파일을 지운다.

- [ ] **Step 4: 통과 확인** — Run: `swift test --filter AudioCoreTests`. Expected: 33 tests passed.

- [ ] **Step 5: Commit** — `git add -A Sources/AudioCore Tests/AudioCoreTests && git commit -m "소리: 열기·저장될 크기·저장·파형 (AudioClip)"`

### Task 5: AudioModel (화면 상태) · 시간 표시 · 최근 작업 종류

**Files:**
- Modify: `Package.swift` — `FinderieUI` 의존성에 `"AudioCore"`
- Create: `Sources/FinderieUI/AudioModel.swift`
- Modify: `Sources/FinderieUI/Theme.swift` (`Fmt.clipLength`, `Fmt.timestamp`)
- Modify: `Sources/FinderieUI/AppModel.swift` (`HistoryItem.Tool`에 `audio`, 모르는 값에도 견디는 읽기)
- Create: `Tests/FinderieUITests/AudioFixtures.swift`, `Tests/FinderieUITests/AudioModelTests.swift`
- Modify: `Tests/FinderieUITests/HistoryItemTests.swift`

**Interfaces:**
- Consumes: `AudioClip`, `AudioFormat`, `Waveform` (Task 4)
- Produces:
  ```swift
  @MainActor public final class AudioModel: ObservableObject {
      enum Phase { case loading, ready, saving, done(Saved), failed(String, canRetry: Bool) }
      /// 저장 결과 (Swift.Result와 헷갈리지 않게 Saved)
      struct Saved { let url: URL; let before: UInt64; let after: UInt64; let length: Double; let cut: Bool; let output: AudioFormat }
      enum Handle { case start, end }
      static let minLength = 0.5
      static let bucketCount = 1000
      let url: URL
      @Published var phase: Phase = .loading { didSet { onPhaseChange?() } }
      var onPhaseChange: (@MainActor () -> Void)?
      var onDone: (@MainActor () -> Void)?
      @Published private(set) var clip: AudioClip?
      @Published private(set) var peaks: [Float] = []
      @Published private(set) var start: Double = 0
      @Published private(set) var end: Double = 0
      @Published var output: AudioFormat = .mp3          // 열 때 원본 형식으로
      @Published var activeHandle: Handle = .end
      @Published var fraction: Double = 0
      @Published private(set) var playhead: Double?      // 재생 중일 때만
      init(url: URL)
      var isBusy: Bool          // loading · saving
      var canTrim: Bool         // clip.duration >= minLength
      var selection: ClosedRange<Double>   // clip.snapped(start...end, to: output)
      var isCut: Bool           // !clip.isWhole(start...end, as: output)
      var canSave: Bool         // phase == .ready && (isCut || output != clip.format)
      var estimatedSize: UInt64 // clip.outputSize(start...end, as: output)
      var historyItem: HistoryItem?
      func load()
      func setStart(_ t: Double); func setEnd(_ t: Double)     // 0 ≤ start ≤ end − minLength, end ≤ duration; canTrim이 false면 무시
      func nudge(by seconds: Double)                          // activeHandle을 옮긴다
      func save(); func stop()                                // stop = 저장 멈추기
      func reopen()                                           // 완료 → 같은 구간으로 .ready
      func togglePlay(); func play(from t: Double); func stopPlayback()
  }
  enum Fmt { static func clipLength(_ t: Double) -> String; static func timestamp(_ t: Double) -> String }
  // HistoryItem.Tool: case compress, extract, prep, shrink, convert, audio
  ```

- [ ] **Step 1: 실패하는 테스트 쓰기**

  `AudioFixtures.swift`: `AudioFixture.wav(seconds: Double, sampleRate: Int = 8000) -> Data` (모노 16비트, `WAV.header` + 0이 아닌 샘플), `AudioFixture.mp3(frames: Int) -> Data` (MPEG-1 128kbps 무음 프레임), `AudioFixture.write(_:_:in:) -> URL`.

  `AudioModelTests.swift` (`@MainActor`, 기다림은 `ToolHistoryTests`의 `waitUntil`과 같은 도우미):
  ```swift
  func testLoadSelectsWholeFile() async throws {
      let m = AudioModel(url: AudioFixture.write(AudioFixture.wav(seconds: 2), "a.wav", in: dir))
      m.load(); await waitUntil { if case .ready = m.phase { return true }; return false }
      XCTAssertEqual(m.start, 0); XCTAssertEqual(m.end, 2, accuracy: 1e-9)
      XCTAssertEqual(m.output, .wav); XCTAssertEqual(m.peaks.count, AudioModel.bucketCount)
      XCTAssertFalse(m.canSave)
  }
  func testMP3CanSaveAsWAVWithoutCut() async throws { /* mp3 100프레임: output == .mp3, canSave false → output = .wav → canSave true */ }
  func testHandlesClampAndKeepMinimum() async throws {
      // 2초 wav를 연 뒤
      m.setStart(1.9); XCTAssertEqual(m.start, 1.5, accuracy: 1e-9)
      m.setEnd(0.1);   XCTAssertEqual(m.end, 2.0, accuracy: 1e-9)   // start(1.5) + 0.5보다 앞으로 못 감
      m.setStart(-3);  XCTAssertEqual(m.start, 0)
      m.setEnd(0.2);   XCTAssertEqual(m.end, 0.5, accuracy: 1e-9)
      m.setEnd(99);    XCTAssertEqual(m.end, 2.0, accuracy: 1e-9)
  }
  func testNudgeMovesActiveHandle() async throws { /* activeHandle = .start, nudge(by: 0.1) → start 0.1; activeHandle = .end, nudge(by: -1) → end 1.0 */ }
  func testShortFileCannotTrim() async throws { /* 0.3초 wav: canTrim false, setEnd(0.1) 뒤에도 end == 0.3, canSave false */ }
  func testSaveRecordsHistory() async throws {
      // 2초 wav "녹음.wav", setEnd(1.0), save() → .done
      guard case .done(let r) = m.phase else { return XCTFail() }
      XCTAssertEqual(r.url.lastPathComponent, "녹음 (자름).wav")
      XCTAssertEqual(m.historyItem?.kind, .audio)
      XCTAssertEqual(m.historyItem?.detail, "소리 자르기 · 1.0초")
      XCTAssertEqual(m.historyItem?.path, r.url.path)
  }
  func testMP3HistoryDetails() async throws {
      // mp3 100프레임, output .wav, 자르지 않고 저장 → detail "소리 변환 · WAV"
      // reopen() 뒤 setEnd(1.0), 저장 → "소리 자르기 · WAV 1.0초"
  }
  func testReopenKeepsSelection() async throws { /* 저장 뒤 reopen() → .ready, start/end 그대로 */ }
  func testNotAudioFails() async throws {
      // "메모.txt" → .failed("mp3나 wav 파일을 놓아 주세요", canRetry: false)
  }
  func testClipLengthFormatting() {
      XCTAssertEqual(Fmt.clipLength(45.34), "45.3초")
      XCTAssertEqual(Fmt.clipLength(92.7), "1분 32.7초")
      XCTAssertEqual(Fmt.clipLength(119.96), "2분 0.0초")
      XCTAssertEqual(Fmt.clipLength(3725), "1시간 2분 5.0초")
      XCTAssertEqual(Fmt.timestamp(12.34), "0:12.3")
      XCTAssertEqual(Fmt.timestamp(59.96), "1:00.0")
      XCTAssertEqual(Fmt.timestamp(3723.4), "1:02:03.4")
  }
  ```

  `HistoryItemTests.swift`에 더하기:
  ```swift
  func testUnknownToolDoesNotWipeHistory() throws {
      let json = """
      [{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"a","isCompress":false,"detail":"?","path":"/tmp/a","date":0,"tool":"teleport"},
       {"id":"7F9619FF-8B86-D011-B42D-00C04FC964FF","name":"b","isCompress":false,"detail":"사진 변환","path":"/tmp/b","date":0,"tool":"convert"}]
      """.data(using: .utf8)!
      let items = try JSONDecoder().decode([HistoryItem].self, from: json)
      XCTAssertEqual(items.count, 2); XCTAssertNil(items[0].tool); XCTAssertEqual(items[1].kind, .convert)
  }
  func testAudioToolRoundTrips() throws { /* tool: .audio → 인코드 → 디코드 → kind == .audio */ }
  ```

- [ ] **Step 2: 실패 확인** — Run: `swift test --filter FinderieUITests`. Expected: 컴파일 실패 (`AudioModel` 없음).

- [ ] **Step 3: 구현**
  - `load`: 백그라운드에서 `AudioClip.open` + `Waveform.peaks(buckets: bucketCount)`. 끝나면 `start = 0`, `end = duration`, `output = clip.format`, `.ready`. 오류는 `AudioError`의 문구로 `.failed(_, canRetry: false)`.
  - `save`: `.saving` → 백그라운드에서 `clip.save` (진행률은 `fraction`). 성공 → `.done(Saved)`, `onDone?()`. `ZipError.cancelled` → `.ready`. 그 밖 → `.failed(오류 문구, canRetry: true)` ("다시 해 보기"는 `.ready`로).
  - `historyItem`: `.done`일 때만. name = 새 파일 이름. detail: 잘랐고 형식 그대로 → `"소리 자르기 · \(Fmt.clipLength(length))"`, 안 잘랐으면 → `"소리 변환 · \(output.title)"`, 잘랐고 형식이 바뀌었으면 → `"소리 자르기 · \(output.title) \(Fmt.clipLength(length))"`. `length`는 `selection`의 길이.
  - 재생: `AVAudioEngine` + `AVAudioPlayerNode.scheduleSegment`(시작 샘플 ~ `selection.upperBound`). 끝나면 `playhead = nil`. `playhead`는 30Hz로 `playerTime(forNodeTime:)`에서 계산한다. `setStart`/`setEnd`/`save`/`deinit`은 재생을 멈춘다. (재생은 단위 테스트하지 않는다 — Task 7에서 손으로 확인.)
  - `Fmt.clipLength` · `timestamp`: 먼저 0.1초 단위로 반올림한 정수(`Int((t * 10).rounded())`)에서 시 · 분 · 초를 나눈다 (그래야 "59.96"이 "60.0초"가 되지 않는다).
  - `HistoryItem`: `extension HistoryItem { init(from decoder:) }` — `tool`을 문자열로 읽어 `Tool(rawValue:)`, 모르면 nil. 인코딩과 멤버별 init은 그대로.

- [ ] **Step 4: 통과 확인** — Run: `swift test`. Expected: 모든 테스트 통과 (AudioCoreTests 33 + FinderieUITests 16 + 12).

- [ ] **Step 5: Commit** — `git add -A Package.swift Sources/FinderieUI Tests/FinderieUITests && git commit -m "소리: 화면 상태 모델, 시간 표시, 최근 작업 종류 (모르는 종류도 읽기)"`

### Task 6: AppModel에 잇기 (사이드바 · 놓기 · 고르기 · 열기)

**Files:**
- Modify: `Sources/FinderieUI/AppModel.swift` — `AppTab`(`case prep, shrink, convert, audio, zip, history`; title `"소리 자르기 · 바꾸기"`; symbol `"waveform"`; `sidebarSections`의 바꾸기 `[.convert, .audio]`), `@Published var audio: AudioModel?` (didSet: `oldValue?.stopPlayback()`, onPhaseChange 연결, `refreshBusy()`), `accept`, `chooseFiles` (문구 `"자르거나 바꿀 mp3나 wav 파일을 고르세요"`), `audioNow(_:)`, `startAudio(_:)`, `isToolBusy`, `isBusy(_:)`
- Modify: `Sources/FinderieUI/MainView.swift` — `FileDropDelegate.validateDrop`의 `case .audio: free = model.audio?.isBusy != true`
- Modify: `Sources/FinderieUI/HistoryView.swift` — `case .audio: return AppTab.audio.symbol`
- Modify: `Tests/FinderieUITests/SidebarModelTests.swift`

**Interfaces:**
- Consumes: `AudioModel` (Task 5)
- Produces: `public func audioNow(_ urls: [URL])` (Finder 메뉴가 부른다, Task 8), `func startAudio(_ urls: [URL])`

- [ ] **Step 1: 테스트 고치고 더하기** — `SidebarModelTests.swift`

  ```swift
  // testSidebarSectionsOrder: flatMap(\.tabs) == [.prep, .shrink, .convert, .audio, .zip, .history]
  // testSidebarTitles: ["Windows로 보낼 준비", "용량 줄이기", "사진 형식 바꾸기", "소리 자르기 · 바꾸기", "압축 · 풀기", "최근 작업"]
  // testIsBusyPerTab: model.audio = AudioModel(url: file) → isBusy(.audio) true (처음은 .loading)
  func testAcceptOnAudioTabOpensOneFile() {
      model.settings.tab = .audio
      model.accept([wav])
      XCTAssertNotNil(model.audio); XCTAssertNil(model.convert); XCTAssertTrue(model.jobs.isEmpty)
  }
  func testManyFilesAreRefused() {
      model.settings.tab = .audio
      model.accept([wav, wav2])
      guard case .failed(let message, let canRetry) = model.audio?.phase else { return XCTFail() }
      XCTAssertEqual(message, "소리 파일은 한 번에 하나씩 자를 수 있어요"); XCTAssertFalse(canRetry)
  }
  func testAudioNowSwitchesTab() {
      model.settings.tab = .zip
      model.audioNow([wav])
      XCTAssertEqual(model.settings.tab, .audio); XCTAssertNotNil(model.audio)
  }
  func testStartAudioIgnoredWhileBusy() {
      model.audioNow([wav]); let first = model.audio   // .loading
      model.audioNow([wav2])
      XCTAssertTrue(model.audio === first)
  }
  ```
  (`wav`, `wav2`는 setUp에서 `AudioFixture`로 만든다.)

- [ ] **Step 2: 실패 확인** — Run: `swift test --filter FinderieUITests.SidebarModelTests`. Expected: 컴파일 실패 (`.audio` 없음).

- [ ] **Step 3: 구현** — `startAudio`: `audio?.isBusy == true`면 무시. `urls.count > 1`이면 `AudioModel(url: urls[0])`를 만들고 `phase = .failed("소리 파일은 한 번에 하나씩 자를 수 있어요", canRetry: false)`(load하지 않음). 아니면 `onDone`에 `addHistory` 연결 후 `audio = model; model.load()`. `ToolDetail` 분기는 Task 7에서 화면과 함께 넣는다 (이 Task에선 `switch` 완전성 때문에 필요한 곳만 고친다).

- [ ] **Step 4: 통과 확인** — Run: `swift test`. Expected: 모든 테스트 통과.

- [ ] **Step 5: Commit** — `git add -A Sources/FinderieUI Tests/FinderieUITests && git commit -m "소리: 사이드바·놓기·파일 선택에 잇기"`

### Task 7: 화면 (파형 · 손잡이 · 듣기 · 완료) 과 화면 확인 장면

**Files:**
- Create: `Sources/FinderieUI/AudioView.swift` — `AudioScreen`, `AudioFlow`, `AudioEditor`, `WaveformView`, `AudioDoneCard`, `AudioGlyph`
- Modify: `Sources/FinderieUI/MainView.swift` — `ToolDetail`에 `else if settings.tab == .audio { AudioScreen(model: model) }`
- Modify: `Sources/FinderieUI/JobCards.swift` — `ResultChip`에 `var symbol: String? = nil` (있으면 폴더 대신 그 아이콘)
- Modify: `Sources/FinderieUI/SnapshotSupport.swift` — `openAudio(_:_:)`, `setAudioSelection(_:start:end:)`, `saveAudio(_:)`; `addHistory` 주석에 `"audio"`
- Modify: `Package.swift` — `FinderieSnap` 의존성에 `"AudioCore"`
- Modify: `Sources/FinderieSnap/main.swift` — 작업 폴더에 `회의 녹음.wav`가 없으면 만든다 (22.05kHz 모노 30초, 말소리처럼 크기가 오르내리는 440Hz 덩어리와 조용한 틈), 장면 `a1-audio-idle`, `a2-audio-editor`(구간 8초 ~ 21초), `a3-audio-done`(저장 전 `회의 녹음 (자름).wav`가 있으면 지운다), `h1-history`에 소리 기록 한 줄

화면은 설계 문서의 "화면" 절을 그대로 따른다. 정해 둔 값:
- 기다림: `ToolDropWell(targetedSymbol: "waveform", targetedTitle: "놓으면 소리를 열어요", title: "자르거나 바꿀 소리를 놓으세요") { AudioGlyph(size: 64) }`
- 여는 중: `ToolHeader(subtitle: "여는 중…")` + 작은 `ProgressView` 카드 (Convert의 scanning과 같은 모양)
- 고르기: 머리 부제 `"\(format.title) · \(Fmt.seconds(duration)) · \(Fmt.bytes(fileSize))"`. 파형 카드(높이 120): `Canvas`로 막대, 구간 밖은 `.secondary` 흐리게, 구간 안은 `Theme.accent`; 손잡이는 끌기(`DragGesture`)로 `setStart`/`setEnd`, 끄는 손잡이가 `activeHandle`; 구간 안을 누르면 `play(from:)`; 재생 중 세로선. 손잡이 아래 `Fmt.timestamp`. 카드 아래 `"\(Fmt.clipLength(len)) · \(Fmt.bytes(estimatedSize))"`. `▶ 듣기`/`■ 멈추기` 버튼(`.keyboardShortcut(.space, modifiers: [])`), mp3일 때만 `Picker("형식", selection: $audio.output)` `.segmented` (`MP3 | WAV`), 큰 `저장` 버튼(`.keyboardShortcut(.defaultAction)`, `.disabled(!canSave)`, help `"원본은 그대로 두고 옆에 새 파일로 만들어요"`). 파형 카드는 `.focusable()` + `.onKeyPress`로 ←/→ 0.1초, ⇧ 1초 (`nudge`). 손잡이는 `.accessibilityLabel("시작")`/`("끝")`, `.accessibilityValue(Fmt.timestamp(...))`, `.accessibilityAdjustableAction` 0.1초. `canTrim`이 false면 손잡이를 숨기고 `"0.5초보다 짧아서 자를 수 없어요"`를 보인다.
- 저장 중: Convert의 working 카드 모양 (`"저장하는 중… N%"`, `멈추기` → `audio.stop()`)
- 완료: 제목 `잘랐어요` / `WAV로 바꿨어요` / `잘라서 WAV로 바꿨어요`, 줄 `"\(Fmt.clipLength(length)) · \(Fmt.bytes(before)) → \(Fmt.bytes(after))"`, `ResultChip(url:, isZip: false, symbol: "waveform")`, `Finder에서 보기` · `공유…`, `다시 고르기` (`reopen()`), ✕ (`model.audio = nil`)
- 오류: `ToolFailureCard(title: "열지 못했어요" 또는 저장 실패면 "저장하지 못했어요")`, `처음으로`, canRetry면 `다시 해 보기`
- `AudioScreen`의 `.onDisappear { model.audio?.stopPlayback() }` (다른 도구로 옮기면 재생을 멈춘다)

- [ ] **Step 1: 화면 구현** — 위 값대로 `AudioView.swift`, `ToolDetail` 분기, `ResultChip.symbol`.

- [ ] **Step 2: 빌드 · 테스트** — Run: `swift build && swift test`. Expected: 빌드 성공, 모든 테스트 통과.

- [ ] **Step 3: 화면 확인 장면 넣고 그리기**
  Run: `swift build --product finderie-snap && .build/debug/finderie-snap "$SNAP/out" "$SNAP/work"` (`$SNAP`은 세션 스크래치 폴더 안의 새 폴더, `out` · `work`는 미리 만든 빈 폴더 — 소리 장면은 wav를 직접 만든다)
  Expected: `a1-audio-idle-{light,dark}.png`, `a2-audio-editor-…`, `a3-audio-done-…` 저장. 열어서 본다: 파형이 보이고 구간 밖이 흐리며, 손잡이 · 시각 · "13.0초 · 약 크기" 줄 · 형식 고르기 없음(wav) · 저장 버튼이 460 폭 안에 들어간다. 사이드바에 "소리 자르기 · 바꾸기" 줄이 '바꾸기' 아래에 있고, 가장 짧은 화면(a1, c1)에서도 사이드바 줄과 묶음 제목이 잘리지 않는다 — 잘리면 `ToolDetail`의 `minHeight`를 사이드바가 다 보이는 값으로 올린다.

- [ ] **Step 4: 실제 앱에서 손으로 확인** — Run: `swift run Finderie`. 확인할 것: 손잡이 끌기 · 서로 넘지 않음, ←/→ · ⇧, 스페이스로 듣기 · 끝 손잡이에서 멈춤, 구간 안 누르면 그 자리부터 재생, 다른 도구로 옮기면 재생 멈춤, 저장 → 완료 → 다시 고르기, 최근 작업에 한 줄.

- [ ] **Step 5: Commit** — `git add -A Package.swift Sources && git commit -m "소리: 파형·손잡이·듣기 화면과 화면 확인 장면"`

### Task 8: Finder 우클릭 메뉴 · README · 앱 빌드

**Files:**
- Modify: `Extension/FinderSync.swift` — 고른 항목이 하나이고 확장자가 `mp3`/`wav`/`wave`(소문자로 비교)일 때만 `"소리 자르기 · 바꾸기"` 항목 (사진 형식 바꾸기 아래), `send("audio")`; 맨 위 주석의 메뉴 목록에도 더한다
- Modify: `Sources/Finderie/FinderLink.swift` — `Action`에 `.audio`, 호스트 `"audio"`
- Modify: `Sources/Finderie/FinderieApp.swift` — `case .audio: model.audioNow(items)`
- Modify: `README.md` — 사진 형식 바꾸기 절 뒤에 `## 소리 자르기 · 바꾸기` 절 (mp3 · wav 하나, 파형에서 구간 고르기, mp3는 다시 인코딩 없이 프레임 단위(약 0.026초)로, mp3 → wav, 원본 옆 `(자름)` 파일, wav → mp3는 하지 않음과 그 까닭), Finder 메뉴 목록, 구조 표에 `Sources/AudioCore` 한 줄

- [ ] **Step 1: 구현** — 위 내용.

- [ ] **Step 2: 앱 빌드** — Run: `./build.sh`. Expected: `Finderie.app` 생성, 확장 포함, 오류 없음.

- [ ] **Step 3: 실제 mp3로 확인** — 사용자에게 실제 mp3(가능하면 VBR, 4~5분짜리) 하나를 받아서: Finderie.app에서 열 때 파형이 1초 안에 뜨는지, 자르고 저장한 결과를 QuickTime Player와 음악 앱에서 열어 길이가 구간과 맞는지, 처음과 끝 소리가 맞는지 본다. mp3 → wav도 한 번. (설치본 교체와 Finder 우클릭 메뉴 확인은 사용자에게 묻고 한다.)

- [ ] **Step 4: 전체 테스트** — Run: `swift test`. Expected: 모든 테스트 통과.

- [ ] **Step 5: Commit** — `git add -A Extension Sources/Finderie README.md && git commit -m "소리: Finder 우클릭 메뉴와 README"`
