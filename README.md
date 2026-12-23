# Finderie

Mac에서 파일을 다루는 도구 모음: Windows와 공유 준비, 용량 줄이기, 사진 포맷 변경, 오디오 편집, 압축 및 풀기.
처음에는 Windows로 보낼 파일을 고치는 도구로 시작했다.

## Windows와 공유 준비 (압축 없이)

파일이나 폴더를 놓으면 먼저 검사해서 보고서를 보여 주고, 고칠 항목을 켜고 끈 뒤 고친다.

- **이름**: 자모가 풀린 한글(NFD → NFC), Windows에서 못 쓰는 글자(`\ / : * ? " < > |`), 예약된 이름(CON, AUX, COM1…),
  끝의 점·공백, 고친 뒤 겹치는 이름(대소문자 무시)
- **Mac 숨김 파일**: `.DS_Store`, `._파일`, `__MACOSX`
- **CSV**: BOM 없는 UTF-8이고 한글이 있으면 BOM을 붙여 Excel에서 깨지지 않게 (CP949 CSV는 그대로)
- **HEIC 사진 → JPG** (사진 정보 유지)
- **개인정보 지우기**: 사진의 위치(GPS)·카메라 정보(제조사·모델·일련번호), 영상의 촬영 위치, PDF 작성자,
  Office 문서의 작성자·마지막 수정자·회사. 사진과 영상은 다시 압축하지 않고 정보만 빼서 화질이 그대로고,
  촬영 날짜와 방향은 남긴다 (`Sources/ZipCore/Privacy.swift`)
- **경고만**: Pages·Numbers·Keynote 문서, 인터넷 바로가기, 앱·설치 파일, 가상본·링크, 260자 넘는 경로

보고서의 **Windows에서 어떻게 보일지 보기**는 받는 사람의 탐색기 모양(이름 · 유형 · 크기)으로 고친 뒤의 폴더를 보여 준다.
**고치지 않으면**으로 바꾸면 그대로 보냈을 때 낱자로 흩어지는 한글 이름, 그대로 보이는 Mac 숨김 파일, 쓸 수 없는 이름을 표시한다
(`Sources/ZipCore/WindowsView.swift`).

저장 방식은 매번 고른다. **복사본 만들기**는 원본 옆 `Windows와 공유할 파일` 폴더에, **원본 고치기**는 확인 후 이름을
직접 바꾸고 지우는 파일은 휴지통으로 옮긴다. 끝나고 ZIP으로 묶을 수도 있다.

macOS의 Foundation 파일 API는 새 이름을 자모로 풀어(NFD) 저장하므로, 이름을 만들고 바꾸는 일은 POSIX 함수로 한다
(`Sources/ZipCore/SendPrep.swift`).

## 용량 줄이기

메일·메신저 첨부 한도에 맞게 파일을 줄인다. 단계(조금 / 적당히 / 많이)를 고르면 결과 크기를 미리 예상해 보여 준다.

| 종류 | 하는 일 |
|---|---|
| 사진 (JPG·HEIC·PNG·TIFF·BMP·WebP·AVIF) | 긴 변 3840 / 2560 / 1600px, 화질 낮추기. TIFF·BMP는 JPG로. 사진 정보 유지 (WebP는 libwebp로 저장해 사진 정보 없음) |
| 영상 (MOV·MP4·M4V) | 최대 1080p / 720p / 540p MP4로 다시 인코딩 (AVAssetReader/Writer). H.264가 기본이고 **HEVC**를 고르면 약 40% 더 작다. 방향은 바로 세우고 HDR은 SDR로 |
| 화면 녹화 (이름이 '화면 기록', 'Screen Recording' 등) | 글씨가 뭉개지지 않게 해상도는 3840 / 2560 / 1920까지 두고 **30fps**로 낮춘다 |
| PDF | 안의 이미지 해상도·화질 낮추기 (미리보기의 '파일 크기 줄이기'와 같은 Quartz 필터) |
| 무손실 오디오 (WAV·AIFF·CAF·FLAC·ALAC) | AAC 256 / 192 / 128kbps M4A로. 48kHz 넘는 고해상도는 48kHz로, 곡 정보·표지는 그대로. 이미 AAC인 m4a는 그대로 |

