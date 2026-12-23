#!/bin/bash
# Usage: mac/build.sh [OUT]           the app that people run: OUT/iFind.app (default: mac/build)
#        mac/build.sh --tests [OUT]   the app for the test scripts, which obeys them (default: mac/build/tests)
#        mac/build.sh --doors APP OUT [ID]   a copy of the app that people run, with another id: OUT/iFind.app, for mac/e2e/doors.sh. It has settings, folders and permissions of its own,
#                                     so nothing that is tried on it reaches the iFind that is installed on this Mac
# IFIND_UPDATES=1: this one is for people, and keeps itself up to date (Updates.swift). Every other build asks nobody and stays as it was built.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# Sign with the Apple Development identity when there is one: its designated requirement stays the same across
# rebuilds, so Full Disk Access survives. Ad-hoc signatures change every build and lose the grant.
# The hardened runtime keeps foreign libraries and debuggers out.
sign() { # APP ID
  local identity may team with
  identity="${IFIND_SIGN:-$(security find-identity -p codesigning -v 2>/dev/null | awk -F'"' '/Apple Development/ {print $2; exit}')}"
  with=(codesign --force --options runtime --sign "${identity:--}")
  [ ! -x "$1/Contents/MacOS/avatar-colors" ] || "${with[@]}" "$1/Contents/MacOS/avatar-colors"
  # Sparkle comes without a certificate. The programs in it first, or the signature around them does not hold.
  local s; for s in Sparkle.framework/Versions/B/Autoupdate Sparkle.framework/Versions/B/Updater.app Sparkle.framework; do "${with[@]}" "$1/Contents/Frameworks/$s"; done
  "${with[@]}" "$1/Contents/Helpers/updater"
  "${with[@]}" "$1/Contents/Helpers/sender" # the signature of iFind then holds the hash of this program, and iFind gives a key to no other one (Seal.sender)
  # A certificate has a team, and a team has folders that macOS keeps from other apps (Seal.folder). An ad-hoc app that asks for one makes macOS ask the user.
  may="$(mktemp)"; cp "$HERE/ifind.entitlements" "$may"; "${with[@]}" "$1"
  team="$(codesign -d --verbose=2 "$1" 2>&1 | sed -n 's/^TeamIdentifier=\([A-Z0-9]\{10\}\)$/\1/p')"
  [ -z "$team" ] || plutil -insert 'com\.apple\.security\.application-groups' -json "[\"$team.$2\"]" "$may"
  "${with[@]}" --entitlements "$may" "$1"; rm "$may"
}
if [ "${1:-}" = --doors ]; then
  mkdir -p "$3"; cp -Rc "$2" "$3/iFind.app"; plutil -replace CFBundleIdentifier -string "${4:-co.ryulabs.ifind.doors}" "$3/iFind.app/Contents/Info.plist"
  sign "$3/iFind.app" "${4:-co.ryulabs.ifind.doors}"; exit
fi
OUT="$HERE/build" ID=co.ryulabs.ifind NAME=iFind FLAGS=()
# macOS knows an app by its id and its certificate. With the id of iFind, a test build would get the Full Disk Access of iFind.
[ "${1:-}" != --tests ] || { shift; OUT="$OUT/tests" ID=co.ryulabs.ifind.tests NAME="iFind Tests" FLAGS=(-D IFIND_TESTS); }
APP="${1:-$OUT}/iFind.app"
# macOS prepares the model for this Mac when it sees new files of it: half a minute for each app that asks, one after the other. So a build takes over the files of the one before.
KNOWN="$APP.model" MODELC=Contents/Resources/Meaning.mlmodelc
[ ! -d "$APP/$MODELC" ] || { rm -rf "$KNOWN"; mv "$APP/$MODELC" "$KNOWN"; }
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"; APP="$(cd "$APP" && pwd)" KNOWN="$APP.model"
cd "$(dirname "$0")"
xcrun --find coremlcompiler >/dev/null 2>&1 || { echo "This needs Xcode, not only its Command Line Tools. When you have it: sudo xcode-select -s /Applications/Xcode.app"; exit 1; }
# Compiling is the slow part, so what it made is kept until a Swift file changes. IFIND_QUEUE: the command that waits for a turn to compile, where a Mac has one.
SWIFT="Seal.swift ChatDB.swift Access.swift Hint.swift Home.swift People.swift Look.swift Insides.swift Meaning.swift WindowServer.swift Docking.swift Resizing.swift MessagesWindow.swift BothKeys.swift Keys.swift Ask.swift Updates.swift EndToEnd.swift LiveTest.swift main.swift"
MADE="build/made/$( (echo "$ID"; cat $SWIFT build.sh) | shasum | cut -c1-16)"
if [ ! -f "$MADE/iFind.o" ]; then
  mkdir -p build/made; find build/made -mindepth 1 -maxdepth 1 -mtime +1 -exec rm -rf {} +; mkdir -p "$MADE" # older ones are of no use any more
  ${IFIND_QUEUE:-} swiftc -O -wmo -target arm64-apple-macosx26.0 ${FLAGS[@]+"${FLAGS[@]}"} -module-name iFind -c $SWIFT -o "$MADE/new.o"
  mv "$MADE/new.o" "$MADE/iFind.o"
