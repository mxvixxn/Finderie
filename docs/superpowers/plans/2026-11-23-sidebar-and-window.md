# 사이드바 문구 통일 · 창 크기 자유롭게 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 사이드바 문구를 사용자가 정한 이름 · 순서로 바꾸고, 창을 손으로 늘리고 줄일 수 있게 하며, 넓은 창에서 내용이 끝까지 늘어나고 안내 · 결과 블록은 가운데 정렬되게 한다.

**Architecture:** 이름 · 순서는 `AppTab`(AppModel.swift) 한 곳에서 바뀌고 Finder 확장 · 서비스 · README가 따라간다. 창 크기 값과 "옛 고정 크기 기억 한 번 지우기"는 새 `WindowSizing`(FinderieUI)에 모아 테스트하고, 앱 장면은 그 값을 쓴다. 가운데 정렬 카드는 새 공용 `ResultCard`(ToolParts.swift) 하나로 묶어 완료 · 실패 · 빈 상태 카드가 함께 쓴다.

**Tech Stack:** Swift 6 toolchain, SwiftPM (tools 5.9), SwiftUI (macOS), XCTest, 화면 확인 도구 `finderie-snap`

**Spec:** `docs/superpowers/specs/2026-11-23-sidebar-and-window-design.md`

## Global Constraints

- 사용자에게 보이는 문구는 한국어. 코드 주석은 이 프로젝트에서 한국어로 써 왔으니 주변과 맞춘다.
- `AppTab` 원시값(`prep`, `shrink`, `convert`, `audio`, `zip`, `history`)은 바꾸지 않는다 (`@AppStorage("tab")`).
- 사이드바 폭 190 그대로. 도구 순서 · 아이콘 · 동작은 바꾸지 않는다.
- 창: 최소 약 650 × 420(최소 크기에서 모든 화면이 안 잘리는 값으로 확정), 처음 820 × 560, 넓히면 내용은 끝까지 늘어남(최대 폭 제한 없음), 좌우 여백 20.
- 화면마다 스크롤은 하나. 스크롤 안에 스크롤을 겹치지 않는다.
- 가운데 정렬은 완료 · 실패 · 빈 상태 블록만. `ToolHeader`, `FixCard`, `WarningCard`, `KindCard`, `JobProgressCard`, 최근 작업 줄은 지금 모양 그대로.
- 커밋 메시지는 이 저장소 관례(한국어 제목, 예: "화면: …", "docs: …") + `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

1. **최소 크기 창에서 모든 화면** — 어떤 화면도 글 · 버튼이 잘리거나 겹치지 않아야 한다. (Task 3의 `-min` 장면)
2. **짧은 창에 작업 카드가 많이 쌓인 압축 · 풀기 화면** — 아래 카드도 스크롤로 다 볼 수 있어야 하고, 위의 작은 놓는 칸은 남아 있어야 한다. (Task 3의 `5b-many-jobs-min` 장면)
3. **아주 긴 파일 이름이 든 가운데 카드** — 제목은 가운데에서 여러 줄로 감기고, 결과 파일 칩은 가운데 잘림(…)으로 카드 밖으로 안 나가야 한다. (Task 4의 `5c-long-name` 장면, 최소 · 넓은 크기)
4. **넓은 창에서 파일을 놓는 자리** — 도구 화면 어디에 놓아도(빈 아래쪽 포함) 받아야 한다. (Task 3 Step 5 실제 앱 확인)
5. **사이드바를 접은 상태** — 도구 화면이 창 폭을 다 쓰고 왼쪽에 빈 띠가 남지 않아야 한다. (Task 3 Step 5 실제 앱 확인)

---

### Task 1: 사이드바 문구와 순서

**Files:**
- Modify: `Sources/FinderieUI/AppModel.swift` (`AppTab.title`, `AppTab.sidebarSections`)
- Modify: `Extension/FinderSync.swift:27-31` (우클릭 메뉴 이름, 파일 맨 위 주석의 이름)
- Modify: `build.sh:49` (서비스 이름)
- Modify: `Sources/FinderieUI/PrepView.swift:528` (완료 문구)
- Modify: `README.md` (86행 우클릭 메뉴 설명, 41 · 72행 제목, 88행 "압축 · 풀기 화면", 116 · 117행 표)
- Test: `Tests/FinderieUITests/SidebarModelTests.swift`

**Interfaces:**
- Produces: `AppTab.title` 새 값, `AppTab.sidebarSections` 새 순서 (Task 3 스냅샷이 씀)

- [ ] **Step 1: 테스트를 새 이름 · 순서로 고친다**

```swift
func testSidebarSectionsOrder() {
    XCTAssertEqual(AppTab.sidebarSections.map(\.title), [nil, "전송", "파일 관리"])
    XCTAssertEqual(AppTab.sidebarSections.flatMap(\.tabs), [.history, .prep, .shrink, .convert, .audio, .zip])
}

