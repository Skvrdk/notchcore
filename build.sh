#!/bin/sh
# Builds Notchcore.app next to this script. Needs only the Xcode Command Line Tools.
set -e
cd "$(dirname "$0")"
VERSION=1.0 # raise it for each release; installer.sh reads it from the app
APP=Notchcore.app/Contents
rm -rf Notchcore.app
mkdir -p "$APP/MacOS" "$APP/Frameworks" "$APP/Resources"
cp AppIcon.icns "$APP/Resources/" # drawn by icon.swift
python3 strings.py # every text has its translation
cp -R Resources/*.lproj "$APP/Resources/"
# /usr/bin/perl runs as arm64e on Apple silicon and x86_64 on Intel.
clang -fobjc-arc -dynamiclib -arch arm64e -arch x86_64 -mmacosx-version-min=15.0 -framework Foundation \
  nowplaying.m -o "$APP/Frameworks/nowplaying.dylib"
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macosx15.0" Sources/*.swift -o "$APP/MacOS/Notchcore"
cat > "$APP/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>Notchcore</string>
  <key>CFBundleIdentifier</key><string>local.notchcore</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleName</key><string>Notchcore</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSUIElement</key><true/>
  <key>NSAudioCaptureUsageDescription</key><string>Notchcore measures how loud the music is, so that the picture moves with it. The sound is never saved.</string>
  <key>NSCalendarsFullAccessUsageDescription</key><string>Notchcore shows your next events in the notch.</string>
</dict></plist>
P
# Keep the certificate and the identifier as they are: macOS ties the settings and the permissions to them.
# Accessibility access is tied to the signature: a fixed certificate keeps it across builds, ad-hoc ("-") loses it.
ID="Notchcore Local Signing"
security find-identity -p codesigning | grep -q "$ID" || ID=-
codesign --force -s "$ID" "$APP/Frameworks/nowplaying.dylib"
codesign --force -s "$ID" Notchcore.app
"$APP/MacOS/Notchcore" --self-test
