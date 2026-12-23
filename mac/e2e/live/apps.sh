#!/bin/bash
# Builds the two stand-in apps into mac/build/live: Standin.app for Messages, Other.app for any app that covers it.
set -euo pipefail
cd "$(dirname "$0")/../../.."
OUT=mac/build/live; mkdir -p "$OUT"
cat mac/e2e/live/standin.swift > "$OUT/main.swift"
swiftc -O -o "$OUT/standin" "$OUT/main.swift" mac/MessagesWindow.swift -framework AppKit
swiftc -O -o "$OUT/switch" mac/e2e/live/switch.swift -framework AppKit
swiftc -O -o "$OUT/tell" mac/e2e/live/tell.swift -framework AppKit
for t in use edges popups pointer room give crash; do cp "mac/e2e/live/$t.swift" "$OUT/main.swift"; swiftc -O -o "$OUT/$t" "$OUT/main.swift" mac/e2e/live/common.swift -framework AppKit; done
clang -fobjc-arc -framework AppKit -framework CoreGraphics -o "$OUT/display" mac/e2e/live/display.m
for name in Standin Other; do
  app="$OUT/$name.app"; rm -rf "$app"; mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
  # The standard scripting terms, which Messages has too.
  cat > "$app/Contents/Resources/standin.sdef" <<SDEF
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE dictionary SYSTEM "file://localhost/System/Library/DTDs/sdef.dtd">
<dictionary xmlns:xi="http://www.w3.org/2003/XInclude"><xi:include href="file:///System/Library/ScriptingDefinitions/CocoaStandard.sdef" xpointer="xpointer(/dictionary/suite)"/></dictionary>
SDEF
  cp "$OUT/standin" "$app/Contents/MacOS/$name"
  id="co.ryulabs.ifind.test.$(echo $name | tr '[:upper:]' '[:lower:]')"
  cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>$id</string><key>CFBundleExecutable</key><string>$name</string><key>CFBundleName</key><string>$name</string>
<key>CFBundlePackageType</key><string>APPL</string><key>NSHighResolutionCapable</key><true/><key>NSAppleScriptEnabled</key><true/><key>OSAScriptingDefinition</key><string>standin</string></dict></plist>
PLIST
  codesign -fs - "$app" 2>/dev/null
done
