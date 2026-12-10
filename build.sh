#!/bin/sh
# 더블클릭으로 켜는 build/Nodi.app 만들기: ./build.sh
set -e
cd "$(dirname "$0")"
APP=build/Nodi.app
rm -rf "$APP" build/Nodi.iconset
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -target "$(uname -m)-apple-macos13.0" app/*.swift -o "$APP/Contents/MacOS/Nodi"

swift tools/make_icon.swift Nodi_Assets/master/nodi_front.png build/Nodi.iconset
iconutil -c icns build/Nodi.iconset -o "$APP/Contents/Resources/Nodi.icns"
rm -rf build/Nodi.iconset

cp -R Nodi_Assets "$APP/Contents/Resources/"
cp hook/nodi_hook.py "$APP/Contents/Resources/"
cp -R lang/*.lproj "$APP/Contents/Resources/"
find "$APP" -name .DS_Store -delete

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleLocalizations</key><array><string>en</string><string>ko</string></array>
    <key>CFBundleIdentifier</key><string>app.nodi.Nodi</string>
    <key>CFBundleName</key><string>Nodi</string>
    <key>CFBundleExecutable</key><string>Nodi</string>
    <key>CFBundleIconFile</key><string>Nodi</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# 내 컴퓨터용 임시 서명(인증서 없음, 배포용 아님)
codesign --force --sign - "$APP"
echo "만들었습니다: $APP"