5% 넘게 작아지지 않는 파일은 그대로 둔다. **복사본 만들기**는 `용량 줄인 파일` 폴더에, **원본 바꾸기**는 원래 파일을
휴지통으로 옮긴다 (`Sources/ShrinkCore`).

## 사진 포맷 변경

사진을 JPG · PNG · HEIC · WebP · AVIF · TIFF 중 하나로 바꾼다. JPG · PNG · HEIC · WebP · AVIF · TIFF · GIF · BMP · SVG를 읽는다.
새 파일은 `포맷 바꾼 사진` 폴더에 폴더 구조 그대로 만들고 원본은 건드리지 않는다 (`Sources/ConvertCore`).

- 방향은 실제 픽셀에 적용하고, 사진 정보(EXIF·GPS)는 담을 수 있는 형식이면 그대로 둔다
- JPG로 바꿀 때 투명한 부분은 흰 바탕이 된다. 움직이는 GIF·WebP는 첫 장면만 쓴다
- SVG는 긴 변이 1024px 이상이 되게 그림으로 그린다
- macOS는 WebP를 읽기만 하므로 WebP 저장에는 함께 넣은 libwebp를 쓴다. PNG·GIF·SVG·BMP는 무손실, 나머지는 화질 90

## 압축 및 풀기

- **압축 전 옵션 확인**: 파일을 놓으면 한글 이름 방식 · 속도 · Mac 숨김 파일 빼기 · 저장 위치를 확인하고 압축한다 (설정에서 끌 수 있다)

- **한글 이름 호환**: 압축할 때 이름 인코딩을 고를 수 있다.
  - Windows 호환 · UTF-8 (권장): 완성형(NFC) + UTF-8 표시
  - 구형 Windows 호환 · CP949: CP949 이름 + 원래 이름(Info-ZIP 유니코드 경로 필드)
  - Mac 기본 방식: Mac의 '압축하기'와 같음 (Windows에서 깨짐)
- **Windows에서 못 쓰는 이름 고치기**: Windows 호환 방식 두 가지는 금지 글자, 끝의 점·공백, 예약된 이름(CON 등)을
  'Windows와 공유 준비'와 같은 규칙으로 고쳐 담는다. 한 폴더 안에서 겹치는 이름(대소문자 무시)에는 ` (2)`를 붙인다.
  원본 파일 이름은 그대로 둔다
- **압축 풀기 인코딩 자동 감지**: UTF-8 / CP949(Windows) / 표시 없는 UTF-8(Mac)
- **암호 ZIP 풀기**: ZipCrypto(Windows 탐색기·알집·`zip -e`)와 WinZip AES 128/192/256(7-Zip·반디집)를 푼다.
  한글 암호는 UTF-8과 CP949 둘 다 맞춰 본다. 미리보기에서, 또는 실패 카드의 암호 칸에서 입력한다 (`Sources/ZipCore/ZipEncryption.swift`).
  PKWARE 강력 암호화는 지원하지 않는다
- **ZIP 말고도 풀기**: 7z, RAR(4 · 5), tar, tar.gz(tgz), tar.bz2, tar.xz, tar.zst, 그리고 파일 하나만 압축한 gz · bz2 · xz · zst.
  macOS에 들어 있는 libarchive를 쓴다(`Sources/ZipCore/ArchiveReader.swift`, 헤더는 `Sources/CLibarchive`).
  숨긴 임시 폴더에 풀었다가 ZIP과 같은 규칙(맨 위 항목이 하나면 그대로, 여럿이면 폴더)으로 옮긴다. 미리보기는 ZIP만 있다.
