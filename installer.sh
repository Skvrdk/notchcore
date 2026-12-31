#!/bin/sh
# Builds the app and packs it into Notchcore-<version>.pkg next to this script. The installer puts it into /Applications.
set -e
cd "$(dirname "$0")"
./build.sh
VERSION=$(plutil -extract CFBundleShortVersionString raw Notchcore.app/Contents/Info.plist)
WORK=$(mktemp -d)
trap 'rm -r "$WORK"' EXIT
mkdir "$WORK/root" "$WORK/pages"
mv Notchcore.app "$WORK/root/"
# Without this the installer would update any other copy of the app it finds, for example one just built by build.sh.
pkgbuild --analyze --root "$WORK/root" "$WORK/parts.plist" > /dev/null
plutil -replace 0.BundleIsRelocatable -bool NO "$WORK/parts.plist"
pkgbuild --root "$WORK/root" --component-plist "$WORK/parts.plist" --install-location /Applications \
  --identifier local.notchcore.pkg --version "$VERSION" "$WORK/app.pkg" > /dev/null
page() { mkdir -p "$WORK/pages/$1.lproj"; printf '<!DOCTYPE html><html><head><meta charset="utf-8"><meta name="color-scheme" content="light dark"></head><body style="font: 13px -apple-system">%s</body></html>' "$3" > "$WORK/pages/$1.lproj/$2.html"; }
page en welcome '<p><b>Notchcore</b> turns the notch of a MacBook into a player, indicators and a music visualizer.</p><p>The app goes to Applications. At the first launch it offers a few first settings: until then nothing is switched on or sent to the network.</p><p>Careful: some effects flicker. You can turn them off in those first settings.</p>'
page en conclusion '<p>Open <b>Notchcore</b> from Applications.</p><p>If this is an update and Notchcore is open, quit it in its settings and open it again.</p>'
page ru welcome '<p><b>Notchcore</b> превращает чёлку MacBook в плеер, индикаторы и музыкальный визуализатор.</p><p>Программа установится в «Программы». При первом запуске она предложит вводные настройки: до них ничего не включается и не уходит в сеть.</p><p>Осторожно: некоторые эффекты мерцают. Их можно выключить в тех же вводных настройках.</p>'
page ru conclusion '<p>Открой <b>Notchcore</b> из «Программ».</p><p>Если это обновление и Notchcore сейчас открыт, выйди из него в настройках и открой снова.</p>'
cp LICENSE "$WORK/pages/LICENSE.txt"
cat > "$WORK/distribution.xml" <<X
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
  <title>Notchcore $VERSION</title>
  <options customize="never" require-scripts="false" hostArchitectures="$(uname -m)"/>
  <domains enable_anywhere="false" enable_currentUserHome="false" enable_localSystem="true"/>
  <volume-check><allowed-os-versions><os-version min="15.0"/></allowed-os-versions></volume-check>
  <welcome file="welcome.html"/>
  <license file="LICENSE.txt"/>
  <conclusion file="conclusion.html"/>
  <choices-outline><line choice="app"/></choices-outline>
  <choice id="app" title="Notchcore"><pkg-ref id="local.notchcore.pkg"/></choice>
  <pkg-ref id="local.notchcore.pkg" version="$VERSION">app.pkg</pkg-ref>
</installer-gui-script>
X
productbuild --distribution "$WORK/distribution.xml" --package-path "$WORK" --resources "$WORK/pages" "Notchcore-$VERSION.pkg" > /dev/null
# With a domain left out above, the installer finds no disk at all.
[ "$(installer -volinfo -pkg "Notchcore-$VERSION.pkg")" ] || { echo "the installer offers no disk"; exit 1; }
echo "Notchcore-$VERSION.pkg"
