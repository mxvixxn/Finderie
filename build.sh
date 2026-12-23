#!/bin/zsh
# Finderie.app 만들기: ./build.sh
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release --product Finderie

APP=Finderie.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Finderie "$APP/Contents/MacOS/Finderie"

# 7-Zip(7zz): 7z · RAR 암호 풀기와 libarchive가 못 푸는 압축. 라이선스(LGPL, unRAR 제한)를 함께 넣는다.
Vendor/7zip/fetch.sh
cp Vendor/7zip/7zz "$APP/Contents/MacOS/7zz"
cp Vendor/7zip/License.txt "$APP/Contents/Resources/7-Zip-License.txt"
codesign --force --sign - "$APP/Contents/MacOS/7zz"

# 아이콘: Icon Composer로 만든 Icon/AppIcon.icon을 컴파일한다.
# macOS 26은 Assets.car의 Liquid Glass 아이콘을, 그 이전 macOS는 AppIcon.icns를 쓴다.
# 경로는 절대 경로로 준다: 이미 떠 있는 ibtoold가 일을 맡으면 상대 경로를 그 프로세스가 켜진 폴더에서 찾아서,
# worktree에서 만들 때 다른 폴더의 Finderie.app을 덮어쓴다.
xcrun actool "$PWD/Icon/AppIcon.icon" --compile "$PWD/$APP/Contents/Resources" \
  --platform macosx --minimum-deployment-target 14.0 --app-icon AppIcon \
  --output-partial-info-plist "$(mktemp -d)/partial.plist" >/dev/null

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Finderie</string>
  <key>CFBundleDisplayName</key><string>Finderie</string>
  <key>CFBundleIdentifier</key><string>com.mxvixxn.finderie</string>
  <key>CFBundleExecutable</key><string>Finderie</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIconName</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleDevelopmentRegion</key><string>ko</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <!-- Finder 확장(FinderieExtension.appex)이 앱을 부르는 주소 -->
  <key>CFBundleURLTypes</key>
  <array>
    <dict>
      <key>CFBundleURLName</key><string>com.mxvixxn.finderie.finder-link</string>
      <key>CFBundleURLSchemes</key><array><string>finderie</string></array>
    </dict>
  </array>
  <!-- Finder 우클릭 → 빠른 동작/서비스 메뉴. NSRequiredContext가 있어야 처음부터 켜진 상태로 나온다 -->
  <key>NSServices</key>
  <array>
    <dict>
      <key>NSMenuItem</key><dict><key>default</key><string>Windows와 공유 준비</string></dict>
      <key>NSMessage</key><string>prepareFiles</string>
      <key>NSPortName</key><string>Finderie</string>
      <key>NSRequiredContext</key><dict/>
      <key>NSSendFileTypes</key><array><string>public.item</string><string>public.folder</string></array>
    </dict>
    <dict>
      <key>NSMenuItem</key><dict><key>default</key><string>Finderie로 용량 줄이기</string></dict>
      <key>NSMessage</key><string>shrinkFiles</string>
      <key>NSPortName</key><string>Finderie</string>
      <key>NSRequiredContext</key><dict/>
      <key>NSSendFileTypes</key><array><string>public.item</string><string>public.folder</string></array>
    </dict>
    <dict>
      <key>NSMenuItem</key><dict><key>default</key><string>Finderie로 압축</string></dict>
      <key>NSMessage</key><string>compressFiles</string>
      <key>NSPortName</key><string>Finderie</string>
      <key>NSRequiredContext</key><dict/>
      <key>NSSendFileTypes</key><array><string>public.item</string><string>public.folder</string></array>
    </dict>
    <dict>
      <key>NSMenuItem</key><dict><key>default</key><string>Finderie로 풀기</string></dict>
      <key>NSMessage</key><string>extractFiles</string>
      <key>NSPortName</key><string>Finderie</string>
      <key>NSRequiredContext</key><dict/>
      <key>NSSendFileTypes</key><array><string>public.zip-archive</string><string>org.7-zip.7-zip-archive</string><string>com.rarlab.rar-archive</string>
        <string>public.tar-archive</string><string>org.gnu.gnu-zip-tar-archive</string><string>org.gnu.gnu-zip-archive</string>
        <string>public.bzip2-archive</string><string>public.tar-bzip2-archive</string><string>org.tukaani.xz-archive</string>
        <string>org.tukaani.tar-xz-archive</string></array>
    </dict>
  </array>
  <!-- macOS가 RAR를 모르는 형식으로 다루는 경우가 있어서 직접 알려 준다 -->
  <key>UTImportedTypeDeclarations</key>
  <array>
    <dict>
      <key>UTTypeIdentifier</key><string>com.rarlab.rar-archive</string>
      <key>UTTypeDescription</key><string>RAR 압축 파일</string>
      <key>UTTypeConformsTo</key><array><string>public.data</string><string>public.archive</string></array>
      <key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>rar</string></array></dict>
    </dict>
  </array>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key><string>압축 파일</string>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>LSHandlerRank</key><string>Alternate</string>
      <key>LSItemContentTypes</key><array><string>public.zip-archive</string><string>org.7-zip.7-zip-archive</string><string>com.rarlab.rar-archive</string>
        <string>public.tar-archive</string><string>org.gnu.gnu-zip-tar-archive</string><string>org.gnu.gnu-zip-archive</string>
        <string>public.bzip2-archive</string><string>public.tar-bzip2-archive</string><string>org.tukaani.xz-archive</string>
        <string>org.tukaani.tar-xz-archive</string></array>
    </dict>
    <dict>
      <key>CFBundleTypeName</key><string>파일 및 폴더</string>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>LSHandlerRank</key><string>Alternate</string>
      <key>LSItemContentTypes</key><array><string>public.item</string><string>public.folder</string></array>
    </dict>
  </array>
</dict>
</plist>
PLIST

# Finder 확장: 우클릭 메뉴 맨 위의 "Windows와 공유 준비", "용량 줄이기", "압축 / 풀기"
APPEX="$APP/Contents/PlugIns/FinderieExtension.appex"
mkdir -p "$APPEX/Contents/MacOS" "$APPEX/Contents/Resources"
cp Extension/Info.plist "$APPEX/Contents/Info.plist"
# 메뉴 항목 옆에 보일 앱 아이콘 (확장은 샌드박스라 자기 번들 안에 둔다)
cp "$APP/Contents/Resources/AppIcon.icns" "$APPEX/Contents/Resources/AppIcon.icns"
xcrun swiftc -O -module-name FinderieExtension -parse-as-library -application-extension \
  -target "$(uname -m)-apple-macos14.0" -sdk "$(xcrun --show-sdk-path)" \
  Extension/FinderSync.swift -framework FinderSync -framework Cocoa \
  -Xlinker -e -Xlinker _NSExtensionMain \
  -o "$APPEX/Contents/MacOS/FinderieExtension"
codesign --force --sign - --entitlements Extension/FinderieExtension.entitlements "$APPEX"

# 앱 서명 (확장을 먼저 서명했으니 --deep은 쓰지 않는다)
codesign --force --sign - "$APP"
echo "완료: $PWD/$APP"