fi
# The page is a part of the program, so macOS checks it with the program: one section for each file, named by its path (Seal.page). A change of the page only links again.
PAGE=(); for f in $(cd ../web && ls mac/* src/{engine,lexicon,query}.js); do PAGE+=(-Xlinker -sectcreate -Xlinker __TEXT -Xlinker "$f" -Xlinker "../web/$f"); done
swiftc -O -target arm64-apple-macosx26.0 "${PAGE[@]}" -o "$APP/Contents/MacOS/iFind" "$MADE/iFind.o" \
  -framework AppKit -framework WebKit -framework UniformTypeIdentifiers -framework NaturalLanguage -framework ImageIO -framework LinkPresentation -framework Vision -framework PDFKit -framework QuickLookThumbnailing -framework CoreML -framework Accelerate -framework Contacts -lsqlite3
test -x "$APP/Contents/MacOS/iFind"
# The colors of the initials circles, asked from the UIKit side of Contacts. iFind works without it (see Look.swift).
SDK="$(xcrun --sdk macosx --show-sdk-path)"
clang -fobjc-arc -target arm64-apple-ios17.0-macabi -isysroot "$SDK" -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" \
  -framework UIKit -framework Contacts -framework CoreGraphics -framework Foundation \
  -o "$APP/Contents/MacOS/avatar-colors" avatar-colors.m || echo "warning: no avatar-colors helper, using the built-in values"
cp AppIcon.icns "$APP/Contents/Resources/"
# The model for meaning is 81 MB: a release of the repository keeps it, not git.
MODEL=55aa232bc6d4e3fb3eb8f896941dda740922572166897d03c6ca20689935e609
KEPT=~/Library/Caches/co.ryulabs.ifind.build/$MODEL.zip # for a fresh clone, which would load it for two minutes
if [ "$(shasum -a 256 model/Meaning.mlpackage.zip 2>/dev/null | cut -d' ' -f1)" != "$MODEL" ]; then
  cp -c "$KEPT" model/Meaning.mlpackage.zip 2>/dev/null \
    || curl -fsSL -o model/Meaning.mlpackage.zip https://github.com/jstncg/ifind/releases/download/model-5/Meaning.mlpackage.zip \
    || gh release download model-5 -R ${GITHUB_REPOSITORY:-jstncg/ifind} -p Meaning.mlpackage.zip -D model --clobber
  [ "$(shasum -a 256 model/Meaning.mlpackage.zip | cut -d' ' -f1)" = "$MODEL" ] || { rm -f "$KEPT"; echo "the model is not the one this build expects"; exit 1; }
  [ -f "$KEPT" ] || { mkdir -p "${KEPT%/*}"; cp -c model/Meaning.mlpackage.zip "$KEPT.$$" && mv "$KEPT.$$" "$KEPT"; }
  rm -rf model/Meaning.mlpackage model/Meaning.mlmodelc
fi
[ -d model/Meaning.mlpackage ] || ditto -x -k model/Meaning.mlpackage.zip model
cp model/words.txt "$APP/Contents/Resources/"
# Whoever gets the app gets the licenses with it: that of iFind and those of others. In the public repository they stand at the top.
for d in .. ../public/tree; do [ ! -f $d/THIRD_PARTY.md ] || cp $d/LICENSE $d/THIRD_PARTY.md $d/licenses/Apache-2.0.txt "$APP/Contents/Resources/"; done
[ -d model/Meaning.mlmodelc ] || xcrun coremlcompiler compile model/Meaning.mlpackage model >/dev/null # kept, because no two compiles give the same files
if diff -rq "$KNOWN" model/Meaning.mlmodelc >/dev/null 2>&1; then mv "$KNOWN" "$APP/$MODELC"; else rm -rf "$KNOWN"; cp -Rc model/Meaning.mlmodelc "$APP/$MODELC"; fi
# The program that sends a question of Ask (sender.swift). It and the one that brings a new version (updater.swift) are the only ones in the app that call anybody: iFind itself has no network code.
SENDER="build/made/$( (echo "$ID"; cat sender.swift) | shasum | cut -c1-16).sender"; mkdir -p build/made "$APP/Contents/Helpers"
[ -f "$SENDER" ] || { ${IFIND_QUEUE:-} swiftc -O -target arm64-apple-macosx26.0 ${FLAGS[@]+"${FLAGS[@]}"} sender.swift -o "$SENDER.new"; mv "$SENDER.new" "$SENDER"; }
cp "$SENDER" "$APP/Contents/Helpers/sender"
# What brings a new version: updater.swift, with Sparkle (sparkle-project.org) as its makers built it. Without its headers and without its services, which only apps in Apple's sandbox need. iFind itself never loads it.
SPARKLE=2.11.1 SUM=d1ab0b72bb04127d1bc3c530a65521a69399149c772d18937e4b5a18a73ade98
FEED=https://getifind.app/appcast.xml PUBLIC=e/0kvGkdWWlBHeVqh9ZvUMPc0RKmvUdxDlGYft+RIm4= # where it asks, and our public key: what is signed with the other half is ours (mac/key/sign.sh). Should that key ever be lost, Sparkle also takes a .dmg with our Developer ID
BOX="$HOME/Library/Caches/co.ryulabs.ifind.build/Sparkle-$SPARKLE.tar.xz" PARTS="build/made/Sparkle-$SPARKLE"
if [ ! -d "$PARTS/Sparkle.framework" ]; then
  [ "$(shasum -a 256 "$BOX" 2>/dev/null | cut -d' ' -f1)" = "$SUM" ] || { mkdir -p "${BOX%/*}"; curl -fsSL -o "$BOX" "https://github.com/sparkle-project/Sparkle/releases/download/$SPARKLE/Sparkle-$SPARKLE.tar.xz"; }
  [ "$(shasum -a 256 "$BOX" | cut -d' ' -f1)" = "$SUM" ] || { rm -f "$BOX"; echo "Sparkle is not the one this build expects"; exit 1; }
  rm -rf "$PARTS" "$PARTS.new"; mkdir -p "$PARTS.new"; tar -xJf "$BOX" -C "$PARTS.new" ./Sparkle.framework ./LICENSE
  for f in Sparkle Autoupdate Updater.app/Contents/MacOS/Updater; do f="$PARTS.new/Sparkle.framework/Versions/B/$f"; lipo -thin arm64 "$f" -output "$f.arm64"; mv "$f.arm64" "$f"; done # it brings a half for Intel too
  mv "$PARTS.new" "$PARTS"
fi
UPDATER="build/made/$( (echo "$SUM"; cat updater.swift build.sh) | shasum | cut -c1-16).updater"
[ -f "$UPDATER" ] || { plutil -create xml1 "$UPDATER.plist"; for k in 'CFBundleIdentifier co.ryulabs.ifind.updater' 'CFBundleName updater' 'CFBundleVersion 1'; do plutil -insert ${k% *} -string ${k#* } "$UPDATER.plist"; done
  swiftc -O -target arm64-apple-macosx26.0 -F "$PARTS" -Xlinker -rpath -Xlinker @executable_path/../Frameworks -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$UPDATER.plist" updater.swift -o "$UPDATER.new"; mv "$UPDATER.new" "$UPDATER"; }
cp "$UPDATER" "$APP/Contents/Helpers/updater"
mkdir -p "$APP/Contents/Frameworks"; cp -Rc "$PARTS/Sparkle.framework" "$APP/Contents/Frameworks/"; cp "$PARTS/LICENSE" "$APP/Contents/Resources/Sparkle-LICENSE.txt"
for d in Headers PrivateHeaders Modules XPCServices; do rm -rf "$APP/Contents/Frameworks/Sparkle.framework/$d" "$APP/Contents/Frameworks/Sparkle.framework/Versions/B/$d"; done
LOOKS=""
if [ -n "${IFIND_UPDATES:-}" ]; then
  LOOKS="<key>SUFeedURL</key><string>$FEED</string><key>SUPublicEDKey</key><string>$PUBLIC</string><key>SUVerifyUpdateBeforeExtraction</key><true/><key>SUAllowsPackageUpdates</key><false/>
<key>SUEnableAutomaticChecks</key><true/><key>SUAutomaticallyUpdate</key><true/><key>SUEnableSystemProfiling</key><false/>"
fi
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>$NAME</string>
<key>CFBundleDisplayName</key><string>$NAME</string>
<key>CFBundleIdentifier</key><string>$ID</string>
<key>CFBundleExecutable</key><string>iFind</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.6</string>
<key>CFBundleVersion</key><string>11</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>LSUIElement</key><true/>
<key>NSAppleEventsUsageDescription</key><string>iFind sits next to the Messages window. It uses this only to move or resize that window, so that both fit side by side. It never sends or changes a message.</string>
<key>NSContactsUsageDescription</key><string>iFind shows names and photos in place of phone numbers. A search never sends anything.</string>
<key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
<key>iFindModel</key><string>$MODEL</string>
$LOOKS
</dict></plist>
PLIST
sign "$APP" "$ID"
echo "built $APP"