func testSidebarTitles() {
    XCTAssertEqual(AppTab.allCases.map(\.title),
                   ["Windows와 공유 준비", "용량 줄이기", "사진 포맷 변경", "오디오 편집", "압축 및 풀기", "최근 작업"])
}
```

`testSavedTabRawValuesUnchanged`는 그대로 두고 `"audio"`, `"history"`도 넣어 여섯 개 다 확인한다.

- [ ] **Step 2: 실패 확인**

Run: `swift test --filter SidebarModelTests`
Expected: `testSidebarSectionsOrder`, `testSidebarTitles` FAIL

- [ ] **Step 3: `AppTab` 고치기**

`title`을 위 여섯 값으로. `sidebarSections`를 `[SidebarSection(title: nil, tabs: [.history]), SidebarSection(title: "전송", tabs: [.prep, .shrink]), SidebarSection(title: "파일 관리", tabs: [.convert, .audio, .zip])]`로. `allCases` 순서(enum 선언 순서)는 바꾸지 않는다.

- [ ] **Step 4: 통과 확인**

Run: `swift test --filter FinderieUITests`
Expected: `Executed 35 tests, with 0 failures` (전부 통과)

- [ ] **Step 5: 사이드바 밖 문구**

- `FinderSync.swift`: "Windows로 보낼 준비" → "Windows와 공유 준비", "사진 형식 바꾸기" → "사진 포맷 변경", "소리 자르기 · 바꾸기" → "오디오 편집". "용량 줄이기", "압축", "풀기"는 그대로.
- `build.sh:49`: `<string>Windows로 보낼 준비</string>` → `<string>Windows와 공유 준비</string>`. 나머지 서비스 이름은 그대로.
- `PrepView.swift:528`: "Windows로 보낼 준비가 끝났어요" → "Windows와 공유할 준비가 끝났어요".
- `README.md`: 위 이름들과 "압축 · 풀기" → "압축 및 풀기". 코드 주석 속 옛 이름은 손대지 않는다.

확인: `grep -rn "Windows로 보낼 준비\|사진 형식 바꾸기\|소리 자르기 · 바꾸기\|압축 · 풀기" Extension build.sh README.md Sources/FinderieUI/PrepView.swift` 결과에 사용자에게 보이는 문자열이 없어야 한다(주석만 남음).

- [ ] **Step 6: 빌드 · 커밋**

Run: `swift build && ./build.sh`
Expected: 둘 다 성공

```bash
git add Sources/FinderieUI/AppModel.swift Extension/FinderSync.swift build.sh Sources/FinderieUI/PrepView.swift README.md Tests/FinderieUITests/SidebarModelTests.swift
git commit -m "화면: 사이드바 문구 통일 (전송 · 파일 관리), 최근 작업을 맨 위로"
```

---

### Task 2: 창 크기 값과 옛 크기 기억 한 번 지우기

**Files:**
- Create: `Sources/FinderieUI/WindowSizing.swift`
- Modify: `Sources/Finderie/FinderieApp.swift` (장면 크기, `applicationWillFinishLaunching`)
- Test: `Tests/FinderieUITests/WindowSizingTests.swift`

**Interfaces:**
- Produces (Task 3이 씀):
  ```swift
  public enum WindowSizing {
      public static let minWidth: CGFloat      // 650
      public static let minHeight: CGFloat     // 420
      public static let defaultWidth: CGFloat  // 820
      public static let defaultHeight: CGFloat // 560
      static let frameKey: String              // "NSWindow Frame main"
      static let resetDoneKey: String          // "didForgetFixedWindowFrame"
      /// 옛 고정 크기 창 기억을 처음 한 번만 지운다. 지웠으면 true.
      @discardableResult
      public static func forgetFixedFrameOnce(_ defaults: UserDefaults) -> Bool
  }
  ```

- [ ] **Step 1: 실패하는 테스트**

`WindowSizingTests` (각 테스트는 고유 suiteName의 `UserDefaults`를 만들고 `removePersistentDomain`으로 비우고 시작):

```swift
func testForgetsSavedFrameOnFirstRun() {
    d.set("728 313 650 464 0 0 1800 1130 ", forKey: WindowSizing.frameKey)
    XCTAssertTrue(WindowSizing.forgetFixedFrameOnce(d))
    XCTAssertNil(d.string(forKey: WindowSizing.frameKey))
}