- **7z · RAR 암호와 그 밖의 경우는 7-Zip으로**: 앱 안에 7-Zip 공식 Mac용 명령줄 판(`7zz`, 26.06)을 넣었다.
  암호 걸린 7z(이름까지 숨긴 것 포함) · RAR은 ZIP처럼 실패 카드의 암호 칸에서 암호를 받아 7-Zip으로 푼다.
  libarchive가 모르는 압축 방식이나 나눠진 압축도 7-Zip으로 한 번 더 시도한다(`Sources/ZipCore/SevenZip.swift`).
  암호는 명령줄이 아니라 표준 입력으로 넘기고, 한글 암호가 맞도록 UTF-8 로케일로 실행한다.
  `build.sh`가 `Vendor/7zip/fetch.sh`로 받아(SHA-256 확인) `Contents/MacOS/7zz`에 넣는다. 받은 파일은 git에 넣지 않는다.
  ALZ · EGG는 아직 풀지 못한다
- **실패 이유 안내**: 암호, 손상(CRC), 공간 부족(풀기 전에 미리 확인), 권한, 파일 사라짐, FAT32 4GB 한도, 읽기 전용 디스크,
  긴 경로, 외장·네트워크 드라이브 오류를 나눠서 막힌 파일 경로와 해결 방법을 보여 준다.
  다른 도구의 실패 카드도 같은 설명을 쓴다 (`Sources/FinderieUI/FileProblem.swift`, `ToolFailure.swift`)
- **끝나면 알림**: 창을 보고 있지 않을 때 압축·풀기가 끝나거나 실패하면 macOS 알림으로 알린다. 누르면 창이 앞으로 나온다
- **빠른 압축**: libdeflate 엔진, 멀티코어 병렬 압축, 압축과 디스크 쓰기 동시 진행
- **큰 파일 병렬 풀기**: 큰 파일은 서로 독립된 조각으로 압축하고 조각 색인(보조 필드 0x5A50)을 남긴다. 다른 프로그램에서는 평범한 ZIP으로 열린다.
- **이미 압축된 파일은 그대로 담기**: 사진·영상·zip 등
- **Zip64**: 4GB 넘는 파일·압축 파일, 65,535개 넘는 파일
- **백그라운드 모드**, **외장 드라이브 자동 감지(순차 읽기)**

## 오디오 편집

길이나 용량 제한에 맞춰 오디오 파일을 급하게 줄일 때 쓴다. mp3나 wav 파일 **하나**를 열어 파형 위 손잡이 두 개로
남길 구간을 고르고, 원본 옆에 `<이름> (자름).mp3` 같은 새 파일로 저장한다. 원본은 건드리지 않는다 (`Sources/AudioCore`).

- **mp3는 다시 인코딩하지 않고 자른다.** mp3는 약 0.026초짜리 프레임이 이어진 구조라 프레임 사이를 끊어 붙인다.
  음질이 그대로이고 저장이 바로 끝난다. 곡 정보·표지(ID3)는 그대로 옮기고, VBR 길이 정보(Xing)는 새로 쓴다
- wav는 샘플을 비트 그대로 옮긴다. mp3는 16비트 wav로 바꿔 저장할 수도 있다 (자르지 않고 바꾸기만 해도 된다)
- 구간을 고르는 동안 길이와 **저장될 크기**를 그대로 보여 준다. 듣기는 스페이스, 손잡이는 ←/→(0.1초)·⇧(1초)
- wav → mp3는 하지 않는다. macOS는 mp3를 만들지 못해서 인코더(LAME)를 넣어야 하기 때문이다.
  wav 용량을 줄이려면 '용량 줄이기'(AAC m4a)를 쓴다

## Finder에서 바로 쓰기

파일이나 폴더를 우클릭 → **Finderie ▸** → **Windows와 공유 준비** / **용량 줄이기** / **사진 포맷 변경** / **오디오 편집**(mp3·wav 하나를 골랐을 때) / **압축** / **풀기**(ZIP · 7z · RAR · tar.gz 같은 압축 파일을 골랐을 때).
압축은 지금 설정(한글 이름 방식, 속도)대로 바로 하고, 풀기는 미리보기 없이 기본 풀 위치에 푼다.
창은 사이드바의 압축 및 풀기 화면으로 바뀌어 진행 카드와 완료·실패 카드를 보여 준다. 고른 파일이 사라졌거나 확장 요청을 확인할 수 없으면 경고를 띄운다.

