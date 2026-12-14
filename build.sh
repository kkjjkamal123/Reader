#!/bin/sh
# ./build.sh [--test | --dmg | --install]
set -e
cd "$(dirname "$0")"
APP=dist/Reader.app/Contents
VERSION=1.1
BUILD=2
mkdir -p "$APP/MacOS" "$APP/Resources"
swiftc -O -parse-as-library -target arm64-apple-macos26.0 Reader.swift -o "$APP/MacOS/Reader"

if [ "$1" = "--test" ]; then exec "$APP/MacOS/Reader" --self-test; fi

if [ ! -f dist/AppIcon.icns ]; then
  ICON=dist/AppIcon.iconset
  mkdir -p $ICON
  "$APP/MacOS/Reader" --icon dist/icon.png
  for s in 16 32 128 256 512; do
    sips -z $s $s dist/icon.png --out $ICON/icon_${s}x${s}.png >/dev/null
    sips -z $((s*2)) $((s*2)) dist/icon.png --out $ICON/icon_${s}x${s}@2x.png >/dev/null
  done
  iconutil -c icns $ICON -o dist/AppIcon.icns
  rm -r $ICON dist/icon.png
fi
cp dist/AppIcon.icns "$APP/Resources/"

doc() { # $1 name, $2 UTI
  echo "<dict><key>CFBundleTypeName</key><string>$1</string><key>CFBundleTypeRole</key><string>Viewer</string><key>LSHandlerRank</key><string>Alternate</string><key>LSItemContentTypes</key><array><string>$2</string></array></dict>"
}
cat > "$APP/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Reader</string>
<key>CFBundleIdentifier</key><string>io.github.kkjjkamal123.Reader</string>
<key>CFBundleName</key><string>Reader</string>
<key>CFBundleDisplayName</key><string>Reader</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$BUILD</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSHumanReadableCopyright</key><string>An ENTITY product. © 2026</string>
<key>CFBundleDocumentTypes</key><array>
$(doc PDF com.adobe.pdf)
$(doc Markdown net.daringfireball.markdown)
$(doc "Plain Text" public.plain-text)
</array>
<key>UTImportedTypeDeclarations</key><array><dict>
<key>UTTypeIdentifier</key><string>net.daringfireball.markdown</string>
<key>UTTypeDescription</key><string>Markdown</string>
<key>UTTypeConformsTo</key><array><string>public.plain-text</string></array>
<key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>md</string><string>markdown</string><string>mdown</string></array></dict>
</dict></array>
</dict></plist>
PLIST
plutil -lint -s "$APP/Info.plist"
codesign -s - --force dist/Reader.app
echo "Built $(pwd)/dist/Reader.app"

if [ "$1" = "--dmg" ]; then
  STAGE=dist/dmg
  rm -rf $STAGE dist/Reader-$VERSION.dmg
  mkdir -p $STAGE
  cp -R dist/Reader.app $STAGE/
  ln -s /Applications $STAGE/Applications
  hdiutil create -quiet -volname Reader -srcfolder $STAGE -format UDZO dist/Reader-$VERSION.dmg
  rm -rf $STAGE
  echo "Made $(pwd)/dist/Reader-$VERSION.dmg"
fi

if [ "$1" = "--install" ]; then
  osascript -e 'tell application "Reader" to quit' 2>/dev/null || true
  while pgrep -x Reader >/dev/null; do sleep 0.2; done
  rm -rf /Applications/Reader.app
  ditto dist/Reader.app /Applications/Reader.app
  echo "Installed /Applications/Reader.app"
fi