func testKeepsFrameSavedAfterFirstRun() {
    WindowSizing.forgetFixedFrameOnce(d)
    d.set("100 100 900 600 0 0 1800 1130 ", forKey: WindowSizing.frameKey) // 사용자가 새로 바꾼 크기
    XCTAssertFalse(WindowSizing.forgetFixedFrameOnce(d))
    XCTAssertEqual(d.string(forKey: WindowSizing.frameKey), "100 100 900 600 0 0 1800 1130 ")
}

func testFreshInstallMarksDone() {
    XCTAssertTrue(WindowSizing.forgetFixedFrameOnce(d))
    XCTAssertTrue(d.bool(forKey: WindowSizing.resetDoneKey))
}

func testDefaultIsBiggerThanMinimum() {
    XCTAssertGreaterThan(WindowSizing.defaultWidth, WindowSizing.minWidth)
    XCTAssertGreaterThan(WindowSizing.defaultHeight, WindowSizing.minHeight)
}
```

- [ ] **Step 2: 실패 확인**

Run: `swift test --filter WindowSizingTests`
Expected: 빌드 실패 "cannot find 'WindowSizing'"

- [ ] **Step 3: `WindowSizing` 구현**

`forgetFixedFrameOnce`: `resetDoneKey`가 true면 false 반환, 아니면 `frameKey`를 지우고 `resetDoneKey`를 true로 두고 true 반환.

- [ ] **Step 4: 통과 확인**

Run: `swift test --filter WindowSizingTests`
Expected: `Executed 4 tests, with 0 failures`

- [ ] **Step 5: 앱 장면에 잇기**

`FinderieApp.swift`:
- `applicationWillFinishLaunching` 맨 앞에서 `WindowSizing.forgetFixedFrameOnce(.standard)`. (창이 만들어지기 전이어야 한다.)
- `Window` 장면: `.windowResizability(.contentSize)` → `.windowResizability(.contentMinSize)`, `.defaultSize(width: WindowSizing.defaultWidth, height: WindowSizing.defaultHeight)` 추가.

(창 크기가 실제로 늘어나는지는 Task 3에서 `MainView`의 고정 폭을 푼 뒤 확인한다.)

- [ ] **Step 6: 커밋**

```bash
git add Sources/FinderieUI/WindowSizing.swift Tests/FinderieUITests/WindowSizingTests.swift Sources/Finderie/FinderieApp.swift
git commit -m "화면: 창 크기 값, 업데이트 뒤 옛 고정 크기 기억 한 번 지우기"
```

---

### Task 3: 늘어나는 도구 화면, 스크롤, 스냅샷 크기

**Files:**
- Modify: `Sources/FinderieUI/MainView.swift` (`MainView` 고정 폭, `ToolDetail` 프레임, 압축 · 풀기 작업 목록 스크롤, `DropWell` `.large` 높이)
- Modify: `Sources/FinderieUI/ToolParts.swift` (`ToolDropWell` 높이)
- Modify: 높이 상한이 있는 안쪽 스크롤 — `PrepView.swift:323`(400), `ShrinkView.swift:290`(300), `ConvertView.swift:244`(180), 그 밖에 찾은 곳 — 상한을 풀어 남는 창 높이를 쓰게 할지 화면마다 정한다
- Modify: `Sources/FinderieSnap/main.swift` (`render`, `snapWindow`, 새 장면)
- Modify: `Sources/FinderieUI/SnapshotSupport.swift` (작업 카드 여러 개 만드는 도우미가 필요하면)

**Interfaces:**
- Consumes: `WindowSizing.minWidth/minHeight/defaultWidth/defaultHeight` (Task 2), `AppTab` (Task 1)
- Produces: `render(_ name: String, size: CGSize? = nil, _ makeView:)` — `size`가 있으면 그 크기로 그린다. `snapWindow(_ model: AppModel) -> some View` — 폭 · 높이를 바깥에서 받는다(안에 숫자 폭 없음). Task 4가 씀.

- [ ] **Step 1: 창과 도구 화면의 고정 폭 풀기**

- `MainView`: `.frame(width: Self.sidebarWidth + ToolDetail.width)` → `.frame(minWidth: WindowSizing.minWidth, minHeight: WindowSizing.minHeight)`. 주석의 "650 고정" 설명도 새 동작으로.
- `ToolDetail`: `.frame(width: Self.width)` + `.frame(minHeight: 360, alignment: .top)` → `.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)`. 놓기가 빈 아래쪽에서도 되도록 `.contentShape(Rectangle())`를 `onDrop` 앞에 둔다. `ToolDetail.width`는 쓰는 곳이 없어지면 지운다.

- [ ] **Step 2: 압축 · 풀기 화면 스크롤, 놓는 칸 채우기**

- `ToolDetail`의 작업 카드 분기(`ActiveSection`/`FinishedSection`)는 카드들만 `ScrollView` 하나에 넣는다. `.compact`/`.medium` 놓는 칸은 스크롤 밖(위 또는 아래, 지금 위치 그대로)에 둔다. 미리보기 · 압축 옵션 분기의 `JobSections`도 같은 방식.
- `DropWell` `.large`와 `ToolDropWell`: `.frame(height: 232)` → `.frame(minHeight: 232, maxHeight: .infinity)`. `.medium`/`.compact`는 64 그대로. 화면들의 바깥 `VStack`이 남는 높이를 넘겨주는지 스냅샷으로 확인하고, 안 넘겨주면 그 화면의 처음 상태 분기만 손본다.
- 안쪽 스크롤 높이 상한은 화면마다: 창 높이를 쓰도록 풀되, 한 화면에 스크롤이 둘이 되지 않게 한다.

- [ ] **Step 3: 스냅샷 도구가 크기를 받게**

- `render`: `width:` 대신 `size: CGSize?`. 있으면 `fittingSize` 대신 그 크기, 루트 뷰도 `.frame(width:height:)`로 그 크기에 맞춘다.
- `snapWindow`: 도구 화면 쪽 `.frame(width: 460)`을 지우고 `.frame(maxWidth: .infinity, maxHeight: .infinity)`.
- 크기 셋: `min = (WindowSizing.minWidth, WindowSizing.minHeight)`, `standard = (defaultWidth, defaultHeight)`, `wide = (1200, 700)`.
- 모든 창 장면은 `standard`로 그린다(파일 이름 그대로). 아래 장면은 `-min`, `-wide`를 붙여 더 그린다: `p3-prep-report`, `s2-shrink-report`, `c2-convert-report`, `a2-audio-editor`, `h1-history`, `1-idle`, `5-done`, `6-error`, `l2-wrong-password`.
- 새 장면 `5b-many-jobs-min`: 압축 · 풀기 화면에 끝난 카드 6개(완료 4 · 실패 2)를 쌓고 `min` 크기로.
- `7-settings`는 지금처럼 크기 없이.

- [ ] **Step 4: 빌드 · 테스트 · 장면 확인**

Run: `swift build && swift test && .build/debug/finderie-snap <스크래치>/snap <작업 폴더>`
Expected:
- 테스트 전부 통과.
- `-min` 장면 모두: 잘림 · 겹침 없음. 잘리면 `WindowSizing.minWidth/minHeight`를 키우고(테스트 `testDefaultIsBiggerThanMinimum`은 계속 통과해야 함) 다시 찍는다.
- `5b-many-jobs-min`: 카드 목록만 스크롤 영역, 위 놓는 칸이 보임.
- `1-idle`, `p1-prep-idle`(standard): 놓는 칸이 남는 높이를 채움.
- `-wide`: 놓는 칸 · 카드 · 파형 · 목록 줄이 좌우 여백 20만 남기고 끝까지 늘어남.
- 사이드바는 최근 작업 / 전송(2) / 파일 관리(3) 순서.

- [ ] **Step 5: 실제 앱 확인**

먼저 옛 기억이 있는 상태를 흉내: `defaults write com.mxvixxn.finderie "NSWindow Frame main" "728 313 650 464 0 0 1800 1130 "` 후 `defaults delete com.mxvixxn.finderie didForgetFixedWindowFrame`(없으면 무시). 그다음 `swift run Finderie`.

Expected:
- 처음 열 때 약 820 × 560 (`defaults read com.mxvixxn.finderie "NSWindow Frame main"`의 셋째 · 넷째 값이 820 · 560 근처).
- 창 가장자리를 끌어 늘리고 줄일 수 있고, 최소 크기 밑으로는 안 줄어듦.
- 껐다 켜면 바꾼 크기 그대로.
- 사이드바를 접으면 도구 화면이 창 폭을 다 씀 (Review Focus 5).
- 넓힌 창의 빈 아래쪽에 파일을 놓아도 받음 (Review Focus 4).

820 × 560으로 안 열리면(macOS 창 상태 복원이 따로 크기를 되살리는 경우) `Window`의 id를 바꾸는 쪽으로 고친다 — id `"main"`을 쓰는 곳은 `FinderieApp.swift:11` 하나뿐이고, 이때 `WindowSizing.frameKey`도 새 id에 맞춘다.

- [ ] **Step 6: 커밋**

```bash
git add Sources/FinderieUI Sources/FinderieSnap
git commit -m "화면: 창을 늘리고 줄일 수 있게, 넓으면 내용이 끝까지, 화면마다 스크롤 하나"
```

---

### Task 4: 가운데 정렬 결과 카드

**Files:**
- Modify: `Sources/FinderieUI/ToolParts.swift` (새 `ResultCard`, `ToolFailureCard`가 그것을 씀)
- Modify: `Sources/FinderieUI/JobCards.swift` (`DoneCard`, `ErrorCard`, `ResultChip` 폭)
- Modify: `Sources/FinderieUI/PrepView.swift` (`PrepDoneCard`, "고칠 게 없어요" 빈 상태 ~375행)
- Modify: `Sources/FinderieUI/ShrinkView.swift` (`ShrinkDoneCard`, "줄일 파일이 없어요" 빈 상태 ~243행)
- Modify: `Sources/FinderieUI/ConvertView.swift` (`ConvertDoneCard`)
- Modify: `Sources/FinderieUI/AudioView.swift` (`AudioDoneCard`)
- Modify: `Sources/FinderieSnap/main.swift` (새 장면)

**Interfaces:**
- Consumes: `render(_:size:_:)`, `snapWindow` (Task 3)
- Produces:
  ```swift
  /// 완료 · 실패 · 빈 상태 블록: 아이콘 위, 제목 · 설명 가운데, 닫기는 오른쪽 위 구석
  struct ResultCard<Content: View>: View {
      init(symbol: String, tint: Color, title: String,
           close: (label: String, action: () -> Void)? = nil,
           @ViewBuilder content: () -> Content)
  }
  ```
  `content`에는 설명 줄 · 결과 칩 · 버튼 줄이 들어간다. `ResultCard`가 `content`를 가운데 정렬 `VStack`에 놓고 `multilineTextAlignment(.center)`를 건다.

- [ ] **Step 1: `ResultCard` 만들기**

모양 (설계 5절 그림대로):
- 맨 위 줄 오른쪽 구석에 `close`가 있으면 `IconButton(systemName: "xmark", label:, filled: true)`, `overlay(alignment: .topTrailing)`로 두어 가운데 정렬을 밀지 않게.
- 아이콘(`.title2`, `tint`) → 제목(`.headline`) → `content`, 모두 가운데, 간격 지금 카드들과 비슷하게(아이콘~제목 6, 제목~내용 3, 내용 블록 사이 14).
- 패딩 16, `.card()`, 폭 `maxWidth: .infinity`.

- [ ] **Step 2: 카드들을 `ResultCard`로 옮기기**

각 카드의 제목 · 설명 문구 · 동작은 그대로, 모양만 옮긴다.
- 버튼: `Label(...).frame(maxWidth: .infinity)`의 `maxWidth`를 지워 글자 크기 버튼으로, 버튼 줄 `HStack`은 가운데.
- `ResultChip`: 카드 폭을 꽉 채우지 않고 내용 폭만큼, 가운데에. 이름이 카드보다 길면 카드 폭에서 멈추고 가운데 잘림(…). 끌기 그대로.
- `ErrorCard`: 경로 줄 · 암호 입력 칸 · "이렇게 해 보세요" 상자는 상자째 가운데에 두되 안의 글은 왼쪽 정렬(`multilineTextAlignment(.leading)`을 다시 건다). 버튼 줄은 가운데.
- `ToolFailureCard`: `ResultCard(symbol: "exclamationmark.triangle.fill", tint: Theme.warning, …)` 로.
- 빈 상태 "고칠 게 없어요", "줄일 파일이 없어요": 닫기 없는 `ResultCard`. "아직 기록이 없어요"는 이미 가운데라 그대로.

- [ ] **Step 3: 긴 이름 장면 추가**

`5c-long-name`: 결과 파일 이름이 80자쯤인 압축 완료 카드. `min`과 `wide` 둘 다 그린다 (Review Focus 3).

- [ ] **Step 4: 빌드 · 테스트 · 장면 확인**

Run: `swift build && swift test && .build/debug/finderie-snap <스크래치>/snap <작업 폴더>`
Expected:
- 테스트 전부 통과.
- `5-done`, `p4-prep-done`, `s3-shrink-done`, `c3-convert-done`, `a3-audio-done`, `6-error`, `l2-wrong-password`(standard · min · wide): 아이콘 · 제목 · 설명 · 칩 · 버튼이 가운데, 닫기는 오른쪽 위, 버튼은 글자 크기.
- `6-error`: "이렇게 해 보세요" 상자 안 글은 왼쪽 정렬.
- `5c-long-name-min`/`-wide`: 제목은 가운데에서 여러 줄, 칩은 가운데 잘림, 카드 밖으로 안 나감.
- 목록 줄(`p3-prep-report`, `s2-shrink-report`, `4-working`, `h1-history`)은 Task 3 결과와 모양이 같음 (가운데로 안 바뀜).
- 라이트 · 다크 둘 다.

- [ ] **Step 5: 커밋**

```bash
git add Sources/FinderieUI Sources/FinderieSnap
git commit -m "화면: 완료 · 실패 · 빈 상태 카드를 가운데 정렬로 (공용 ResultCard)"
```

---

### Task 5: 설치본 바꾸고 사용자 확인

- [ ] **Step 1: 빌드**

Run: `./build.sh`
Expected: `Finderie.app` 생성

- [ ] **Step 2: 설치본 교체 — 사용자에게 먼저 묻는다**

설치본 `/Applications/Finderie.app`을 바꾸는 건 사용자 확인 뒤에. 바꾸기 전 지금 설치본(db46f9a)을 스크래치에 백업. 켜져 있으면 끄고 바꾼다(같은 번들 id라 나란히 못 띄움).

- [ ] **Step 3: 사용자와 확인할 것 목록을 넘긴다**

처음 열 때 820 × 560 · 늘리고 줄이기 · 껐다 켜서 크기 기억 · 사이드바 접기 · Finder 우클릭 메뉴 새 이름 · 빠른 동작 메뉴 이름(macOS가 옛 이름을 잠시 기억할 수 있음).
