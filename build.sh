#!/bin/zsh
set -e

VERSION="1.1.0"
BUILD="2"

mkdir -p IPCountry.app/Contents/MacOS
mkdir -p IPCountry.app/Contents/Resources

if [ -f "AppIcon.icns" ]; then
    cp AppIcon.icns IPCountry.app/Contents/Resources/AppIcon.icns
fi

cat << PLIST > IPCountry.app/Contents/Info.plist
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>IPCountry</string>
    <key>CFBundleIdentifier</key>
    <string>com.local.ipcountry.v2</string>
    <key>CFBundleName</key>
    <string>IPCountry</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
</dict>
</plist>
PLIST

swiftc main.swift -o IPCountry.app/Contents/MacOS/IPCountry -O
codesign --force --deep --sign - IPCountry.app
echo "打包完成: IPCountry.app (v${VERSION})"
