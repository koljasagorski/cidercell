#!/usr/bin/env bash
# Build ~/Applications/cidercell.app from launcher/main.swift, ad-hoc signed.
# Runs bin/start.sh on open and bin/stop.sh on quit/logout/shutdown. No autostart.
set -euo pipefail
cd "$(dirname "$0")"
REPO="$(cd .. && pwd)"
APP="$HOME/Applications/cidercell.app"
APP_NAME="cidercell"

command -v swiftc >/dev/null 2>&1 || {
  echo "swiftc not found. Install the Xcode Command Line Tools: xcode-select --install" >&2
  exit 1
}

echo "[*] compiling"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -framework AppKit -o "$APP/Contents/MacOS/$APP_NAME" main.swift

echo "[*] icon"
if command -v qlmanage >/dev/null 2>&1 && command -v iconutil >/dev/null 2>&1; then
  tmp="$(mktemp -d)"; set="$tmp/cidercell.iconset"; mkdir -p "$set"
  base="$tmp/base.png"
  qlmanage -t -s 1024 -o "$tmp" icon.svg >/dev/null 2>&1 || true
  [ -f "$tmp/icon.svg.png" ] && mv "$tmp/icon.svg.png" "$base"
  if [ -f "$base" ]; then
    for s in 16 32 64 128 256 512 1024; do
      sips -z "$s" "$s" "$base" --out "$set/icon_${s}x${s}.png" >/dev/null 2>&1 || true
    done
    # @2x names Apple expects
    for s in 16 32 128 256 512; do
      d=$((s*2)); cp "$set/icon_${d}x${d}.png" "$set/icon_${s}x${s}@2x.png" 2>/dev/null || true
    done
    iconutil -c icns "$set" -o "$APP/Contents/Resources/cidercell.icns" 2>/dev/null \
      && ICON="cidercell" || ICON=""
  fi
  rm -rf "$tmp"
fi

echo "[*] Info.plist"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>cidercell</string>
  <key>CFBundleDisplayName</key><string>cidercell</string>
  <key>CFBundleIdentifier</key><string>de.koljasagorski.cidercell</string>
  <key>CFBundleVersion</key><string>0.1.0</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleExecutable</key><string>cidercell</string>
  <key>LSUIElement</key><true/>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  ${ICON:+<key>CFBundleIconFile</key><string>cidercell</string>}
  <key>CidercellRepo</key><string>$REPO</string>
</dict>
</plist>
PLIST

echo "[*] ad-hoc signing"
codesign --force --deep --sign - "$APP" 2>/dev/null || echo "[!] codesign failed (app still runs locally)"

echo "[+] built $APP"
echo "    Open it from ~/Applications (or: open \"$APP\"). It starts the VM; quitting stops it."