- 메뉴 맨 위에 나오는 항목은 Finder 확장(`Extension/`, 앱 안의 `FinderieExtension.appex`)이 넣는다.
  처음 한 번 시스템 설정 → 일반 → 로그인 항목 및 확장 프로그램 → Finderie(파일 제공자)에서 켠다.
- 확장은 샌드박스 안에서 돌기 때문에 고른 경로를 `finderie://` 주소로 앱에 넘긴다. 확장만 아는 비밀 값을
  함께 보내고 앱이 확인하므로, 웹사이트 같은 다른 곳에서 이 주소를 열어도 아무 일도 일어나지 않는다.
- 같은 기능이 **빠른 동작 / 서비스** 메뉴에도 있다(시스템 설정 → 키보드 → 키보드 단축키 → 서비스).

## 빌드

```bash
./build.sh            # Finderie.app 생성
swift build -c release --product finderie-cli   # 시험용 명령줄 도구
.build/release/finderie-cli scan <파일...>        # 공유 준비 검사만
python3 windows-test/make_prep_fixture.py <폴더>  # 문제가 고루 섞인 시험 폴더 만들기
.build/release/finderie-cli shrink --dry <파일...>   # 용량 줄이기 예상만
zsh windows-test/make_shrink_fixture.sh <폴더>     # 사진·영상·PDF·문서·소리 시험 폴더 만들기
```

## 구조

| 경로 | 내용 |
|---|---|
| `Sources/ZipCore` | ZIP 읽기/쓰기, 병렬 압축, 인코딩 처리 |
| `Sources/Finderie` | 앱 진입점 (창, 설정 창, Dock으로 연 파일) |
| `Sources/FinderieUI` | 화면과 상태 모델: 사이드바, 놓는 칸, ZIP 미리보기, 작업 대기열·카드, 최근 작업 화면, 설정 |
| `Sources/FinderieSnap` | 화면 확인 도구: 실제 작업을 돌려 각 상태를 PNG로 그린다 (`finderie-snap <출력> <작업 폴더>`) |
| `Sources/FinderieCLI` | 시험용 명령줄 도구 (`finderie-cli zip/unzip/list`) |
| `Sources/ConvertCore` | 사진 포맷 변경 (ImageIO, SVG는 AppKit, WebP 저장은 libwebp) |
| `Sources/AudioCore` | 오디오 편집 (mp3 프레임 자르기, wav 자르기, mp3 → wav, 파형) |
| `Sources/CWebP` | libwebp v1.5.0 인코더 (BSD). 어떤 파일을 넣었는지는 `VERSION.txt` 참고 |
| `Sources/CLibdeflate` | libdeflate v1.24 (MIT). Finderie용 수정 사항은 `VERSION.txt` 참고 |
| `windows-test` | Windows 호환성 시험 묶음 (`make_pack.sh` → `serve.py` → VM에서 `run.ps1`) |

## 라이선스 표기

libdeflate — Copyright 2016 Eric Biggers, Copyright 2024 Google LLC — MIT License (`Sources/CLibdeflate/LICENSE`)
libwebp — Copyright 2010 Google Inc. — BSD 3-Clause License (`Sources/CWebP/LICENSE`, 특허 허여 `Sources/CWebP/PATENTS`)

## 함께 쓰는 오픈 소스

- **7-Zip** (`7zz`, Igor Pavlov): GNU LGPL 2.1+, 일부 BSD 2/3-clause, RAR 해제 코드는 unRAR 라이선스 제한(RAR 압축기를 만드는 데 쓸 수 없음).
  앱의 `Contents/Resources/7-Zip-License.txt`와 `Vendor/7zip/License.txt`에 원문이 있다. 소스: https://www.7-zip.org
- **libdeflate** (MIT), **libwebp** (BSD): `Sources/CLibdeflate`, `Sources/CWebP`
- **libarchive** (BSD): macOS에 들어 있는 것을 쓴다
